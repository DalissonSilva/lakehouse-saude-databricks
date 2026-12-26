"""Identidade de prd: objetos do service principal, acesso por grupo, nenhum id no repositório.

Lê os arquivos do repositório; nada fala com o Databricks.
"""
import re
from pathlib import Path

import pytest
import yaml

import aplicar_metric_views as mv

RAIZ = Path(__file__).resolve().parents[1]
GRUPOS = {"grp_lakehouse_sp_prd", "grp_lakehouse_engenharia", "grp_consumo_carteira_leitores"}


@pytest.fixture(scope="module")
def bundle():
    return yaml.safe_load((RAIZ / "databricks.yml").read_text(encoding="utf-8"))


def test_application_id_fora_do_repositorio(bundle):
    var = bundle["variables"]["sp_prd"]
    assert var["default"] == "" and "lookup" not in var     # lookup usa SCIM, fora do escopo do token
    for t in bundle["targets"].values():
        assert "sp_prd" not in t.get("variables", {})
    assert not re.search(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
                         (RAIZ / "databricks.yml").read_text(encoding="utf-8"))


def _wf(nome):
    return yaml.safe_load((RAIZ / ".github" / "workflows" / nome).read_text(encoding="utf-8"))


@pytest.mark.parametrize("nome,job", [("ci.yml", "validar"), ("cd.yml", "implantar")])
def test_bundle_de_prd_recebe_o_sp_da_variavel_do_github(nome, job):
    j = _wf(nome)["jobs"][job]
    assert j["env"]["BUNDLE_VAR_sp_prd"] == "${{ vars.SP_PRD_APPLICATION_ID }}"
    passos = [p.get("name") for p in j["steps"]]
    assert passos.index("SP de prd configurado") < passos.index("Bundle válido em prd")


def test_metric_views_sao_do_grupo_e_nao_de_pessoa_nem_do_sp():
    # Não admin só transfere view para grupo do qual faz parte: o dono é o grupo da engenharia.
    assert mv.GRUPO_DONO in GRUPOS
    assert mv.owner_das_views("saude_prd") == mv.GRUPO_DONO


def test_pipeline_de_prd_roda_como_o_sp(bundle):
    pipeline = bundle["targets"]["prd"]["resources"]["pipelines"]["lakehouse_saude"]
    assert pipeline["run_as"] == {"service_principal_name": "${var.sp_prd}"}
    # IS_OWNER exige admin do workspace e do metastore; o owner fica com quem implanta.
    assert "permissions" not in pipeline


def test_dev_continua_com_quem_implanta(bundle):
    # Declarado porque a API não aceita voltar o run_as a nulo; nunca o SP nem um e-mail fixo.
    assert bundle["targets"]["dev"]["resources"] == {
        "pipelines": {"lakehouse_saude": {"run_as": {"user_name": "${workspace.current_user.userName}"}}}
    }
    assert "run_as" not in bundle and "run_as" not in bundle["targets"]["dev"]


def test_gestao_de_prd_por_grupo_mais_a_identidade_que_implanta(bundle):
    # Pessoa nominal nunca: além do grupo, só quem implanta, por interpolação (pedido da CLI).
    assert bundle["targets"]["prd"]["permissions"] == [
        {"level": "CAN_MANAGE", "group_name": "grp_lakehouse_engenharia"},
        {"level": "CAN_MANAGE", "user_name": "${workspace.current_user.userName}"},
        {"level": "CAN_VIEW", "group_name": "grp_lakehouse_sp_prd"}]   # SP lê o código do bundle


@pytest.mark.parametrize("arquivo", sorted((RAIZ / "resources").glob("*.yml")))
def test_recursos_sem_permissao_por_pessoa(arquivo):
    texto = arquivo.read_text(encoding="utf-8")
    assert "user_name:" not in texto, "permissão por pessoa: use group_name"
    for grupo in re.findall(r"group_name:\s*(\S+)", texto):
        assert grupo in GRUPOS, f"grupo fora do desenho: {grupo}"


def test_grants_so_para_grupos_e_sem_email():
    sql = (RAIZ / "infra" / "grupos_e_permissoes.sql").read_text(encoding="utf-8")
    ativos = "\n".join(l for l in sql.splitlines() if not l.lstrip().startswith("--"))
    destinos = re.findall(r"\bTO\s+`([^`]+)`", ativos)
    assert destinos and set(destinos) == GRUPOS
    assert "@" not in ativos


def test_cd_continua_sem_segredo_novo():
    # Escolha do projeto: o CD segue com a credencial atual; o SP não tem segredo.
    for wf in (RAIZ / ".github" / "workflows").glob("*.yml"):
        assert "CLIENT_SECRET" not in wf.read_text(encoding="utf-8"), wf.name
