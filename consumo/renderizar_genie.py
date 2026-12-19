"""Aponta o Genie Agent da carteira para o catálogo do ambiente, antes do bundle deploy.

O espaço é desenhado na UI de dev e trazido para o repositório com
  databricks bundle generate genie-space --resource genie_carteira --force
O .geniespace.json gerado cita as metric views pelo nome completo, com saude_dev. Ao
contrário do dashboard (dataset_catalog), o bundle não troca o catálogo do Genie, e o
arquivo apontado por file_path não passa pela interpolação de variáveis do bundle.

Por isso o repositório guarda o JSON de dev, como gerado, e o CD reescreve a cópia do
runner antes do deploy em prd:
  python consumo/renderizar_genie.py --catalogo saude_prd
Nada volta para o repositório. Em dev não há o que trocar: o arquivo já é de dev.

Antes de trocar, confere a regra de governança: o Genie só enxerga a camada semântica.
Qualquer referência a outro esquema (gold, silver) ou a outro catálogo que não saude_dev
falha o CD antes de implantar.

Ask Genie do painel: o painel da carteira é vinculado ao agente (Settings > General > Link
existing Genie Agent) na cópia de dev, e o generate do dashboard grava o id do agente de dev
em uiSettings.genieSpace.overrideId. Com --genie-id, o script troca esse id pelo do agente do
ambiente, na mesma cópia do runner. O id de prd não fica no repositório: vem do estado do
bundle, que o runner só tem depois do deploy (antes, bundle summary não traz id; visto em
19/12/2026). Por isso o CD implanta, lê o id e implanta de novo, só com o painel mudado:
  python consumo/renderizar_genie.py --catalogo saude_prd          # antes do 1º deploy
  python consumo/renderizar_genie.py --genie-id <id de prd>        # entre os dois deploys
Funciona também no primeiro deploy de um ambiente novo, quando o agente ainda não existe.
Entre os dois deploys (cerca de 1 min), o painel de prd fica apontando para o agente de dev.
"""
import argparse
import re
import sys
from pathlib import Path

PASTA = Path(__file__).resolve().parent.parent / "src"
PADRAO_ARQUIVO = "*.geniespace.json"
CATALOGO_FONTE = "saude_dev"                       # o espaço é desenhado em dev
ESQUEMA_PERMITIDO = "consumo_carteira"             # só metric views certificadas
CATALOGO_VALIDO = re.compile(r"saude_[a-z]+")
# catálogo.esquema. de qualquer ambiente, com ou sem crase
PAINEL = PASTA / "dashboards" / "carteira_beneficiarios.lvdash.json"
GENIE_ID_VALIDO = re.compile(r"[0-9a-f]{32}")
OVERRIDE = re.compile(r'("overrideId"\s*:\s*")([0-9a-f]{32})(")')
REFERENCIA = re.compile(r"`?\b(saude_[a-z]+)`?\.`?([a-z_][a-z0-9_]*)`?\.")


def referencias(texto: str) -> set[tuple[str, str]]:
    """Pares (catálogo, esquema) citados no texto."""
    return set(REFERENCIA.findall(texto))


def conferir(texto: str, nome: str = "geniespace") -> None:
    """Só saude_dev.consumo_carteira. Qualquer outra referência levanta ValueError."""
    refs = referencias(texto)
    if not refs:
        raise ValueError(f"{nome}: nenhuma referência a {CATALOGO_FONTE}.{ESQUEMA_PERMITIDO}")
    fora = sorted(r for r in refs if r != (CATALOGO_FONTE, ESQUEMA_PERMITIDO))
    if fora:
        lista = ", ".join(f"{c}.{e}" for c, e in fora)
        raise ValueError(f"{nome}: fora de {CATALOGO_FONTE}.{ESQUEMA_PERMITIDO}: {lista}")


def renderizar(texto: str, catalogo: str, nome: str = "geniespace") -> str:
    """Confere a governança e troca saude_dev pelo catálogo do ambiente."""
    if not CATALOGO_VALIDO.fullmatch(catalogo):
        raise ValueError(f"catálogo inválido: {catalogo!r} (esperado saude_<ambiente>)")
    conferir(texto, nome)
    return re.sub(rf"\b{CATALOGO_FONTE}(`?\.`?{ESQUEMA_PERMITIDO}\b)", rf"{catalogo}\1", texto)


def vincular_painel(texto: str, genie_id: str) -> str:
    """Troca o agente vinculado ao Ask Genie do painel pelo agente do ambiente."""
    if not GENIE_ID_VALIDO.fullmatch(genie_id):
        raise ValueError(f"id de agente inválido: {genie_id!r} (esperado 32 hexadecimais)")
    novo, trocas = OVERRIDE.subn(rf"\g<1>{genie_id}\g<3>", texto)
    if trocas != 1:
        raise ValueError(f"painel com {trocas} overrideId (esperado 1): o Ask Genie não está vinculado")
    return novo


def arquivos(pasta: Path = PASTA) -> list[Path]:
    encontrados = sorted(pasta.glob(PADRAO_ARQUIVO))
    if not encontrados:
        raise SystemExit(f"nenhum {PADRAO_ARQUIVO} em {pasta}")
    return encontrados


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--catalogo", help="ex.: saude_prd. Troca o catálogo nos .geniespace.json")
    p.add_argument("--pasta", type=Path, default=PASTA, help="onde estão os .geniespace.json")
    p.add_argument("--genie-id", help="id do agente do ambiente, para o Ask Genie do painel")
    p.add_argument("--painel", type=Path, default=PAINEL, help="dashboard com o Ask Genie vinculado")
    a = p.parse_args()
    if not (a.catalogo or a.genie_id):
        p.error("informe --catalogo, --genie-id ou os dois")
    for arq in arquivos(a.pasta) if a.catalogo else []:
        original = arq.read_text(encoding="utf-8")
        novo = renderizar(original, a.catalogo, arq.name)
        arq.write_text(novo, encoding="utf-8")
        print(f"{arq.name}: {CATALOGO_FONTE} -> {a.catalogo} "
              f"({original.count(CATALOGO_FONTE + '.')} referência(s))")
    if a.genie_id:
        a.painel.write_text(vincular_painel(a.painel.read_text(encoding="utf-8"), a.genie_id), encoding="utf-8")
        print(f"{a.painel.name}: Ask Genie vinculado ao agente {a.genie_id}")


if __name__ == "__main__":
    sys.exit(main())
