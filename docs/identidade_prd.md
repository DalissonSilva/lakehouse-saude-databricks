# Identidade de prd: service principal e grupos

O pipeline de prd roda como o service principal `sp-lakehouse-prd`, e não como uma pessoa. As
metric views pertencem a um grupo, e pessoas recebem acesso por grupo, nunca individualmente.

O SP não tem segredo nem token. Ele não autentica: é só identidade de execução. O CD continua
implantando com a credencial que já tem no environment `prd`, e quem implanta recebe o papel
"Service principal: User" para poder rodar o pipeline como o SP.

| Identidade | Tipo | Para quê |
|---|---|---|
| `sp-lakehouse-prd` | service principal | `run_as` do pipeline de prd |
| `grp_lakehouse_sp_prd` | grupo (só o SP) | privilégios do pipeline em `saude_prd` e leitura da pasta do bundle de prd (CAN_VIEW no target prd), onde está o código que o pipeline executa. Trocar de SP é trocar o membro, sem refazer GRANT |
| `grp_lakehouse_engenharia` | grupo | leitura de todo `saude_prd`; owner das metric views de prd; CAN_MANAGE no pipeline, nos dashboards e na pasta do bundle de prd; papel "Service principal: User" no SP |
| `grp_consumo_carteira_leitores` | grupo | lê o painel da carteira e as metric views de prd |

## Por que nem tudo é do SP

Testado em `saude_dev` em 17/12/2026, sem token novo e sem ser admin do metastore:

- **Metric views:** `ALTER VIEW ... OWNER TO <SP>` falha com *"Non-admin user can only transfer
  ownerships for views to groups the owner is a member of"*. Por isso o owner é o
  `grp_lakehouse_engenharia`, um grupo do qual quem aplica faz parte. Assim qualquer membro recria
  e certifica a view, e a regra pertence a um grupo e não a uma pessoa. É o desenho corporativo
  (owner = grupo da área), com a engenharia no papel da área.
- **Owner do pipeline:** passar o pipeline para o SP (`IS_OWNER`) exige admin do workspace **e** do
  metastore. O owner continua sendo quem implanta; o `run_as` faz o pipeline rodar como o SP.
- **Tabelas do pipeline:** rodando como o SP, as tabelas que ele publica (incluindo o event log em
  `stage`) passam a ser do SP, e quem implanta perde a leitura que tinha como dono. A leitura volta
  por grupo: `grp_lakehouse_engenharia` tem SELECT no catálogo de prd.
- **Dashboards:** o dono de um dashboard AI/BI é quem publica, ou seja, a credencial do CD. A
  gestão e a leitura já são por grupo.
- **Catálogos, esquemas e volumes:** continuam com o admin que rodou o `bootstrap.sql`. São
  infraestrutura de plataforma.

> **No ambiente corporativo:** o próprio CD autenticaria como o service principal, por OAuth
> máquina a máquina ou federação OIDC do GitHub, sem token pessoal. Com um admin de metastore, o
> SP seria owner do pipeline e dos dashboards, e as metric views seriam do grupo da área de negócio.
> SP e grupos viriam do console de conta ou do Entra ID por SCIM.

## O que fica onde

- **Repositório:** nomes do SP e dos grupos, `run_as` do pipeline, permissões do bundle, GRANTs
  (`infra/grupos_e_permissoes.sql`) e a transferência de owner das views para o grupo
  (`consumo/aplicar_metric_views.py`). Nenhum id.
- **GitHub, variável de repositório** `SP_PRD_APPLICATION_ID`: o application id do SP. Não é
  segredo, por isso é *variable* e não *secret*. Alimenta `var.sp_prd` do bundle no CI e no CD
  (`BUNDLE_VAR_sp_prd`). Fica no nível do repositório porque o CI valida prd usando o
  environment `dev`. Não é buscado por lookup: o lookup usa a API SCIM, fora do escopo do token.
- **Databricks, pela UI:** o SP, os grupos e seus membros, o papel no SP e a permissão no warehouse.

## 1. Criar o service principal

Configurações → Identidade e acesso → Service principals → Gerenciar → **Adicionar service
principal** → Adicionar novo.

- Nome: `sp-lakehouse-prd`
- Direitos: **Acesso ao workspace** e **Acesso ao Databricks SQL**. Sem admin.
- Não gere segredo.
- Copie o **application id** (UUID) da página do SP e cadastre no GitHub: Settings → Secrets and
  variables → Actions → aba **Variables** → New repository variable → nome
  `SP_PRD_APPLICATION_ID`. Sem ela, CI e CD falham no passo "SP de prd configurado".
- Na página do SP → **Permissões** → `grp_lakehouse_engenharia` com **Service principal: User**
  (crie o grupo antes, no passo 2). Sem isso, o deploy com `run_as` falha.

## 2. Criar os grupos

Configurações → Identidade e acesso → Grupos → Gerenciar → **Adicionar grupo**.

| Grupo | Membros |
|---|---|
| `grp_lakehouse_sp_prd` | `sp-lakehouse-prd` |
| `grp_lakehouse_engenharia` | você (o usuário do CD) |
| `grp_consumo_carteira_leitores` | você, por enquanto, para conferir a leitura |

Confira a coluna **Origem**: precisa ser de conta (*Account*). Grupo local do workspace
(*Workspace*) não recebe GRANT no Unity Catalog.

**SQL warehouse** "Serverless Starter Warehouse" → Permissões: `grp_consumo_carteira_leitores`
com **Pode usar**, para quem abre o painel consultar com a própria permissão
(`embed_credentials: false`).

## 3. Validar em dev

Dá o mesmo desenho, temporariamente, em `saude_dev`. Como admin:

```sql
GRANT USE CATALOG, USE SCHEMA, SELECT, MODIFY, CREATE TABLE, CREATE MATERIALIZED VIEW, READ VOLUME
  ON CATALOG saude_dev TO `grp_lakehouse_sp_prd`;
GRANT USE CATALOG, USE SCHEMA, SELECT ON CATALOG saude_dev TO `grp_lakehouse_engenharia`;
```

| Comando | Prova | Esperado |
|---|---|---|
| `databricks bundle validate -t prd -p <seu perfil> --var="sp_prd=<application_id>"` | run_as do pipeline aceito | `Validation OK` |
| `python consumo/aplicar_metric_views.py --catalogo saude_dev --perfil <seu perfil> --transferir-owner --certificar` | transferência para o grupo | as duas views "aplicada, owner grp_lakehouse_engenharia, certificada", 0 divergências |
| o mesmo comando, de novo | você recria e certifica uma view que é do grupo | igual, sem erro de permissão |

```sql
SELECT table_name, table_owner FROM saude_dev.information_schema.tables
WHERE table_schema = 'consumo_carteira';   -- grp_lakehouse_engenharia
```

**Pipeline como o SP:** o pipeline lê o código na pasta do bundle, dentro da sua home. Em prd o
bundle dá leitura ao `grp_lakehouse_sp_prd` (CAN_VIEW no target prd); em dev, para o teste, dê à
mão: Workspace → `Users/<você>/.bundle/lakehouse_saude/dev` → Compartilhar →
`grp_lakehouse_sp_prd` com **Pode ler**. Sem isso o update falha com `LIBRARY_FILE_NOT_FOUND`.
Depois: Pipelines → `[dev ...] lakehouse_saude` → Configurações → *Run as* =
`sp-lakehouse-prd` → **Iniciar** (atualização normal, nunca *full refresh*). Esperado: atualização
concluída sem recomputar do zero, e o event log com o SP. Se a tela recusar a troca, o deploy de
prd também recusaria: pare e me avise. Depois volte o *Run as* para você.

Limpeza: `REVOKE ALL PRIVILEGES ON CATALOG saude_dev FROM grp_lakehouse_sp_prd` e tirar o
compartilhamento da pasta de dev. As views de dev
podem ficar com o grupo.

## 4. Migrar prd

Não há passo manual nos objetos de prd. O estado do bundle não muda de lugar: o CD continua
implantando com a mesma credencial, sem duplicação nem *bind*.

1. Rode `infra/grupos_e_permissoes.sql`.
2. Merge do PR. O CD implanta o `run_as` do pipeline e as permissões por grupo. O dashboard da
   carteira troca a leitura de `users` para `grp_consumo_carteira_leitores`.
3. Actions → cd → Run workflow na `main`: o job `metric_views` recria as views, passa o owner para
   `grp_lakehouse_engenharia`, recertifica e confere com a silver.

## 5. Conferir em prd

- Pasta `.bundle/lakehouse_saude/prd` → Compartilhar: `grp_lakehouse_sp_prd` com leitura.
- Pipeline de prd → Configurações: *Run as* = `sp-lakehouse-prd`. Na próxima atualização (normal,
  sem *full refresh*), o event log mostra o SP.
- Resumo do CD: as duas views "aplicada, owner grp_lakehouse_engenharia, certificada" e 0
  divergências.
- Consultas de conferência no fim de `infra/grupos_e_permissoes.sql`.
- Painel de prd aberto por você: carrega pelos grupos.
- O painel continua no domínio **Saúde suplementar** do Descobrir.

## Voltar atrás

Reverter o PR e rodar o CD: o pipeline volta a rodar como quem implanta. As views podem continuar
com o grupo, ou voltar para você com `ALTER VIEW ... OWNER TO <seu e-mail>`.
