"""Grava no Unity Catalog as tags de tags.yml e publica o glossário de indicadores.

Ordem:
  1. valida tags.yml contra as metric views do repositório (o mesmo que o CI faz)
  2. confere se as chaves são tags controladas e aceitam os valores usados
  3. lê as tags do catálogo e aplica só a diferença, na view e em cada medida e dimensão
  4. lê de novo e confere: catálogo diferente do Git = falha (exit 1)
  5. recria consumo_carteira.glossario_indicadores

Não recria metric view. Por isso trocar owner, steward, SLA, status ou nível não passa por
CREATE OR REPLACE. Quando a metric view muda, o CD roda aplicar_metric_views.py antes e este
script depois: o replace remove o selo e as tags (visto em saude_dev em 26/12/2026), que voltam daqui.

Só mexe nas chaves de tags_controladas. Tag dessas chaves que está no catálogo e não está no
Git é removida; dominio, camada, sensibilidade e o selo de certificação não são tocados.

Onde roda:
  - prd: pelo CD (cd.yml). Nunca da máquina local.
  - dev: à mão, antes do squash:
      python governanca/aplicar_tags.py --catalogo saude_dev --simular
      python governanca/aplicar_tags.py --catalogo saude_dev

Exige, para quem aplica: ASSIGN nas tags controladas e APPLY TAG nas views (ou ser owner ou ter
MANAGE), e CREATE TABLE no esquema para a view do glossário.
"""
import argparse
import re
import sys

import glossario
import padrao
from padrao import mv


def controladas(w, warehouse_id: str) -> dict[str, set[str]] | None:
    """{chave: valores} das tags controladas da conta, ou None se não der para ler."""
    try:
        r = mv.executar(w, warehouse_id, "SHOW GOVERNED TAGS")
    except RuntimeError as e:
        print(f"AVISO: tags controladas não conferidas ({e})")
        return None
    # Colunas: Tag Key, Id, Description, Values, ... Values chega como lista ou como texto.
    linhas = (r.result.data_array if r.result else None) or []
    return {l[0]: set(re.findall(r"[a-z0-9_]+", str(l[3] or ""))) for l in linhas}


def conferir_controladas(tags: dict, alvo: dict, no_databricks: dict | None) -> None:
    """Chave solta viraria tag comum, sem lista de valores: para antes de gravar."""
    if no_databricks is None:
        return
    usados = {par for pares in alvo.values() for par in pares.items()}
    erros = [f"'{k}' não é tag controlada nesta conta" for k in tags["tags_controladas"] if k not in no_databricks]
    erros += [f"'{v}' não está na lista de {k}" for k, v in sorted(usados)
              if k in no_databricks and v not in no_databricks[k]]
    if erros:
        raise SystemExit("Tags controladas (ver governanca/tags_controladas.sql):\n- " + "\n- ".join(erros))


def ler_atuais(w, warehouse_id: str, catalogo: str, chaves, views) -> dict[tuple, dict[str, str]]:
    """{(view, coluna): tags} no catálogo, só das chaves e metric views governadas aqui."""
    em_chaves = ", ".join(f"'{c}'" for c in chaves)
    em_views = ", ".join(f"'{v}'" for v in views)
    filtro = f"WHERE schema_name = '{mv.ESQUEMA}' AND table_name IN ({em_views}) AND tag_name IN ({em_chaves})"
    info = f"{catalogo}.information_schema"
    r = mv.executar(w, warehouse_id,
                    f"SELECT table_name, CAST(NULL AS STRING) AS column_name, tag_name, tag_value "
                    f"FROM {info}.table_tags {filtro} UNION ALL "
                    f"SELECT table_name, column_name, tag_name, tag_value FROM {info}.column_tags {filtro}")
    atuais: dict[tuple, dict[str, str]] = {}
    for view, coluna, chave, valor in (r.result.data_array if r.result else None) or []:
        atuais.setdefault((view, coluna), {})[chave] = valor
    return atuais


def planejar(alvo: dict, atuais: dict, catalogo: str) -> list[str]:
    """Comandos que levam o catálogo ao que está no Git. Vazio = nada a fazer."""
    comandos = []
    for view, coluna in [*alvo, *(k for k in atuais if k not in alvo)]:
        quer, tem = alvo.get((view, coluna), {}), atuais.get((view, coluna), {})
        inicio = f"ALTER VIEW {catalogo}.{mv.ESQUEMA}.{view}" + (f" ALTER COLUMN `{coluna}`" if coluna else "")
        gravar = {k: v for k, v in quer.items() if tem.get(k) != v}
        sobrando = [k for k in tem if k not in quer]
        if gravar:
            comandos.append(f"{inicio} SET TAGS ({', '.join(f'{k!r} = {v!r}' for k, v in gravar.items())})")
        if sobrando:
            comandos.append(f"{inicio} UNSET TAGS ({', '.join(repr(k) for k in sobrando)})")
    return comandos


def aplicar(w, warehouse_id: str, catalogo: str, simular: bool = False, owner: str | None = None) -> list[str]:
    """Aplica as tags e publica o glossário. Devolve o relatório; divergência = SystemExit."""
    tags, definicoes = padrao.carregar()
    linhas = glossario.carregar()
    alvo = padrao.desejadas(tags, definicoes)
    conferir_controladas(tags, alvo, controladas(w, warehouse_id))

    def pendentes():
        atuais = ler_atuais(w, warehouse_id, catalogo, tags["tags_controladas"], definicoes)
        return planejar(alvo, atuais, catalogo)

    relatorio = [f"## governança · {catalogo}", ""]
    comandos = pendentes()
    if simular:
        return relatorio + [f"- {len(comandos)} comando(s), nada foi gravado"] + [f"    {c};" for c in comandos]

    for c in comandos:
        mv.executar(w, warehouse_id, c)
    relatorio.append(f"- tags: {len(comandos)} comando(s) aplicado(s), {len(alvo)} objetos conferidos")
    restam = pendentes() if comandos else []
    if restam:
        mv.resumo(relatorio + [f"- ❌ catálogo diferente do Git em {len(restam)} ponto(s)"]
                  + [f"    {c};" for c in restam[:20]])
        raise SystemExit(1)

    view = f"{catalogo}.{mv.ESQUEMA}.{glossario.VIEW}"
    mv.executar(w, warehouse_id, glossario.sql_da_view(linhas, catalogo))
    if owner:
        mv.executar(w, warehouse_id, mv.transferir(view, owner))
    relatorio.append(f"- `{view}` publicada, {len(linhas)} linhas" + (f", owner {owner}" if owner else ""))
    return relatorio


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--catalogo", required=True, help="ex.: saude_dev")
    p.add_argument("--simular", action="store_true", help="mostra os comandos e não grava nada")
    p.add_argument("--warehouse", default=mv.WAREHOUSE_PADRAO, help="nome do SQL warehouse")
    p.add_argument("--perfil", help="perfil do CLI (local). No GitHub, HOST e TOKEN vêm do ambiente")
    a = p.parse_args()
    if not mv.CATALOGO_VALIDO.fullmatch(a.catalogo):
        p.error(f"catálogo inválido: {a.catalogo!r} (esperado saude_<ambiente>)")

    from databricks.sdk import WorkspaceClient

    w = WorkspaceClient(profile=a.perfil) if a.perfil else WorkspaceClient()
    mv.resumo(aplicar(w, mv.resolver_warehouse(w, a.warehouse), a.catalogo, a.simular,
                      owner=mv.owner_das_views(a.catalogo)))


if __name__ == "__main__":
    sys.exit(main())
