"""Glossário de indicadores: uma linha por medida, dimensão e indicador calculado no painel.

A definição (nome, regra, fórmula, sinônimos) vem do YAML das metric views; a responsabilidade,
de tags.yml. Ninguém escreve o glossário à mão. As mesmas linhas geram duas saídas:

  consumo_carteira.glossario_indicadores   view lida pela página 6 do dashboard. Publicada
                                           pelo aplicar_tags.py, depois das tags.
  docs/dicionario_indicadores.md           dicionário para leitura no GitHub:
                                             python governanca/glossario.py
                                           O CI falha se estiver desatualizado.
"""
import sys

import padrao

DESTINO = padrao.RAIZ / "docs" / "dicionario_indicadores.md"
VIEW = "glossario_indicadores"
MEDIDA, PAINEL, DIMENSAO, TECNICA = "Indicador", "Calculado no painel", "Dimensão", "Medida técnica"
TIPOS = (MEDIDA, PAINEL, DIMENSAO, TECNICA)
COLUNAS = {
    "ordem": "Ordem de exibição",
    "tipo": "Indicador, Calculado no painel, Dimensão ou Medida técnica",
    "nome": "Nome técnico: coluna da metric view ou da consulta do painel",
    "rotulo": "Nome de exibição",
    "definicao": "Regra de negócio",
    "formula": "Expressão da metric view ou cálculo do painel",
    "sinonimos": "Outros nomes usados pelas áreas",
    "metric_views": "Metric views em que está disponível",
    "nivel_indicador": "Nível de decisão que atende. Só em indicador",
    "data_owner": "Gerência que responde pela regra",
    "data_steward": "Nível de quem cuida no dia a dia",
    "sla": "Periodicidade de atualização combinada",
    "status": "Situação da regra de negócio",
}


def linhas(tags: dict, definicoes: dict, do_painel: list[dict]) -> list[dict]:
    """Linhas do glossário. Coluna presente em duas metric views vira uma linha só."""
    rotulos = {k: v["valores"] for k, v in tags["tags_controladas"].items()}
    por_alvo = padrao.desejadas(tags, definicoes)
    tecnicas = tags["medidas_tecnicas"] or []

    def responsabilidade(t):
        return {k: rotulos[k][t[k]] if k in t else None for k in (*padrao.OBRIGATORIAS, padrao.NIVEL)}

    por_nome: dict[str, dict] = {}
    for view, d in definicoes.items():
        for chave in ("measures", "dimensions"):
            for c in d[chave]:
                nome = c["name"]
                tipo = DIMENSAO if chave == "dimensions" else TECNICA if nome in tecnicas else MEDIDA
                nova = {"tipo": tipo, "nome": nome, "rotulo": c["display_name"], "definicao": c["comment"],
                        "formula": " ".join(str(c["expr"]).split()),
                        "sinonimos": ", ".join(c.get("synonyms") or []) or None,
                        "metric_views": view, **responsabilidade(por_alvo[(view, nome)])}
                atual = por_nome.setdefault(nome, nova)
                if atual is nova:
                    continue
                difere = [k for k in nova if k != "metric_views" and nova[k] != atual[k]]
                if difere:
                    raise ValueError(f"'{nome}' tem {', '.join(difere)} diferente entre "
                                     f"{atual['metric_views']} e {view}: um indicador, uma definição")
                atual["metric_views"] += f", {view}"

    for i in do_painel:
        if i["nome"] in por_nome:
            raise ValueError(f"'{i['nome']}' já existe na metric view: tirar de indicadores_painel.yml")
        herdadas = {k: v for k, v in por_alvo[(i["metric_view"], None)].items() if k != "status"}
        por_nome[i["nome"]] = {
            "tipo": PAINEL, "nome": i["nome"], "rotulo": i["rotulo"], "definicao": i["definicao"],
            "formula": i["formula"], "sinonimos": ", ".join(i.get("sinonimos") or []) or None,
            "metric_views": i["metric_view"], **responsabilidade({**herdadas, "status": "em_validacao"})}

    ordenadas = sorted(por_nome.values(), key=lambda l: TIPOS.index(l["tipo"]))   # estável
    return [{"ordem": n, **l} for n, l in enumerate(ordenadas, 1)]


def carregar() -> list[dict]:
    tags, definicoes = padrao.carregar()
    return linhas(tags, definicoes, padrao.ler_yaml("indicadores_painel.yml")["indicadores"])


def _literal(v) -> str:
    if v is None:
        return "NULL"
    if isinstance(v, int):
        return str(v)
    return "'" + str(v).replace("\\", "\\\\").replace("'", "\\'") + "'"


def sql_da_view(ls: list[dict], catalogo: str) -> str:
    """CREATE OR REPLACE VIEW com as linhas do Git: não lê tabela nem guarda dado."""
    if not padrao.mv.CATALOGO_VALIDO.fullmatch(catalogo):
        raise ValueError(f"catálogo inválido: {catalogo!r} (esperado saude_<ambiente>)")
    colunas = ",\n  ".join(f"{c} COMMENT {_literal(d)}" for c, d in COLUNAS.items())
    campos = ", ".join("ordem" if c == "ordem" else f"CAST({c} AS STRING) AS {c}" for c in COLUNAS)
    valores = ",\n  ".join("(" + ", ".join(_literal(l[c]) for c in COLUNAS) + ")" for l in ls)
    return (f"CREATE OR REPLACE VIEW {catalogo}.{padrao.mv.ESQUEMA}.{VIEW} (\n  {colunas}\n)\n"
            "COMMENT 'Glossário de indicadores da carteira. Gerado do repositório "
            "(governanca/glossario.py) a cada deploy: não editar aqui.'\n"
            f"AS SELECT {campos}\nFROM VALUES\n  {valores}\nAS t({', '.join(COLUNAS)})")


def markdown(ls: list[dict]) -> str:
    def cel(v):
        return "–" if v is None else str(v).replace("|", "\\|")

    def tabela(cabecalho, campos, tipo):
        saida = ["| " + " | ".join(cabecalho) + " |", "|" + "---|" * len(cabecalho)]
        return saida + ["| " + " | ".join(cel(f(l)) for f in campos) + " |" for l in ls if l["tipo"] == tipo]

    def campo(c):
        return lambda l: l[c]

    def codigo(c):
        return lambda l: f"`{l[c]}`"

    def responsavel(l):
        return f"{l['data_owner']} · {l['data_steward']}"

    ind = (["Indicador", "Nome técnico", "Definição", "Fórmula", "Nível", "Owner · steward", "SLA", "Status",
            "Metric views"],
           [campo("rotulo"), codigo("nome"), campo("definicao"), codigo("formula"), campo("nivel_indicador"),
            responsavel, campo("sla"), campo("status"), campo("metric_views")])
    painel = (["Indicador", "Nome técnico", "Definição", "Cálculo", "Owner · steward", "SLA", "Status", "Origem"],
              [campo("rotulo"), codigo("nome"), campo("definicao"), campo("formula"), responsavel, campo("sla"),
               campo("status"), campo("metric_views")])
    dim = (["Dimensão", "Nome técnico", "Definição", "Sinônimos", "Owner · steward", "Status", "Metric views"],
           [campo("rotulo"), codigo("nome"), campo("definicao"), campo("sinonimos"), responsavel, campo("status"),
            campo("metric_views")])
    tec = (["Medida", "Nome técnico", "Definição", "Fórmula", "Metric views"],
           [campo("rotulo"), codigo("nome"), campo("definicao"), codigo("formula"), campo("metric_views")])
    return "\n".join([
        "# Dicionário de indicadores", "",
        "<!-- Gerado por governanca/glossario.py. Não editar: mudar a fonte e rodar o gerador. -->", "",
        "A definição vem das metric views (`consumo/metric_views/`) e a responsabilidade, de",
        "`governanca/tags.yml`. O mesmo conteúdo está em `consumo_carteira.glossario_indicadores`; a página de",
        "glossário do dashboard mostra só os indicadores das metric views. Como mudar: [processo](processo_indicadores_governanca.md).", "",
        "## Indicadores", "", "Medidas das metric views, com tag no Unity Catalog.", "", *tabela(*ind, MEDIDA), "",
        "## Indicadores calculados no painel", "",
        "Fórmula na consulta do dashboard, sobre as medidas acima. Não são coluna do Unity Catalog e não",
        "recebem tag: owner, steward e SLA são os da metric view de origem.", "", *tabela(*painel, PAINEL), "",
        "## Dimensões", "", *tabela(*dim, DIMENSAO), "",
        "## Medidas técnicas", "", "Usadas na reconciliação. Não são indicador de negócio.", "",
        *tabela(*tec, TECNICA), ""])


def main() -> None:
    ls = carregar()
    DESTINO.write_text(markdown(ls), encoding="utf-8")
    print(f"{DESTINO.relative_to(padrao.RAIZ)}: {len(ls)} linhas")


if __name__ == "__main__":
    sys.exit(main())
