"""Aponta o Genie Agent da carteira para o catálogo do ambiente, antes do bundle deploy.

O espaço é desenhado na UI de dev e trazido para o repositório com
  databricks bundle generate genie-space --resource carteira_beneficiarios --force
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


def arquivos(pasta: Path = PASTA) -> list[Path]:
    encontrados = sorted(pasta.glob(PADRAO_ARQUIVO))
    if not encontrados:
        raise SystemExit(f"nenhum {PADRAO_ARQUIVO} em {pasta}")
    return encontrados


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--catalogo", required=True, help="ex.: saude_prd")
    p.add_argument("--pasta", type=Path, default=PASTA, help="onde estão os .geniespace.json")
    a = p.parse_args()
    for arq in arquivos(a.pasta):
        original = arq.read_text(encoding="utf-8")
        novo = renderizar(original, a.catalogo, arq.name)
        arq.write_text(novo, encoding="utf-8")
        print(f"{arq.name}: {CATALOGO_FONTE} -> {a.catalogo} "
              f"({original.count(CATALOGO_FONTE + '.')} referência(s))")


if __name__ == "__main__":
    sys.exit(main())
