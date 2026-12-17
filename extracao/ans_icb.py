"""Extrai o consolidado de beneficiários da ANS (pda-024) e grava na landing do Databricks.

Modos:
  carregar   carrega as competências/UFs do recorte que ainda não têm nenhuma versão
  verificar  confere se a ANS republicou alguma competência já carregada; se o
             conteúdo mudou, grava uma NOVA versão (nunca sobrescreve a anterior)

Layout na landing (imutável):
  /Volumes/<catalogo>/landing/ans/icb/competencia=AAAAMM/uf=XX/versao=N/
      pda-024-icb-XX-AAAA_MM.csv
      manifesto.json      <- sempre o último arquivo gravado; sem ele a pasta está incompleta

Até a v0.2.0 o manifesto se chamava _manifest.json. O Spark trata como oculto todo
arquivo que começa com "_" ou ".", e read_files não o enxergava. Migração concluída
em 07/12/2026 (308 pastas em dev); desde a v0.4.0 só o nome novo é reconhecido.

Desde a v0.5.0, ao fim de cada modo (com sucesso ou erro) o extrator registra um evento
de etapa no controle de execuções (ver controle.py).
"""
import argparse
import datetime
import hashlib
import io
import json
import os
import re
import tempfile
import urllib.request
import zipfile
from email.utils import parsedate_to_datetime
from pathlib import Path

from databricks.sdk import WorkspaceClient
from databricks.sdk.errors import NotFound

from controle import registrar   # mesmo diretório: extracao/

VERSAO_EXTRATOR = "0.5.0"
MANIFESTO = "manifesto.json"
URL_ICB = "https://dadosabertos.ans.gov.br/FTP/PDA/informacoes_consolidadas_de_beneficiarios-024"

# Cabeçalho esperado, conforme o arquivo real de 202609 e o dicionário da ANS.
# Se a ANS mudar o layout, o run falha ANTES de subir qualquer coisa.
COLUNAS_ICB = [
    "ID_CMPT_MOVEL", "CD_OPERADORA", "NM_RAZAO_SOCIAL", "NR_CNPJ", "MODALIDADE_OPERADORA",
    "SG_UF", "CD_MUNICIPIO", "NM_MUNICIPIO", "TP_SEXO", "DE_FAIXA_ETARIA",
    "DE_FAIXA_ETARIA_REAJ", "CD_PLANO", "TP_VIGENCIA_PLANO", "DE_CONTRATACAO_PLANO",
    "DE_SEGMENTACAO_PLANO", "DE_ABRG_GEOGRAFICA_PLANO", "COBERTURA_ASSIST_PLAN",
    "TIPO_VINCULO", "QT_BENEFICIARIO_ATIVO", "QT_BENEFICIARIO_ADERIDO",
    "QT_BENEFICIARIO_CANCELADO", "DT_CARGA",
]


# ---------------------------------------------------------------- ANS (origem)

def competencias_publicadas() -> list[str]:
    """Pastas AAAAMM publicadas no FTP da ANS, em ordem."""
    with urllib.request.urlopen(f"{URL_ICB}/", timeout=60) as r:
        html = r.read().decode("utf-8", errors="replace")
    return sorted(set(re.findall(r'href="(\d{6})/"', html)))


def nome_zip(comp: str, uf: str) -> str:
    return f"pda-024-icb-{uf}-{comp[:4]}_{comp[4:]}.zip"


def url_zip(comp: str, uf: str) -> str:
    return f"{URL_ICB}/{comp}/{nome_zip(comp, uf)}"


def metadados_origem(url: str) -> dict:
    """Data e tamanho do arquivo na ANS, via HEAD: barato, não baixa o conteúdo."""
    req = urllib.request.Request(url, method="HEAD")
    with urllib.request.urlopen(req, timeout=60) as r:
        modificado = r.headers.get("Last-Modified")
        return {
            "origem_modificado_em": parsedate_to_datetime(modificado).isoformat() if modificado else None,
            "origem_tamanho_bytes": int(r.headers.get("Content-Length") or 0),
        }


def sha256(caminho: Path) -> str:
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1024 * 1024), b""):
            h.update(bloco)
    return h.hexdigest()


def validar_csv(caminho: Path, rotulo: str) -> int:
    """Confere o cabeçalho e conta as linhas de dados. Em fluxo, linha a linha, sem
    carregar o arquivo na memória. Layout diferente ou arquivo vazio derrubam o run
    ANTES de qualquer upload."""
    with open(caminho, encoding="utf-8-sig") as f:
        cabecalho = f.readline().rstrip("\r\n").split(";")
        linhas = sum(1 for _ in f)
    if cabecalho != COLUNAS_ICB:
        raise SystemExit(f"{rotulo}: cabeçalho diferente do esperado: {cabecalho}")
    if linhas == 0:
        raise SystemExit(f"{rotulo}: arquivo sem linhas de dados")
    return linhas


# ---------------------------------------------------------- Databricks (destino)

def existe(w: WorkspaceClient, caminho: str) -> bool:
    try:
        w.files.get_metadata(caminho)
        return True
    except NotFound:
        return False


def pasta_base(catalogo: str, comp: str, uf: str) -> str:
    return f"/Volumes/{catalogo}/landing/ans/icb/competencia={comp}/uf={uf}"


def caminho_manifesto(w: WorkspaceClient, pasta: str) -> str | None:
    """Manifesto da pasta de versão. None se não houver (carga interrompida)."""
    caminho = f"{pasta}/{MANIFESTO}"
    return caminho if existe(w, caminho) else None


def versoes_completas(w: WorkspaceClient, base: str) -> list[int]:
    """Versões com manifesto. Pasta sem manifesto = carga interrompida, é ignorada."""
    try:
        entradas = list(w.files.list_directory_contents(base))
    except NotFound:
        return []
    versoes = []
    for e in entradas:
        m = re.fullmatch(r"versao=(\d+)", e.name or "")
        if e.is_directory and m and caminho_manifesto(w, f"{base}/{e.name}"):
            versoes.append(int(m.group(1)))
    return sorted(versoes)


def ler_manifesto(w: WorkspaceClient, pasta: str) -> dict:
    caminho = caminho_manifesto(w, pasta)
    if caminho is None:
        raise SystemExit(f"{pasta}: versão sem manifesto")
    return json.loads(w.files.download(caminho).contents.read().decode("utf-8"))


# ---------------------------------------------------------------- carga

def carregar_versao(w: WorkspaceClient, catalogo: str, comp: str, uf: str, versao: int,
                    sha_anterior: str | None = None) -> dict | None:
    """Baixa, valida e grava uma versão. Retorna o manifesto, ou None se o conteúdo
    for idêntico ao da versão anterior (a ANS só mexeu na data do arquivo)."""
    destino = f"{pasta_base(catalogo, comp, uf)}/versao={versao}"
    url = url_zip(comp, uf)
    origem = metadados_origem(url)

    with tempfile.TemporaryDirectory(dir=os.environ.get("RUNNER_TEMP")) as tmp:
        zip_local = Path(tmp) / nome_zip(comp, uf)
        urllib.request.urlretrieve(url, zip_local)
        sha_zip = sha256(zip_local)
        if sha_anterior and sha_zip == sha_anterior:
            return None

        with zipfile.ZipFile(zip_local) as z:
            nomes = z.namelist()
            if len(nomes) != 1:
                raise SystemExit(f"{comp}/{uf}: esperava 1 arquivo no zip, vieram {nomes}")
            nome_csv = nomes[0]
            z.extract(nome_csv, tmp)
        csv_local = Path(tmp) / nome_csv

        linhas = validar_csv(csv_local, f"{comp}/{uf}")

        # Pasta sem manifesto nunca foi consumida: sobrescrever o CSV é seguro
        with open(csv_local, "rb") as f:
            w.files.upload(f"{destino}/{nome_csv}", f, overwrite=True)

        manifesto = {
            "conjunto": "informacoes_consolidadas_de_beneficiarios-024",
            "competencia": comp,
            "uf": uf,
            "versao": versao,
            "origem": url,
            **origem,
            "arquivo": nome_csv,
            "linhas": linhas,
            "sha256_zip": sha_zip,
            "extrator": VERSAO_EXTRATOR,
            "baixado_em": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        }
        # Último passo: só agora a versão existe para o Databricks
        w.files.upload(
            f"{destino}/{MANIFESTO}",
            io.BytesIO(json.dumps(manifesto, ensure_ascii=False, indent=2).encode("utf-8")),
            overwrite=False,
        )
    return manifesto


def resumo(linhas: list[str]) -> None:
    """Imprime no log e, no GitHub Actions, também no resumo do run."""
    texto = "\n".join(linhas)
    print(texto)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(texto + "\n")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("modo", choices=["carregar", "verificar"])
    p.add_argument("--catalogo", required=True, help="ex.: saude_dev")
    p.add_argument("--ufs", default="AL", help="lista separada por vírgula, ex.: AL,PE")
    p.add_argument("--competencias", default="todas",
                   help="'todas' ou lista AAAAMM separada por vírgula")
    a = p.parse_args()

    ufs = [u.strip().upper() for u in a.ufs.split(",") if u.strip()]
    publicadas = competencias_publicadas()
    if a.competencias == "todas":
        comps = publicadas
    else:
        comps = [c.strip() for c in a.competencias.split(",") if c.strip()]
        faltando = sorted(set(comps) - set(publicadas))
        if faltando:
            raise SystemExit(f"Competências não publicadas pela ANS: {faltando}")

    w = WorkspaceClient()  # HOST e TOKEN vêm do ambiente (GitHub) ou do perfil do CLI (local)
    relatorio = [f"## ingestao-ans · {a.modo} · {a.catalogo} · UFs {','.join(ufs)}", ""]
    gravadas: list[dict] = []          # o que esta etapa gravou, para o controle de execuções
    contadores = [0, 0, 0]             # novas, republicadas, sem mudança
    status, erro = "sucesso", None

    try:
        processar(w, a, comps, ufs, relatorio, gravadas, contadores)
    except BaseException as e:         # inclui cancelamento (KeyboardInterrupt)
        status, erro = "erro", f"{type(e).__name__}: {e}"
        raise
    finally:
        novas, alteradas, sem_mudanca = contadores
        registrar(w, a.catalogo, "etapa", {
            "modo": a.modo, "status": status, "erro": erro, "extrator": VERSAO_EXTRATOR,
            "ufs": ufs, "competencias": comps,
            "novas": novas, "republicadas": alteradas, "sem_mudanca": sem_mudanca,
            "itens": gravadas,
        }, sufixo=a.modo)
        relatorio += ["", f"Novas: {novas} · Republicadas: {alteradas} · Sem mudança: {sem_mudanca}"]
        if status == "erro":
            relatorio.append(f"**Interrompida:** {erro}")
        resumo(relatorio)


def processar(w: WorkspaceClient, a, comps: list[str], ufs: list[str], relatorio: list[str],
              gravadas: list[dict], contadores: list[int]) -> None:
    """Laço da carga. contadores = [novas, republicadas, sem_mudanca], atualizado no lugar
    para que o total parcial chegue ao controle mesmo se a carga cair no meio."""
    for comp in comps:
        for uf in ufs:
            base = pasta_base(a.catalogo, comp, uf)
            versoes = versoes_completas(w, base)

            if a.modo == "carregar":
                if versoes:
                    contadores[2] += 1
                    continue
                m = carregar_versao(w, a.catalogo, comp, uf, versao=1)
                contadores[0] += 1
                gravadas.append({"competencia": comp, "uf": uf, "acao": "carregada",
                                 "versao": 1, "linhas": m["linhas"]})
                relatorio.append(f"- {comp}/{uf}: carregada versao=1 ({m['linhas']} linhas)")

            else:  # verificar
                if not versoes:
                    continue  # nunca carregada: é papel do modo carregar
                ultima = versoes[-1]
                atual = ler_manifesto(w, f"{base}/versao={ultima}")
                origem = metadados_origem(url_zip(comp, uf))
                if (origem["origem_modificado_em"] == atual.get("origem_modificado_em")
                        and origem["origem_tamanho_bytes"] == atual.get("origem_tamanho_bytes")):
                    contadores[2] += 1
                    continue
                m = carregar_versao(w, a.catalogo, comp, uf, versao=ultima + 1,
                                    sha_anterior=atual.get("sha256_zip"))
                if m is None:
                    contadores[2] += 1
                    relatorio.append(f"- {comp}/{uf}: data mudou na ANS, conteúdo idêntico; nada gravado")
                else:
                    contadores[1] += 1
                    gravadas.append({"competencia": comp, "uf": uf, "acao": "republicada",
                                     "versao": ultima + 1, "linhas": m["linhas"],
                                     "linhas_versao_anterior": atual.get("linhas")})
                    relatorio.append(
                        f"- ⚠️ {comp}/{uf}: **republicada pela ANS** → gravada versao={ultima + 1} "
                        f"({atual.get('linhas')} → {m['linhas']} linhas)")


if __name__ == "__main__":
    main()
