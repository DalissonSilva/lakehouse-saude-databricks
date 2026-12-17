"""Aplica as metric views da carteira num catálogo e confere o resultado com a silver.

Definem UMA VEZ medidas e dimensões do domínio, para dashboard, Genie e SQL. Não guardam
dados: são computadas na consulta, sobre os fatos agregados da gold. Por isso ficam fora
do pipeline e não precisam de refresh.

  mercado  -> gold_carteira.f_mercado_operadora_uf + d_operadora
  perfil   -> gold_carteira.f_perfil_uf

Uma definição só para todos os ambientes: os arquivos de consumo/metric_views/ são
templates com {{catalogo}}, trocado aqui pelo catálogo do ambiente. O catálogo vai por
extenso no SQL de propósito: nome relativo dependeria do catálogo de quem consulta.

Ordem:
  1. CREATE OR REPLACE de cada metric view (rodar de novo só redefine as views)
  2. owner da view para o grupo dono da regra (ver Governança)
  3. certificação de cada view, logo depois do replace (ver abaixo)
  4. conferencia.sql: medidas x silver por competência. Qualquer linha = falha (exit 1)

Certificação: o CREATE OR REPLACE remove a tag de sistema system.certification_status
(validado em saude_dev em 17/12/2026: owner e tags herdadas do esquema ficam, o selo sai).
Por isso o script reaplica o selo em seguida, com ALTER VIEW ... SET TAGS, que sobrescreve
o valor se ele já existir (SET TAG ON levantaria erro). O estado certificado fica declarado
aqui, no código, e não depende de alguém lembrar de marcar no Catalog Explorer. Exige ASSIGN
na governed tag de certificação para quem aplica (no Free, o próprio usuário do PAT).
Regra de docs/governanca.md: só prd é oficial. Em saude_prd o selo é sempre reaplicado; nos
outros catálogos, só com --certificar (ex.: para conferir o fluxo em dev).

Onde roda:
  - prd: pelo CD (cd.yml), depois do bundle deploy, só quando consumo/ mudou ou no
    disparo manual. Nunca da máquina local.
  - dev: à mão, antes do squash:
      python consumo/aplicar_metric_views.py --catalogo saude_dev

Executa no SQL warehouse (Statement Execution API), o mesmo dos dashboards, resolvido
pelo nome. Nenhum id no repositório. Depende dos fatos da gold existirem: se o PR mudou a
gold e a metric view juntos, rode o pipeline em prd e depois reexecute o job do CD.

Documentação (YAML 1.1): cada dimensão e medida tem display_name, comment, synonyms e, nas
medidas, format. Na 1.1 os comentários com # dentro do YAML são descartados ao salvar: toda
regra que importa fica em comment. Requer Databricks Runtime 17.3 ou superior (SQL
warehouse serverless atende).

Governança: a regra de cada medida pertence ao owner da metric view no Unity Catalog. Só o
owner (ou quem tem MANAGE) recria a view. Mudança passa por PR com aprovação do owner
(CODEOWNERS). Em prd o owner é o grupo grp_lakehouse_engenharia, e não quem implanta: o
script transfere com ALTER VIEW ... OWNER TO logo depois do replace. O replace já mantém o
owner; a transferência deixa o estado declarado no código e cobre a primeira execução e uma
view recriada do zero. Grupo e não service principal: quem não é admin só transfere view
para um grupo do qual faz parte (PERMISSION_DENIED, visto em saude_dev em 17/12/2026), e
qualquer membro do grupo recria a view. O grupo, como owner, precisa de SELECT na gold.
Quem aplica (o PAT do CD) recria uma view que não é dele por ter MANAGE no esquema, pelo
grp_lakehouse_engenharia (infra/grupos_e_permissoes.sql). Fora de prd, só com
--transferir-owner. No corporativo, o owner seria o grupo da área.

Consulta: medidas sempre com MEASURE(), dimensões no GROUP BY.
  SELECT competencia, regiao, MEASURE(beneficiarios_ativos)
  FROM saude_prd.consumo_carteira.mercado
  GROUP BY ALL ORDER BY ALL;
"""
import argparse
import os
import re
import sys
import time
from pathlib import Path

PASTA = Path(__file__).resolve().parent / "metric_views"
METRIC_VIEWS = ["mercado", "perfil"]          # ordem de aplicação
CONFERENCIA = "conferencia"
ESQUEMA = "consumo_carteira"
CATALOGO_OFICIAL = "saude_prd"                    # único com selo por padrão
CERTIFICACAO = "ALTER VIEW {view} SET TAGS ('system.certification_status' = 'certified')"
TRANSFERENCIA = "ALTER VIEW {view} OWNER TO `{owner}`"
GRUPO_DONO = "grp_lakehouse_engenharia"            # owner das metric views (infra/grupos_e_permissoes.sql)
GRUPO_VALIDO = re.compile(r"grp_[a-z0-9_]+")       # entra no SQL por texto: só o formato esperado
MARCADOR = "{{catalogo}}"
WAREHOUSE_PADRAO = "Serverless Starter Warehouse"   # o mesmo do lookup no databricks.yml
CATALOGO_VALIDO = re.compile(r"saude_[a-z]+")       # entra no SQL por texto: só o formato esperado
FIM = {"SUCCEEDED", "FAILED", "CANCELED", "CLOSED"}


def renderizar(nome: str, catalogo: str, pasta: Path = PASTA) -> str:
    """SQL do template com o catálogo do ambiente, sem o ';' final (um comando por chamada)."""
    if not CATALOGO_VALIDO.fullmatch(catalogo):
        raise ValueError(f"catálogo inválido: {catalogo!r} (esperado saude_<ambiente>)")
    sql = (pasta / f"{nome}.sql").read_text(encoding="utf-8")
    if MARCADOR not in sql:
        raise ValueError(f"{nome}.sql sem {MARCADOR}: o catálogo estaria fixo no template")
    return sql.replace(MARCADOR, catalogo).strip().rstrip(";").rstrip()


def certificar(view: str) -> str:
    """Comando que devolve o selo de certificado à view recriada pelo CREATE OR REPLACE."""
    return CERTIFICACAO.format(view=view)


def transferir(view: str, owner: str) -> str:
    """Comando que passa a view para o grupo dono da regra."""
    if not GRUPO_VALIDO.fullmatch(owner):
        raise ValueError(f"grupo inválido: {owner!r} (esperado grp_<nome>)")
    return TRANSFERENCIA.format(view=view, owner=owner)


def owner_das_views(catalogo: str, grupo: str = GRUPO_DONO, transferir_fora_de_prd: bool = False) -> str | None:
    """Grupo que fica com as views, ou None. Em prd sempre; falha antes de tocar qualquer view."""
    if catalogo != CATALOGO_OFICIAL and not transferir_fora_de_prd:
        return None
    transferir("validacao", grupo)          # formato inválido levanta ValueError aqui
    return grupo


def executar(w, warehouse_id: str, sql: str, timeout_s: int = 900):
    """Executa um comando e espera o fim. Devolve a resposta; falha levanta RuntimeError."""
    from databricks.sdk.service.sql import ExecuteStatementRequestOnWaitTimeout

    r = w.statement_execution.execute_statement(
        statement=sql, warehouse_id=warehouse_id, wait_timeout="50s",
        on_wait_timeout=ExecuteStatementRequestOnWaitTimeout.CONTINUE)
    limite = time.monotonic() + timeout_s
    while r.status.state.value not in FIM:
        if time.monotonic() > limite:
            w.statement_execution.cancel_execution(r.statement_id)
            raise RuntimeError(f"tempo esgotado ({timeout_s}s), comando {r.statement_id} cancelado")
        time.sleep(5)
        r = w.statement_execution.get_statement(r.statement_id)
    if r.status.state.value != "SUCCEEDED":
        erro = r.status.error.message if r.status.error else r.status.state.value
        raise RuntimeError(erro)
    return r


def resolver_warehouse(w, nome: str) -> str:
    for wh in w.warehouses.list():
        if wh.name == nome:
            return wh.id
    raise SystemExit(f"SQL warehouse '{nome}' não encontrado")


def aplicar(w, warehouse_id: str, catalogo: str, conferir: bool = True,
            certificar_fora_de_prd: bool = False, owner: str | None = None) -> list[str]:
    """Aplica as metric views e roda a conferência. Devolve o relatório; divergência = SystemExit.

    owner: grupo que fica com as views (None = não transfere).
    """
    relatorio = [f"## metric views · {catalogo}", ""]
    com_selo = catalogo == CATALOGO_OFICIAL or certificar_fora_de_prd
    for nome in METRIC_VIEWS:
        inicio = time.monotonic()
        view = f"{catalogo}.{ESQUEMA}.{nome}"
        executar(w, warehouse_id, renderizar(nome, catalogo))
        if owner:
            executar(w, warehouse_id, transferir(view, owner))
        if com_selo:
            executar(w, warehouse_id, certificar(view))
        feito = ["aplicada"] + ([f"owner {owner}"] if owner else []) + (["certificada"] if com_selo else [])
        relatorio.append(f"- `{view}` {', '.join(feito)} ({time.monotonic() - inicio:.0f}s)")

    if not conferir:
        relatorio.append("- conferência com a silver: pulada (--sem-conferencia)")
        return relatorio

    r = executar(w, warehouse_id, renderizar(CONFERENCIA, catalogo))
    linhas = (r.result.data_array if r.result else None) or []
    if linhas:
        colunas = [c.name for c in r.manifest.schema.columns]
        relatorio += [f"- ❌ conferência com a silver: {len(linhas)} competência(s) divergente(s)",
                      "", "| " + " | ".join(colunas) + " |", "|" + "---|" * len(colunas)]
        relatorio += ["| " + " | ".join(str(v) for v in l) + " |" for l in linhas[:20]]
        resumo(relatorio)
        raise SystemExit(1)
    relatorio.append("- conferência com a silver: 0 divergências")
    return relatorio


def resumo(linhas: list[str]) -> None:
    """Imprime no log e, no GitHub Actions, também no resumo do run."""
    texto = "\n".join(linhas)
    print(texto)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(texto + "\n")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--catalogo", required=True, help="ex.: saude_dev")
    p.add_argument("--warehouse", default=WAREHOUSE_PADRAO, help="nome do SQL warehouse")
    p.add_argument("--perfil", help="perfil do CLI (local). No GitHub, HOST e TOKEN vêm do ambiente")
    p.add_argument("--certificar", action="store_true",
                   help=f"reaplica o selo de certificado também fora de {CATALOGO_OFICIAL}")
    p.add_argument("--owner-grupo", default=GRUPO_DONO, help="grupo dono das metric views")
    p.add_argument("--transferir-owner", action="store_true",
                   help=f"passa as views para o grupo dono também fora de {CATALOGO_OFICIAL}")
    p.add_argument("--sem-conferencia", action="store_true", help="só aplica, sem conferir com a silver")
    a = p.parse_args()

    from databricks.sdk import WorkspaceClient

    w = WorkspaceClient(profile=a.perfil) if a.perfil else WorkspaceClient()
    owner = owner_das_views(a.catalogo, a.owner_grupo, a.transferir_owner)
    relatorio = aplicar(w, resolver_warehouse(w, a.warehouse), a.catalogo, conferir=not a.sem_conferencia,
                       certificar_fora_de_prd=a.certificar, owner=owner)
    resumo(relatorio)


if __name__ == "__main__":
    sys.exit(main())
