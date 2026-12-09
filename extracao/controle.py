"""Registro das execuções da ingestão na landing, para auditoria no Databricks.

A ingestão roda no GitHub Actions, fora do Databricks (restrição do Free). Para que
o Databricks saiba quando cada carga começou, terminou e o que gravou, cada execução
deixa pequenos arquivos JSON de evento na landing:

  /Volumes/<catalogo>/landing/controle/execucoes/<run_id>-<tentativa>-<evento>.json

  inicio            primeiro passo do workflow: parâmetros, gatilho, commit
  etapa-<modo>      gravado pelo extrator ao fim de carregar/verificar, com sucesso
                    ou erro: totais e a lista do que foi gravado
  fim               último passo do workflow (if: always()): status do job

O pipeline lê esses arquivos (stage.execucoes_eventos) e monta uma linha por
execução (stage.execucoes). Mesmo contrato da landing: arquivo imutável, só append.

Regra: registrar NUNCA derruba a ingestão. Falha ao gravar vira aviso no log.

Uso no workflow:
  python extracao/controle.py inicio --catalogo saude_dev --ambiente dev --modo carregar \
      --ufs AL --competencias todas
  python extracao/controle.py fim --catalogo saude_dev --status success
"""
import argparse
import datetime
import io
import json
import os

from databricks.sdk import WorkspaceClient

VERSAO_CONTROLE = "0.1.0"


def pasta(catalogo: str) -> str:
    return f"/Volumes/{catalogo}/landing/controle/execucoes"


def agora_utc() -> str:
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")


def contexto() -> dict:
    """Identificação da execução. Fora do GitHub (execução local) o run_id é gerado
    na hora; nesse caso só o evento de etapa existe e a execução aparece sem início."""
    run_id = os.environ.get("GITHUB_RUN_ID") or "local-" + datetime.datetime.now(
        datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    repo = os.environ.get("GITHUB_REPOSITORY")
    servidor = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    return {
        "run_id": run_id,
        "tentativa": int(os.environ.get("GITHUB_RUN_ATTEMPT", "1")),
        "workflow": os.environ.get("GITHUB_WORKFLOW"),
        "gatilho": os.environ.get("GITHUB_EVENT_NAME", "local"),
        "branch": os.environ.get("GITHUB_REF_NAME"),
        "commit": os.environ.get("GITHUB_SHA"),
        "url_execucao": f"{servidor}/{repo}/actions/runs/{run_id}" if repo else None,
    }


def registrar(w: WorkspaceClient, catalogo: str, evento: str, dados: dict,
              sufixo: str | None = None) -> None:
    """Grava um evento. Nunca levanta exceção: o registro é auxiliar à carga."""
    ctx = contexto()
    nome = f"{ctx['run_id']}-{ctx['tentativa']}-{evento}{'-' + sufixo if sufixo else ''}.json"
    registro = {"evento": evento, "registrado_em": agora_utc(), "catalogo": catalogo,
                "versao_controle": VERSAO_CONTROLE, **ctx, **dados}
    try:
        # Uma linha só: o Auto Loader lê JSON por linha sem multiLine
        w.files.upload(f"{pasta(catalogo)}/{nome}",
                       io.BytesIO(json.dumps(registro, ensure_ascii=False).encode("utf-8")),
                       overwrite=False)
        print(f"controle: {nome} registrado")
    except Exception as e:  # noqa: BLE001 - registro não pode derrubar a ingestão
        print(f"::warning::controle: falha ao registrar {nome}: {e}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("evento", choices=["inicio", "fim"])
    p.add_argument("--catalogo", required=True)
    p.add_argument("--ambiente")
    p.add_argument("--modo")
    p.add_argument("--ufs")
    p.add_argument("--competencias")
    p.add_argument("--status", help="no fim: job.status do GitHub (success, failure, cancelled)")
    a = p.parse_args()

    if a.evento == "inicio":
        dados = {"ambiente": a.ambiente, "parametro_modo": a.modo,
                 "parametro_ufs": a.ufs, "parametro_competencias": a.competencias}
    else:
        dados = {"status": a.status}
    registrar(WorkspaceClient(), a.catalogo, a.evento, dados)


if __name__ == "__main__":
    main()
