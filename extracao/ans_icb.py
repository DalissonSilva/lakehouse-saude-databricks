"""Extrai o consolidado de beneficiários da ANS (pda-024) e grava na landing do Databricks.

Contrato com o Databricks: a pasta da competência só é considerada completa
quando o _manifest.json existe. Ele é sempre o último arquivo gravado.
"""
import argparse
import datetime
import hashlib
import io
import json
import os
import tempfile
import urllib.request
import zipfile
from pathlib import Path

from databricks.sdk import WorkspaceClient
from databricks.sdk.errors import NotFound

VERSAO_EXTRATOR = "0.1.0"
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


def existe(w: WorkspaceClient, caminho: str) -> bool:
    try:
        w.files.get_metadata(caminho)
        return True
    except NotFound:
        return False


def sha256(caminho: Path) -> str:
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1024 * 1024), b""):
            h.update(bloco)
    return h.hexdigest()


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalogo", required=True, help="ex.: saude_dev")
    p.add_argument("--competencia", required=True, help="AAAAMM, ex.: 202609")
    p.add_argument("--uf", default="AL")
    a = p.parse_args()

    comp, uf = a.competencia, a.uf.upper()
    if len(comp) != 6 or not comp.isdigit():
        raise SystemExit(f"Competência inválida: {comp!r}. Use AAAAMM.")

    destino = f"/Volumes/{a.catalogo}/landing/ans/icb/competencia={comp}/uf={uf}"
    w = WorkspaceClient()  # HOST e TOKEN vêm do ambiente (GitHub) ou do perfil do CLI (local)

    if existe(w, f"{destino}/_manifest.json"):
        print(f"{comp}/{uf} já carregada (manifesto existe). Nada a fazer.")
        return

    nome_zip = f"pda-024-icb-{uf}-{comp[:4]}_{comp[4:]}.zip"
    url = f"{URL_ICB}/{comp}/{nome_zip}"

    with tempfile.TemporaryDirectory(dir=os.environ.get("RUNNER_TEMP")) as tmp:
        zip_local = Path(tmp) / nome_zip
        print(f"Baixando {url}")
        urllib.request.urlretrieve(url, zip_local)

        with zipfile.ZipFile(zip_local) as z:
            nomes = z.namelist()
            if len(nomes) != 1:
                raise SystemExit(f"Esperava 1 arquivo no zip, vieram {len(nomes)}: {nomes}")
            nome_csv = nomes[0]
            z.extract(nome_csv, tmp)
        csv_local = Path(tmp) / nome_csv

        # Validação em fluxo: lê linha a linha, sem carregar o arquivo na memória
        with open(csv_local, encoding="utf-8-sig") as f:
            cabecalho = f.readline().rstrip("\r\n").split(";")
            linhas = sum(1 for _ in f)
        if cabecalho != COLUNAS_ICB:
            raise SystemExit(f"Cabeçalho diferente do esperado: {cabecalho}")
        if linhas == 0:
            raise SystemExit("Arquivo sem linhas de dados.")

        # Pasta sem manifesto nunca foi consumida: sobrescrever o CSV é seguro
        print(f"Enviando {nome_csv} ({linhas} linhas) para {destino}")
        with open(csv_local, "rb") as f:
            w.files.upload(f"{destino}/{nome_csv}", f, overwrite=True)

        manifesto = {
            "conjunto": "informacoes_consolidadas_de_beneficiarios-024",
            "competencia": comp,
            "uf": uf,
            "origem": url,
            "arquivo": nome_csv,
            "linhas": linhas,
            "sha256_zip": sha256(zip_local),
            "extrator": VERSAO_EXTRATOR,
            "baixado_em": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        }
        # Último passo: só agora a competência existe para o Databricks
        w.files.upload(
            f"{destino}/_manifest.json",
            io.BytesIO(json.dumps(manifesto, ensure_ascii=False, indent=2).encode("utf-8")),
            overwrite=False,
        )

    print(json.dumps(manifesto, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
