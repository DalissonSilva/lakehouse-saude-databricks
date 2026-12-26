# Governança no Unity Catalog e no Descobrir

Quase tudo aqui é configuração do workspace, feita pela UI e por SQL, **fora do bundle**. A exceção são as
tags de responsabilidade das metric views (seção 6), aplicadas pelo CD. Este documento é o
registro do que existe e a receita para refazer. Nenhum dado é alterado por esses passos.

Estado em 14/12/2026: tags aplicadas em dev e prd, domínio **Saúde suplementar** publicado e
5 ativos certificados em prd.

## 1. Governed tags

Criadas em Catalog Explorer → ⚙ → **Governar** → **Tags controladas**. Exige admin do workspace.

| Chave | Valores permitidos | Uso |
|---|---|---|
| `dominio` | `saude_suplementar` | define o domínio no Descobrir |
| `camada` | `landing`, `bronze`, `silver`, `gold`, `consumo`, `controle` | posição na arquitetura |
| `sensibilidade` | `publico`, `interno`, `restrito` | classificação do dado |

Os dados da ANS são públicos e agregados, então tudo aqui é `publico`. A chave `sensibilidade`
existe para o desenho ficar pronto para dado pessoal ou assistencial (CPF, CID), que seria `restrito`.

## 2. Tags nos schemas

Tag no schema é herdada pelas tabelas dele. É assim que os ativos entram no domínio.

| Schema | `camada` | `sensibilidade` | `dominio` |
|---|---|---|---|
| `landing` | landing | publico | só prd |
| `bronze_ans` | bronze | publico | só prd |
| `silver_ans` | silver | publico | só prd |
| `gold_carteira` | gold | publico | só prd |
| `consumo_carteira` | consumo | publico | só prd |
| `stage` | controle | publico | **não** |

```sql
-- trocar saude_prd por saude_dev e omitir as linhas de dominio para aplicar em dev
SET TAG ON SCHEMA saude_prd.landing          camada = landing;
SET TAG ON SCHEMA saude_prd.landing          sensibilidade = publico;
SET TAG ON SCHEMA saude_prd.landing          dominio = saude_suplementar;

SET TAG ON SCHEMA saude_prd.bronze_ans       camada = bronze;
SET TAG ON SCHEMA saude_prd.bronze_ans       sensibilidade = publico;
SET TAG ON SCHEMA saude_prd.bronze_ans       dominio = saude_suplementar;

SET TAG ON SCHEMA saude_prd.silver_ans       camada = silver;
SET TAG ON SCHEMA saude_prd.silver_ans       sensibilidade = publico;
SET TAG ON SCHEMA saude_prd.silver_ans       dominio = saude_suplementar;

SET TAG ON SCHEMA saude_prd.gold_carteira    camada = gold;
SET TAG ON SCHEMA saude_prd.gold_carteira    sensibilidade = publico;
SET TAG ON SCHEMA saude_prd.gold_carteira    dominio = saude_suplementar;

SET TAG ON SCHEMA saude_prd.consumo_carteira camada = consumo;
SET TAG ON SCHEMA saude_prd.consumo_carteira sensibilidade = publico;
SET TAG ON SCHEMA saude_prd.consumo_carteira dominio = saude_suplementar;

SET TAG ON SCHEMA saude_prd.stage            camada = controle;
SET TAG ON SCHEMA saude_prd.stage            sensibilidade = publico;
```

Conferência: 17 linhas em prd e 12 em dev.

```sql
SELECT schema_name, tag_name, tag_value
FROM saude_prd.information_schema.schema_tags
ORDER BY schema_name, tag_name;
```

## 3. Tags complementares nas tabelas

São tags simples, não governadas. Nas materialized views e streaming tables do pipeline, são
aplicadas pela UI (página da tabela → Tags → Adicionar), em dev e em prd.

| Tabela | Tag | Motivo |
|---|---|---|
| `bronze_ans.icb_beneficiarios` | `fonte = ans_pda024` | origem: dados abertos da ANS, dicionário pda-024 |
| `silver_ans.icb_beneficiarios` | `fonte = ans_pda024` | idem |
| `gold_carteira.d_operadora` | `transitorio = sim` | será trocada pelo cadastro oficial de operadoras |
| `gold_carteira.d_plano` | `transitorio = sim` | será trocada pelo cadastro oficial de planos |
| `gold_carteira.f_carteira_operadora_uf` | `transitorio = sim` | legado, substituída por `f_mercado_operadora_uf` |

```sql
SELECT schema_name, table_name, tag_name, tag_value
FROM saude_prd.information_schema.table_tags
WHERE tag_name IN ('fonte', 'transitorio')
ORDER BY schema_name, table_name;   -- 5 linhas
```

## 4. Domínio no Descobrir

Descobrir → **Criar domínio** → origem **Tag existente** `dominio`.

- Nome de exibição: **Saúde suplementar**
- Subtítulo: "Dados abertos da ANS, beneficiários de planos de saúde"
- Descrição: "Mercado de planos de saúde a partir dos dados abertos da ANS: beneficiários por
  operadora, UF, competência, cobertura e perfil."
- Contato técnico e contato de negócio: o autor
- Painel "Carteira de beneficiários (ANS)" de prd adicionado manualmente em **+ Add → Add asset**,
  porque dashboard não herda tag de schema
- Publicado. O domínio nasce como rascunho, visível só para quem faz a curadoria.

O domínio fica ligado à **chave** da tag, não ao valor. A própria tela avisa que o valor
"não será usado pelo domínio". Por isso:

- **`dominio` só em prd.** Com a tag também em dev, cada ativo aparecia duas vezes no domínio.
  O domínio é a vitrine para o negócio e precisa mostrar só a fonte oficial.
- **`stage` fora do domínio.** Tabelas de controle da plataforma (event log, execuções da
  ingestão) não são consumo de negócio. A observabilidade tem lugar próprio.
- **Um segundo domínio** pediria uma governed tag própria, e não um novo valor de `dominio`.
  Subdomínio segue o padrão `pai/filho`, por exemplo `saude_suplementar/carteira`.

Referência: [Domains (Databricks)](https://docs.databricks.com/aws/en/uc-semantics/domains).

## 5. Certificação

Só em prd (tag de sistema `system.certification_status = certified`). Em dev nada é oficial.

- **Metric views:** pelo código. O `CREATE OR REPLACE` remove o selo, então
  `consumo/aplicar_metric_views.py` reaplica com `ALTER VIEW ... SET TAGS` logo depois de
  recriar cada view. Em prd isso roda no CD; em dev só com `--certificar`.
- **Fatos e dimensões da gold:** pelo Catalog Explorer, no ativo → **Certificado**.

| Certificado | Por quê |
|---|---|
| `consumo_carteira.mercado` e `consumo_carteira.perfil` | fonte oficial dos indicadores |
| `gold_carteira.f_mercado_operadora_uf`, `f_perfil_uf` e `d_municipio` | base das metric views |

Não certificadas: `d_operadora`, `d_plano` e `f_carteira_operadora_uf` (transitórias ou legado).

```sql
SELECT schema_name, table_name, tag_name, tag_value
FROM saude_prd.information_schema.table_tags
WHERE tag_name LIKE 'system.certification%'
ORDER BY schema_name, table_name;   -- 5 linhas
```

## 6. Tags de responsabilidade nas metric views

`data_owner`, `data_steward`, `sla`, `status` e `nivel_indicador`, na view e em cada medida e dimensão.
Fonte: `governanca/tags.yml`. Em prd quem aplica é o CD, com `governanca/aplicar_tags.py`; nunca pela tela.
Processo completo em [processo_indicadores_governanca.md](processo_indicadores_governanca.md).

```sql
SELECT table_name, tag_name, tag_value, count(*) AS colunas
FROM saude_prd.information_schema.column_tags
WHERE schema_name = 'consumo_carteira'
GROUP BY ALL ORDER BY ALL;
```

## Dono da regra

Toda mudança em indicador, regra da gold ou painel passa pelo owner. Isso é garantido por:

- **CODEOWNERS** em `/consumo/`, `/src/pipeline/gold/`, `/src/dashboards/` e no recurso do dashboard;
- **contatos técnico e de negócio** do domínio no Descobrir;
- **descrição, comentários e formatos** nas metric views (YAML 1.1) e nas colunas da silver e da gold.

## Identidade e permissões

O pipeline de prd roda como o service principal `sp-lakehouse-prd` e as metric views pertencem ao
grupo `grp_lakehouse_engenharia`. O acesso de pessoas é por grupo: `grp_lakehouse_engenharia`
gerencia, `grp_consumo_carteira_leitores` lê o painel e as metric views, e `grp_lakehouse_sp_prd`
concentra os privilégios do SP. GRANTs em `infra/grupos_e_permissoes.sql`; passos da UI e os
limites do Free em `docs/identidade_prd.md`.

## Pontos de atenção

- As seções 1 a 5 não são implantadas pelo CD, exceto o selo das metric views. Ao recriar um catálogo, refazer a partir deste documento.
- O painel entrou no domínio por uma tag aplicada pela UI. Depois de um CD que altere o dashboard,
  conferir se ele continua no domínio.

## No ambiente corporativo

- Governed tags e domínios criados pelo time de governança como código (Terraform, `databricks_domain`),
  e não pela UI.
- `sensibilidade = restrito` dispara política: row filter, column mask e acesso por grupo do AD.
- Contatos do domínio e certificação ficam com o owner de negócio, por grupo do AD, e não com quem desenvolve.
- Grupos e service principals vêm do console de conta ou do Entra ID por SCIM, e não da UI do workspace.
- Workspaces separados por ambiente: o domínio fica só no workspace de prd e a duplicidade com dev
  não existe.
