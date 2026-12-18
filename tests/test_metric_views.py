"""Metric views (consumo/): template único por ambiente, YAML documentado e aplicação."""
import re
from types import SimpleNamespace

import pytest
import yaml

import aplicar_metric_views as mv

TODAS = mv.METRIC_VIEWS + [mv.CONFERENCIA]


def _yaml(sql: str) -> dict:
    corpo = re.search(r"AS \$\$\n(.*)\n\$\$", sql, re.S)
    assert corpo, "metric view sem corpo YAML entre $$"
    return yaml.safe_load(corpo.group(1))


# ------------------------------------------------------------------ templates

@pytest.mark.parametrize("nome", TODAS)
def test_template_nao_fixa_catalogo(nome):
    sql = (mv.PASTA / f"{nome}.sql").read_text(encoding="utf-8")
    assert not re.search(r"\bsaude_(dev|hml|prd)\b", sql), "catálogo por extenso no template"
    assert mv.MARCADOR in sql


@pytest.mark.parametrize("nome", TODAS)
@pytest.mark.parametrize("catalogo", ["saude_dev", "saude_prd"])
def test_render_troca_todo_marcador_e_gera_um_comando(nome, catalogo):
    sql = mv.renderizar(nome, catalogo)
    assert "{{" not in sql and "}}" not in sql
    assert catalogo in sql
    assert not sql.endswith(";")
    fora_do_yaml = re.sub(r"\$\$.*?\$\$", "", sql, flags=re.S)
    sem_comentario = re.sub(r"--[^\n]*", "", fora_do_yaml)
    assert ";" not in sem_comentario, "mais de um comando no arquivo"


@pytest.mark.parametrize("catalogo", ["saude_dev; DROP", "SAUDE_PRD", "outro", "saude_", ""])
def test_catalogo_fora_do_padrao_e_recusado(catalogo):
    with pytest.raises(ValueError, match="catálogo inválido"):
        mv.renderizar("mercado", catalogo)


@pytest.mark.parametrize("nome", mv.METRIC_VIEWS)
def test_metric_view_e_criada_no_esquema_de_consumo_do_catalogo(nome):
    sql = mv.renderizar(nome, "saude_prd")
    assert sql.split("\n")[3] == f"CREATE OR REPLACE VIEW saude_prd.consumo_carteira.{nome}"
    doc = _yaml(sql)
    fontes = [doc["source"]] + [j["source"] for j in doc.get("joins", [])]
    assert all(f.startswith("saude_prd.gold_carteira.") for f in fontes)


# ------------------------------------------------------------------ documentação (YAML 1.1)

@pytest.mark.parametrize("nome", mv.METRIC_VIEWS)
def test_yaml_documenta_toda_dimensao_e_medida(nome):
    doc = _yaml(mv.renderizar(nome, "saude_dev"))
    assert str(doc["version"]) == "1.1"
    nomes = [c["name"] for c in doc["dimensions"] + doc["measures"]]
    assert len(nomes) == len(set(nomes)), "nome repetido entre dimensões e medidas"
    for campo in doc["dimensions"] + doc["measures"]:
        assert campo.get("display_name"), f"{campo['name']} sem display_name"
        assert campo.get("comment"), f"{campo['name']} sem comment"
    for medida in doc["measures"]:
        assert medida.get("format"), f"medida {medida['name']} sem format"
    for j in doc.get("joins", []):
        assert j["name"] not in nomes, f"join {j['name']} com nome de campo (INVALID_EXTRACT_BASE_FIELD_TYPE)"


@pytest.mark.parametrize("nome", mv.METRIC_VIEWS)
def test_conferencia_usa_as_medidas_que_existem(nome):
    medidas = {m["name"] for m in _yaml(mv.renderizar(nome, "saude_dev"))["measures"]}
    usadas = set(re.findall(r"MEASURE\((\w+)\)", mv.renderizar(mv.CONFERENCIA, "saude_dev")))
    assert usadas <= medidas


# ------------------------------------------------------------------ aplicação

class ExecucaoFalsa:
    """Statement Execution API em memória. resultado: linhas devolvidas pela conferência."""

    def __init__(self, resultado=None, falhar_em=None):
        self.comandos, self.resultado, self.falhar_em = [], resultado or [], falhar_em

    def execute_statement(self, statement, warehouse_id, **kw):
        self.comandos.append(statement)
        falhou = self.falhar_em and self.falhar_em in statement
        return SimpleNamespace(
            statement_id=str(len(self.comandos)),
            status=SimpleNamespace(state=SimpleNamespace(value="FAILED" if falhou else "SUCCEEDED"),
                                   error=SimpleNamespace(message="TABLE_OR_VIEW_NOT_FOUND") if falhou else None),
            result=SimpleNamespace(data_array=self.resultado if "MEASURE(" in statement else None),
            manifest=SimpleNamespace(schema=SimpleNamespace(columns=[SimpleNamespace(name="competencia")])),
        )


def _w(**kw):
    return SimpleNamespace(statement_execution=ExecucaoFalsa(**kw))


def test_aplica_certifica_cada_view_logo_depois_do_replace_e_confere_por_ultimo():
    w = _w()
    relatorio = mv.aplicar(w, "wh", "saude_prd")
    cmds = w.statement_execution.comandos
    assert len(cmds) == 5
    assert cmds[0].split("\n")[3] == "CREATE OR REPLACE VIEW saude_prd.consumo_carteira.mercado"
    assert cmds[1] == ("ALTER VIEW saude_prd.consumo_carteira.mercado "
                       "SET TAGS ('system.certification_status' = 'certified')")
    assert cmds[2].split("\n")[3] == "CREATE OR REPLACE VIEW saude_prd.consumo_carteira.perfil"
    assert cmds[3] == ("ALTER VIEW saude_prd.consumo_carteira.perfil "
                       "SET TAGS ('system.certification_status' = 'certified')")
    assert "MEASURE(" in cmds[4]
    assert relatorio[-1] == "- conferência com a silver: 0 divergências"


def test_fora_de_prd_nao_certifica_por_padrao():
    w = _w()
    mv.aplicar(w, "wh", "saude_dev")
    cmds = w.statement_execution.comandos
    assert len(cmds) == 3 and not any(c.startswith("ALTER VIEW") for c in cmds)


def test_fora_de_prd_certifica_quando_pedido():
    w = _w()
    mv.aplicar(w, "wh", "saude_dev", certificar_fora_de_prd=True)
    assert [c for c in w.statement_execution.comandos if c.startswith("ALTER VIEW")] == [
        mv.certificar("saude_dev.consumo_carteira.mercado"),
        mv.certificar("saude_dev.consumo_carteira.perfil")]


def test_falha_na_certificacao_interrompe_a_aplicacao():
    w = _w(falhar_em="ALTER VIEW saude_prd.consumo_carteira.mercado")
    with pytest.raises(RuntimeError):
        mv.aplicar(w, "wh", "saude_prd")
    assert len(w.statement_execution.comandos) == 2      # replace + certificação, parou aí


def test_divergencia_com_a_silver_falha_a_aplicacao(capsys):
    w = _w(resultado=[["2026-09-01"]])
    with pytest.raises(SystemExit) as e:
        mv.aplicar(w, "wh", "saude_prd")
    assert e.value.code == 1
    assert "1 competência(s) divergente(s)" in capsys.readouterr().out


def test_erro_numa_metric_view_interrompe_antes_da_seguinte():
    w = _w(falhar_em="consumo_carteira.mercado\n")
    with pytest.raises(RuntimeError, match="TABLE_OR_VIEW_NOT_FOUND"):
        mv.aplicar(w, "wh", "saude_dev")
    assert len(w.statement_execution.comandos) == 1


def test_sem_conferencia_aplica_e_certifica():
    w = _w()
    mv.aplicar(w, "wh", "saude_prd", conferir=False)
    assert len(w.statement_execution.comandos) == 4


# ------------------------------------------------------------------ owner (grupo dono da regra)

GRUPO = "grp_lakehouse_engenharia"


def test_owner_vai_para_o_grupo_entre_o_replace_e_a_certificacao():
    w = _w()
    relatorio = mv.aplicar(w, "wh", "saude_prd", owner=GRUPO)
    cmds = w.statement_execution.comandos
    assert len(cmds) == 7
    assert cmds[0].split("\n")[3] == "CREATE OR REPLACE VIEW saude_prd.consumo_carteira.mercado"
    assert cmds[1] == f"ALTER VIEW saude_prd.consumo_carteira.mercado OWNER TO `{GRUPO}`"
    assert cmds[2] == mv.certificar("saude_prd.consumo_carteira.mercado")
    assert cmds[4] == f"ALTER VIEW saude_prd.consumo_carteira.perfil OWNER TO `{GRUPO}`"
    assert f"owner {GRUPO}, certificada" in relatorio[2]


def test_sem_owner_nao_transfere():
    w = _w()
    mv.aplicar(w, "wh", "saude_dev")
    assert not any("OWNER TO" in c for c in w.statement_execution.comandos)


@pytest.mark.parametrize("owner", ["1fcaefc9-30bb-4e70-b32e-a780cac6bdb7", "grp_x`; DROP VIEW y; --",
                                   "", "GRP_LAKEHOUSE", "pessoa@empresa.com"])
def test_owner_so_aceita_grupo(owner):
    with pytest.raises(ValueError, match="grupo inválido"):
        mv.transferir("saude_prd.consumo_carteira.mercado", owner)


def test_prd_sempre_transfere_para_o_grupo_dono():
    assert mv.owner_das_views("saude_prd") == mv.GRUPO_DONO == GRUPO


def test_dev_so_transfere_quando_pedido():
    assert mv.owner_das_views("saude_dev") is None
    assert mv.owner_das_views("saude_dev", transferir_fora_de_prd=True) == GRUPO


def test_grupo_invalido_falha_antes_de_aplicar():
    with pytest.raises(ValueError, match="grupo inválido"):
        mv.owner_das_views("saude_prd", "sp-lakehouse-prd")


def test_resumo_so_vai_para_o_github_quando_pedido(tmp_path, monkeypatch, capsys):
    mv.resumo(["## sem destino"])                     # fixture do conftest: sem GITHUB_STEP_SUMMARY
    assert "sem destino" in capsys.readouterr().out
    destino = tmp_path / "resumo.md"
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(destino))
    mv.resumo(["## com destino"])
    assert destino.read_text(encoding="utf-8") == "## com destino\n"
