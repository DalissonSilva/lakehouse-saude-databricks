"""Controle de execuções (extracao/controle.py)."""
import json

import controle

PASTA = "/Volumes/saude_dev/landing/controle/execucoes"


def test_evento_no_github_usa_run_id_e_tentativa(workspace, monkeypatch):
    monkeypatch.setenv("GITHUB_RUN_ID", "123")
    monkeypatch.setenv("GITHUB_RUN_ATTEMPT", "2")
    monkeypatch.setenv("GITHUB_REPOSITORY", "org/repo")
    w = workspace()

    controle.registrar(w, "saude_dev", "etapa", {"status": "sucesso"}, sufixo="carregar")

    caminho = f"{PASTA}/123-2-etapa-carregar.json"
    assert list(w.files.arquivos) == [caminho]
    conteudo = w.files.arquivos[caminho].decode()
    assert "\n" not in conteudo                       # uma linha: Auto Loader sem multiLine
    evento = json.loads(conteudo)
    assert evento["status"] == "sucesso" and evento["catalogo"] == "saude_dev"
    assert evento["url_execucao"] == "https://github.com/org/repo/actions/runs/123"


def test_execucao_local_gera_run_id_proprio(monkeypatch):
    for v in ("GITHUB_RUN_ID", "GITHUB_REPOSITORY", "GITHUB_EVENT_NAME"):
        monkeypatch.delenv(v, raising=False)
    ctx = controle.contexto()
    assert ctx["run_id"].startswith("local-") and ctx["gatilho"] == "local" and ctx["url_execucao"] is None


def test_falha_ao_registrar_nunca_derruba_a_ingestao(workspace, capsys):
    w = workspace(falhar_upload=True)
    controle.registrar(w, "saude_dev", "inicio", {})        # não levanta
    assert "::warning::controle" in capsys.readouterr().out
