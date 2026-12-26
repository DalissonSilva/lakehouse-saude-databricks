"""Diz o tipo do PR pelos arquivos alterados e recusa a mistura de engenharia com indicador.

  engenharia   dado e plataforma: pipeline, extração, infra, custo, databricks.yml
  indicador    medida ou dimensão: consumo/metric_views/. Pode levar junto as tags
  governança   só responsabilidade ou glossário: governanca/*.yml e *.sql
  apoio        o resto (dashboard, Genie, docs, testes, workflows). Acompanha qualquer um

Engenharia não anda com indicador nem com governança: a metric view precisa da coluna que o
pipeline ainda não gravou em prd, e o CD falharia. Coluna nova na gold vai antes, em PR próprio.

Uso (CI): git diff --name-only HEAD^1 HEAD | python governanca/classificar_pr.py
"""
import re
import sys

REGRAS = {
    "engenharia": r"(src/pipeline/|extracao/|infra/|custo/|databricks\.yml$|resources/[^/]*pipeline[^/]*$)",
    "indicador": r"consumo/metric_views/",
    "governança": r"governanca/[^/]+\.(yml|sql)$",
}


def classificar(arquivos: list[str]) -> tuple[str, dict[str, list[str]]]:
    """(tipo, arquivos por área). Mistura proibida levanta ValueError."""
    areas = {a: [f for f in arquivos if re.match(r, f)] for a, r in REGRAS.items()}
    areas = {a: fs for a, fs in areas.items() if fs}
    if "engenharia" in areas and len(areas) > 1:
        partes = "; ".join(f"{a}: {', '.join(fs)}" for a, fs in areas.items())
        raise ValueError(f"PR mistura áreas ({partes}). Abra primeiro o de engenharia, rode o pipeline "
                         "em prd e depois abra o de indicador ou governança.")
    for tipo in ("engenharia", "indicador", "governança"):
        if tipo in areas:
            return tipo, areas
    return "apoio", areas


def main() -> int:
    arquivos = [l.strip() for l in sys.stdin if l.strip()]
    try:
        tipo, areas = classificar(arquivos)
    except ValueError as e:
        print(f"## ❌ tipo de PR\n\n{e}")
        return 1
    com_tags = " (medidas e tags)" if tipo == "indicador" and "governança" in areas else ""
    print(f"## tipo de PR · {tipo}{com_tags} · {len(arquivos)} arquivo(s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
