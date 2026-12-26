"""Governança (governanca/): padrão de tags, aplicação, glossário e tipo de PR."""
import copy
import json
import re
from types import SimpleNamespace

import pytest
import yaml

import aplicar_tags as at
import classificar_pr
import glossario
import padrao

TAGS, DEFS = padrao.ler_yaml("tags.yml"), padrao.ler_definicoes()


# ------------------------------------------------------------------ padrão

def test_padrao_do_repositorio_e_valido():
    assert padrao.validar(TAGS, DEFS) == []


@pytest.mark.parametrize("mudar,erro", [
    (lambda t: t["nivel_indicador"].pop("saldo_movimentacao"), "medida 'saldo_movimentacao' sem nivel_indicador"),
    (lambda t: t["nivel_indicador"].update(uf="tatico"), "'uf': nível ou medida técnica só vale para medida"),
    (lambda t: t["nivel_indicador"].update(inexistente="tatico"), "'inexistente' não existe"),
    (lambda t: t["excecoes"].update(uf={"data_owner": "ger_mercado"}), "'ger_mercado' não é permitido"),
    (lambda t: t["excecoes"].update(uf={"dataowner": "x"}), "tag 'dataowner' não é controlada"),
    (lambda t: t["metric_views"]["perfil"]["padrao"].pop("sla"), "perfil: sem padrão para sla"),
    (lambda t: t["metric_views"].pop("mercado"), "mercado: sem padrão"),
    (lambda t: t["nivel_indicador"].update(linhas_origem="tatico"), "medida técnica 'linhas_origem' não leva"),
])
def test_padrao_incompleto_e_recusado(mudar, erro):
    t = copy.deepcopy(TAGS)
    mudar(t)
    assert any(erro in e for e in padrao.validar(t, DEFS)), padrao.validar(t, DEFS)


def test_toda_coluna_tem_responsavel_e_so_medida_tem_nivel():
    alvo = padrao.desejadas(TAGS, DEFS)
    for (view, coluna), tags in alvo.items():
        assert set(padrao.OBRIGATORIAS) <= set(tags), (view, coluna)
        assert (padrao.NIVEL in tags) == (coluna in TAGS["nivel_indicador"])
    assert len(alvo) == 36                    # 2 views + 34 colunas


def test_excecao_vence_o_padrao():
    t = copy.deepcopy(TAGS)
    t["excecoes"] = {"beneficiarios_aderidos": {"status": "em_validacao"}}
    alvo = padrao.desejadas(t, DEFS)
    assert alvo[("mercado", "beneficiarios_aderidos")]["status"] == "em_validacao"
    assert alvo[("mercado", "beneficiarios_ativos")]["status"] == "oficial"


def test_sql_das_tags_controladas_igual_ao_yaml():
    sql = (padrao.RAIZ / "governanca" / "tags_controladas.sql").read_text(encoding="utf-8")
    no_sql = {k: (d, re.findall(r"'(\w+)'", v)) for k, d, v in
              re.findall(r"^CREATE GOVERNED TAG (\w+) DESCRIPTION '([^']*)' VALUES \((.*)\);$", sql, re.M)}
    assert no_sql == {k: (v["descricao"], list(v["valores"])) for k, v in TAGS["tags_controladas"].items()}


# ------------------------------------------------------------------ aplicação

class Catalogo:
    """Unity Catalog em memória: executa os ALTER e responde às leituras de tags."""

    def __init__(self, tags=None, controladas=None, ignorar_alter=False):
        self.tags, self.comandos, self.ignorar = copy.deepcopy(tags or {}), [], ignorar_alter
        self.controladas = controladas or {k: list(v["valores"]) for k, v in TAGS["tags_controladas"].items()}

    def execute_statement(self, statement, warehouse_id, **kw):
        dados = None
        if statement == "SHOW GOVERNED TAGS":
            dados = [[k, "id", "", json.dumps(v)] for k, v in self.controladas.items()]
        elif statement.startswith("SELECT"):
            dados = [[v, c, k, x] for (v, c), t in self.tags.items() for k, x in t.items()]
        else:
            self.comandos.append(statement)
            m = re.match(r"ALTER VIEW \w+\.\w+\.(\w+)(?: ALTER COLUMN `(\w+)`)? (SET|UNSET) TAGS \((.*)\)$", statement)
            if m and not self.ignorar:
                alvo = self.tags.setdefault((m[1], m[2]), {})
                if m[3] == "SET":
                    alvo.update(re.findall(r"'(\w+)' = '(\w+)'", m[4]))
                else:
                    for k in re.findall(r"'(\w+)'", m[4]):
                        del alvo[k]
        return SimpleNamespace(statement_id="1", result=SimpleNamespace(data_array=dados),
                               status=SimpleNamespace(state=SimpleNamespace(value="SUCCEEDED"), error=None))


def _w(**kw):
    c = Catalogo(**kw)
    return SimpleNamespace(statement_execution=c), c


ALVO = padrao.desejadas(TAGS, DEFS)


def test_catalogo_vazio_recebe_todas_as_tags_e_depois_o_glossario():
    w, c = _w()
    at.aplicar(w, "wh", "saude_dev")
    assert c.tags == ALVO
    assert len(c.comandos) == 37 and c.comandos[-1].startswith(
        "CREATE OR REPLACE VIEW saude_dev.consumo_carteira.glossario_indicadores")
    assert not any("WITH METRICS" in x for x in c.comandos)      # governança não recria metric view


def test_catalogo_igual_ao_git_so_republica_o_glossario():
    w, c = _w(tags=ALVO)
    at.aplicar(w, "wh", "saude_dev")
    assert len(c.comandos) == 1


def test_so_a_diferenca_e_aplicada_e_tag_fora_do_git_sai():
    tags = copy.deepcopy(ALVO)
    tags[("mercado", "uf")]["nivel_indicador"] = "tatico"           # marcada pela tela
    tags[("perfil", "beneficiarios_ativos")]["data_owner"] = "gerencia_dados"
    w, c = _w(tags=tags)
    at.aplicar(w, "wh", "saude_prd", owner="grp_lakehouse_engenharia")
    assert c.comandos[:2] == [
        "ALTER VIEW saude_prd.consumo_carteira.mercado ALTER COLUMN `uf` UNSET TAGS ('nivel_indicador')",
        "ALTER VIEW saude_prd.consumo_carteira.perfil ALTER COLUMN `beneficiarios_ativos` "
        "SET TAGS ('data_owner' = 'gerencia_mercado')"]
    assert c.comandos[-1].endswith("glossario_indicadores OWNER TO `grp_lakehouse_engenharia`")
    assert c.tags == ALVO


def test_simular_nao_grava():
    w, c = _w()
    assert "36 comando(s), nada foi gravado" in at.aplicar(w, "wh", "saude_dev", simular=True)[2]
    assert c.comandos == []


def test_catalogo_que_nao_ficou_igual_ao_git_falha_sem_publicar():
    w, c = _w(ignorar_alter=True)
    with pytest.raises(SystemExit) as e:
        at.aplicar(w, "wh", "saude_dev")
    assert e.value.code == 1 and not any("glossario" in x for x in c.comandos)


@pytest.mark.parametrize("controladas,erro", [
    ({"data_owner": ["gerencia_mercado"]}, "'sla' não é tag controlada"),
    ({**{k: list(v["valores"]) for k, v in TAGS["tags_controladas"].items()}, "sla": ["diario"]},
     "'mensal' não está na lista de sla"),
])
def test_tag_nao_controlada_interrompe_antes_de_gravar(controladas, erro):
    w, c = _w(controladas=controladas)
    with pytest.raises(SystemExit, match=erro):
        at.aplicar(w, "wh", "saude_dev")
    assert c.comandos == []


# ------------------------------------------------------------------ glossário

def test_dicionario_do_repositorio_esta_atualizado():
    assert glossario.DESTINO.read_text(encoding="utf-8") == glossario.markdown(glossario.carregar()), \
        "rodar: python governanca/glossario.py"


def test_glossario_cobre_toda_medida_e_dimensao_uma_vez():
    nomes = [l["nome"] for l in glossario.carregar()]
    colunas = {c["name"] for d in DEFS.values() for c in d["measures"] + d["dimensions"]}
    assert len(nomes) == len(set(nomes)) and colunas <= set(nomes)


def test_definicao_divergente_entre_metric_views_e_recusada():
    d = copy.deepcopy(DEFS)
    d["perfil"]["measures"][0]["comment"] = "outra regra"
    with pytest.raises(ValueError, match="'beneficiarios_ativos' tem definicao diferente"):
        glossario.linhas(TAGS, d, [])


def test_literal_escapa_aspas_e_barra():
    assert glossario._literal("a'b\\c") == r"'a\'b\\c'"
    assert glossario._literal(None) == "NULL"


def test_indicador_do_painel_existe_na_consulta_e_na_tela():
    painel = json.loads((padrao.RAIZ / "src/dashboards/carteira_beneficiarios.lvdash.json").read_text(encoding="utf-8"))
    consultas = {d["name"]: "".join(d["queryLines"]) for d in painel["datasets"]}
    na_tela = {(q["query"]["datasetName"], campo) for p in painel["pages"] for l in p["layout"]
               for q in l["widget"].get("queries", []) for f in q["query"].get("fields", [])
               for campo in re.findall(r"`(\w+)`", f["expression"])}
    for i in padrao.ler_yaml("indicadores_painel.yml")["indicadores"]:
        assert re.search(rf"\b{i['nome']}\b", consultas[i["dataset"]]), i["nome"]
        assert (i["dataset"], i["nome"]) in na_tela, f"{i['nome']} não aparece em nenhum visual"


def test_pagina_do_glossario_mostra_so_as_medidas_com_nivel_e_owner():
    painel = json.loads((padrao.RAIZ / "src/dashboards/carteira_beneficiarios.lvdash.json").read_text(encoding="utf-8"))
    pagina = next(p for p in painel["pages"] if p["name"] == "glossario")
    sql = next("".join(d["queryLines"]) for d in painel["datasets"] if d["name"] == "ds_glossario_indicadores")
    assert f"FROM {glossario.VIEW}\n" in sql and f"WHERE tipo = '{glossario.MEDIDA}'\n" in sql
    colunas = re.search(r"SELECT (.*)\n", sql)[1].split(", ")
    assert set(colunas) <= set(glossario.COLUNAS)
    na_tela = {f["name"] for l in pagina["layout"] for q in l["widget"].get("queries", []) for f in q["query"]["fields"]}
    assert na_tela == set(colunas) - {"ordem"}
    linhas = [l for l in glossario.carregar() if l["tipo"] == glossario.MEDIDA]
    assert {l["nome"] for l in linhas} == set(TAGS["nivel_indicador"])
    assert all(l["nivel_indicador"] and l["data_owner"] for l in linhas)


# ------------------------------------------------------------------ esteira

@pytest.mark.parametrize("arquivos,tipo", [
    (["governanca/tags.yml", "docs/dicionario_indicadores.md"], "governança"),
    (["consumo/metric_views/mercado.sql", "governanca/tags.yml"], "indicador"),
    (["consumo/metric_views/mercado.sql"], "indicador"),
    (["src/pipeline/gold/fatos.sql", "tests/test_x.py"], "engenharia"),
    (["resources/pipeline_lakehouse_saude.yml"], "engenharia"),
    (["src/dashboards/carteira_beneficiarios.lvdash.json", "README.md"], "apoio"),
    ([], "apoio"),
])
def test_tipo_do_pr(arquivos, tipo):
    assert classificar_pr.classificar(arquivos)[0] == tipo


@pytest.mark.parametrize("outro", ["consumo/metric_views/perfil.sql", "governanca/tags.yml"])
def test_engenharia_nao_se_mistura(outro):
    with pytest.raises(ValueError, match="PR mistura áreas"):
        classificar_pr.classificar(["src/pipeline/gold/fatos.sql", outro])


def test_cd_aplica_tags_depois_da_metric_view_e_sem_recria_la_no_pr_de_governanca():
    cd = yaml.safe_load((padrao.RAIZ / ".github/workflows/cd.yml").read_text(encoding="utf-8"))
    consumo = cd["jobs"]["consumo"]
    comandos = [p.get("run", "") for p in consumo["steps"]]
    view = next(n for n, c in enumerate(comandos) if "aplicar_metric_views.py" in c)
    tags = next(n for n, c in enumerate(comandos) if "aplicar_tags.py" in c)
    assert view < tags
    assert consumo["steps"][view]["if"] == "needs.mudancas.outputs.metric_views == 'true'"
    assert cd["jobs"]["implantar"]["if"] == "needs.mudancas.outputs.bundle == 'true'"
