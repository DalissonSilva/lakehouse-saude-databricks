"""Lê e valida o padrão de governança: tags.yml, indicadores_painel.yml e as metric views.

Não fala com o Databricks. É a base do aplicar_tags.py (grava as tags), do glossario.py
(monta o glossário e o dicionário) e dos testes que rodam no CI.
"""
import re
import sys
from pathlib import Path

import yaml

RAIZ = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RAIZ / "consumo"))
import aplicar_metric_views as mv  # noqa: E402

OBRIGATORIAS = ("data_owner", "data_steward", "sla", "status")     # em toda view, medida e dimensão
NIVEL = "nivel_indicador"                                          # só em medida


def ler_yaml(nome: str) -> dict:
    return yaml.safe_load((RAIZ / "governanca" / nome).read_text(encoding="utf-8"))


def ler_metric_view(nome: str, catalogo: str = "saude_prd") -> dict:
    """YAML da metric view, a partir do template de consumo/metric_views/."""
    corpo = re.search(r"AS \$\$\n(.*)\n\$\$", mv.renderizar(nome, catalogo), re.S)
    if not corpo:
        raise ValueError(f"{nome}.sql sem corpo YAML entre $$")
    return yaml.safe_load(corpo.group(1))


def ler_definicoes() -> dict[str, dict]:
    return {nome: ler_metric_view(nome) for nome in mv.METRIC_VIEWS}


def _nomes(definicoes: dict, chave: str) -> set[str]:
    return {c["name"] for d in definicoes.values() for c in d[chave]}


def validar(tags: dict, definicoes: dict) -> list[str]:
    """Erros do padrão. Lista vazia = pode aplicar. O CI falha se houver algum."""
    permitidos = {k: set(v["valores"]) for k, v in tags["tags_controladas"].items()}
    niveis, tecnicas, excecoes = tags[NIVEL] or {}, set(tags["medidas_tecnicas"] or []), tags["excecoes"] or {}
    medidas, dimensoes = _nomes(definicoes, "measures"), _nomes(definicoes, "dimensions")
    erros = []

    for view in definicoes:
        faltam = set(OBRIGATORIAS) - set(tags["metric_views"].get(view, {}).get("padrao", {}))
        if faltam:
            erros.append(f"{view}: sem padrão para {', '.join(sorted(faltam))}")
    erros += [f"{v}: está em tags.yml mas não é metric view" for v in tags["metric_views"] if v not in definicoes]

    declaradas = [(v, d.get("padrao", {})) for v, d in tags["metric_views"].items()] + list(excecoes.items())
    declaradas += [(m, {NIVEL: n}) for m, n in niveis.items()]
    for origem, pares in declaradas:
        for chave, valor in pares.items():
            if chave not in permitidos:
                erros.append(f"{origem}: tag '{chave}' não é controlada")
            elif valor not in permitidos[chave]:
                erros.append(f"{origem}: '{valor}' não é permitido em {chave}")
    erros += [f"{origem}: {NIVEL} é definido por medida, na seção própria"
              for origem, pares in declaradas if NIVEL in pares and origem not in niveis]

    citadas = set(niveis) | tecnicas | set(excecoes)
    erros += [f"'{c}' não existe em nenhuma metric view" for c in sorted(citadas - medidas - dimensoes)]
    erros += [f"'{c}': nível ou medida técnica só vale para medida"
              for c in sorted((set(niveis) | tecnicas) & dimensoes)]
    erros += [f"medida '{m}' sem {NIVEL}" for m in sorted(medidas - set(niveis) - tecnicas)]
    erros += [f"medida técnica '{m}' não leva {NIVEL}" for m in sorted(tecnicas & set(niveis))]
    return erros


def desejadas(tags: dict, definicoes: dict) -> dict[tuple[str, str | None], dict[str, str]]:
    """{(view, coluna): tags}. Coluna None = a própria view."""
    resultado = {}
    for view, d in definicoes.items():
        padrao = tags["metric_views"][view]["padrao"]
        resultado[(view, None)] = dict(padrao)
        for c in d["dimensions"] + d["measures"]:
            nome = c["name"]
            nivel = {NIVEL: tags[NIVEL][nome]} if nome in tags[NIVEL] else {}
            resultado[(view, nome)] = {**padrao, **(tags["excecoes"] or {}).get(nome, {}), **nivel}
    return resultado


def carregar() -> tuple[dict, dict]:
    """(tags, definições) já validadas. Padrão inválido interrompe antes de tocar o catálogo."""
    tags, definicoes = ler_yaml("tags.yml"), ler_definicoes()
    erros = validar(tags, definicoes)
    if erros:
        raise SystemExit("governanca/tags.yml inválido:\n- " + "\n- ".join(erros))
    return tags, definicoes
