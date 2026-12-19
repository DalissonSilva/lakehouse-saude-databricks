"""Genie Agent da carteira: só a camada semântica, benchmark versionado e render por ambiente."""
import json
import re

import pytest

import renderizar_genie as rg

ESPACO = rg.PASTA / "genie_carteira.geniespace.json"
METRIC_VIEWS = {"saude_dev.consumo_carteira.mercado", "saude_dev.consumo_carteira.perfil"}
MINIMO_BENCHMARK = 10


@pytest.fixture(scope="module")
def espaco() -> dict:
    assert ESPACO.exists(), f"{ESPACO.name} ausente: rode bundle generate genie-space"
    return json.loads(ESPACO.read_text(encoding="utf-8"))


def _textos(no) -> list[str]:
    """Todas as strings do JSON, em qualquer profundidade."""
    if isinstance(no, str):
        return [no]
    if isinstance(no, dict):
        return [t for v in no.values() for t in _textos(v)]
    if isinstance(no, list):
        return [t for v in no for t in _textos(v)]
    return []


# ------------------------------------------------------------------ o espaço gerado

def test_fontes_sao_so_as_metric_views_certificadas(espaco):
    # O generate lista as metric views em data_sources.tables (visto em 19/12/2026, CLI v1.31.0).
    # Lê as duas chaves: o que importa é que nenhuma fonte fique fora das duas metric views.
    fontes = espaco.get("data_sources", {})
    ids = {f["identifier"] for chave in ("tables", "metric_views") for f in fontes.get(chave, [])}
    assert ids == METRIC_VIEWS, f"fontes fora da camada semântica: {sorted(ids - METRIC_VIEWS)}"


def test_todo_sql_do_espaco_fica_na_camada_semantica(espaco):
    rg.conferir(ESPACO.read_text(encoding="utf-8"), ESPACO.name)


def _sql(pergunta: dict) -> str:
    return "".join(t for a in pergunta.get("answer", []) if a.get("format") == "SQL"
                   for t in a.get("content", []))


def test_benchmark_versionado_com_sql(espaco):
    perguntas = espaco.get("benchmarks", {}).get("questions", [])
    com_sql = [q for q in perguntas if _sql(q).strip()]
    assert len(com_sql) >= MINIMO_BENCHMARK, f"benchmark com {len(com_sql)} perguntas com SQL"
    for q in com_sql:
        assert "MEASURE(" in _sql(q).upper(), f"benchmark sem MEASURE(): {''.join(q['question'])}"


def test_pergunta_sem_sql_tem_criterio(espaco):
    # Sem SQL só quando a resposta certa é recusar (ex.: perfil por operadora): o critério de
    # avaliação é o que diz ao avaliador o que é certo e o que é errado.
    for q in espaco.get("benchmarks", {}).get("questions", []):
        if not _sql(q).strip():
            assert "".join(q.get("evaluation_note", [])).strip(), \
                f"pergunta sem SQL e sem critério: {''.join(q['question'])}"


def test_benchmark_nao_depende_da_data_de_hoje(espaco):
    sqls = " ".join(_textos(espaco.get("benchmarks", {})))
    assert not re.search(r"current_date|current_timestamp|now\(\)", sqls, re.I), \
        "benchmark com data relativa: o resultado esperado mudaria sozinho"


def test_instrucoes_carregam_as_regras_do_dominio(espaco):
    texto = " ".join(_textos(espaco.get("instructions", {}))).lower()
    for regra in ("estoque", "cobertura", "xx"):
        assert regra in texto, f"instruções sem a regra de {regra}"


# ------------------------------------------------------------------ render por ambiente

def test_render_troca_o_catalogo_de_todas_as_referencias():
    texto = ESPACO.read_text(encoding="utf-8")
    novo = rg.renderizar(texto, "saude_prd")
    assert "saude_dev" not in novo
    assert rg.referencias(novo) == {("saude_prd", "consumo_carteira")}


def test_render_em_dev_nao_muda_nada():
    texto = ESPACO.read_text(encoding="utf-8")
    assert rg.renderizar(texto, "saude_dev") == texto


@pytest.mark.parametrize("referencia", [
    "saude_dev.gold_carteira.f_mercado_operadora_uf",
    "saude_dev.silver_ans.icb_beneficiarios",
    "saude_prd.consumo_carteira.mercado",
    "`saude_dev`.`gold_carteira`.`d_operadora`",
])
def test_referencia_fora_da_camada_semantica_e_recusada(referencia):
    texto = f'{{"sql": ["SELECT * FROM saude_dev.consumo_carteira.mercado JOIN {referencia}"]}}'
    with pytest.raises(ValueError, match="fora de saude_dev.consumo_carteira"):
        rg.renderizar(texto, "saude_prd")


def test_espaco_sem_referencia_e_recusado():
    with pytest.raises(ValueError, match="nenhuma referência"):
        rg.renderizar('{"sql": ["SELECT 1"]}', "saude_prd")


@pytest.mark.parametrize("catalogo", ["saude_prd; DROP", "SAUDE_PRD", "outro", ""])
def test_catalogo_fora_do_padrao_e_recusado(catalogo):
    with pytest.raises(ValueError, match="catálogo inválido"):
        rg.renderizar('{"x": "saude_dev.consumo_carteira.mercado"}', catalogo)


def test_main_reescreve_a_copia_e_informa(tmp_path, monkeypatch, capsys):
    arq = tmp_path / "x.geniespace.json"
    arq.write_text('{"a": "saude_dev.consumo_carteira.mercado", '
                   '"b": "FROM saude_dev.consumo_carteira.perfil"}', encoding="utf-8")
    monkeypatch.setattr("sys.argv", ["renderizar_genie.py", "--catalogo", "saude_prd", "--pasta", str(tmp_path)])
    rg.main()
    assert "saude_dev" not in arq.read_text(encoding="utf-8")
    assert "2 referência(s)" in capsys.readouterr().out


def test_main_sem_espaco_falha(tmp_path, monkeypatch):
    monkeypatch.setattr("sys.argv", ["renderizar_genie.py", "--catalogo", "saude_prd", "--pasta", str(tmp_path)])
    with pytest.raises(SystemExit, match="nenhum"):
        rg.main()


# ------------------------------------------------------------------ Ask Genie do painel

PRD = "0123456789abcdef0123456789abcdef"


def test_painel_versionado_com_ask_genie_vinculado():
    texto = rg.PAINEL.read_text(encoding="utf-8")
    assert len(rg.OVERRIDE.findall(texto)) == 1, "painel sem o Ask Genie vinculado ao agente"


def test_vincular_troca_o_agente_do_painel():
    novo = rg.vincular_painel(rg.PAINEL.read_text(encoding="utf-8"), PRD)
    assert rg.OVERRIDE.findall(novo) == [('"overrideId": "', PRD, '"')]


@pytest.mark.parametrize("genie_id", ["", "abc", PRD.upper(), PRD + "0", "null"])
def test_id_de_agente_invalido_e_recusado(genie_id):
    with pytest.raises(ValueError, match="id de agente inválido"):
        rg.vincular_painel('{"overrideId": "' + PRD + '"}', genie_id)


def test_painel_sem_vinculo_falha():
    with pytest.raises(ValueError, match="0 overrideId"):
        rg.vincular_painel('{"uiSettings": {}}', PRD)


def test_main_vincula_o_painel_quando_recebe_o_id(tmp_path, monkeypatch, capsys):
    (tmp_path / "x.geniespace.json").write_text('{"a": "saude_dev.consumo_carteira.mercado"}', encoding="utf-8")
    painel = tmp_path / "p.lvdash.json"
    painel.write_text('{"genieSpace": {"overrideId": "' + "f" * 32 + '"}}', encoding="utf-8")
    monkeypatch.setattr("sys.argv", ["renderizar_genie.py", "--catalogo", "saude_prd", "--pasta", str(tmp_path),
                                     "--genie-id", PRD, "--painel", str(painel)])
    rg.main()
    assert PRD in painel.read_text(encoding="utf-8")
    assert "Ask Genie vinculado" in capsys.readouterr().out


def test_main_so_com_genie_id_nao_toca_no_geniespace(tmp_path, monkeypatch):
    # Entre os dois deploys do CD o .geniespace.json já está com saude_prd: não pode ser conferido de novo.
    espaco = tmp_path / "x.geniespace.json"
    espaco.write_text('{"a": "saude_prd.consumo_carteira.mercado"}', encoding="utf-8")
    painel = tmp_path / "p.lvdash.json"
    painel.write_text('{"genieSpace": {"overrideId": "' + "f" * 32 + '"}}', encoding="utf-8")
    monkeypatch.setattr("sys.argv", ["renderizar_genie.py", "--pasta", str(tmp_path),
                                     "--genie-id", PRD, "--painel", str(painel)])
    rg.main()
    assert "saude_prd" in espaco.read_text(encoding="utf-8")
    assert PRD in painel.read_text(encoding="utf-8")


def test_main_sem_argumento_falha(monkeypatch):
    monkeypatch.setattr("sys.argv", ["renderizar_genie.py"])
    with pytest.raises(SystemExit):
        rg.main()
