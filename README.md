# Lakehouse de saúde suplementar · dados abertos da ANS no Databricks

> **Status:** em construção. Esta é a base do README; seções marcadas com _[a completar]_ serão preenchidas ao fim do projeto.

Lakehouse de ponta a ponta sobre o **consolidado de beneficiários da ANS** (todas as operadoras, 28 UFs, mensal desde 05/2021), construído no **Databricks Free Edition** com Unity Catalog, Spark Declarative Pipelines e Asset Bundles, e entregue por **PR → CI → CD** no GitHub Actions.

![Fluxo completo](docs/img/fluxo_completo.png)

## Sumário

- [O que o projeto mostra](#o-que-o-projeto-mostra)
- [Arquitetura](#arquitetura)
- [Camadas e objetos](#camadas-e-objetos)
- [Qualidade e reconciliação](#qualidade-e-reconciliação)
- [Ambientes e entrega (CI/CD)](#ambientes-e-entrega-cicd)
- [Consumo](#consumo)
- [Como rodar](#como-rodar)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Decisões de arquitetura](#decisões-de-arquitetura)
- [Números](#números)
- [Próximos passos](#próximos-passos)

## O que o projeto mostra

- Ingestão de fonte pública fora do Databricks (GitHub Actions) com landing **imutável e versionada**, que detecta republicações da ANS.
- Pipeline declarativo bronze → silver → gold, com expectations e refresh incremental.
- Chave natural validada no histórico completo e reconciliação origem = bronze = silver = gold por competência.
- Controle de execuções da ingestão dentro do Databricks.
- Dois ambientes (dev e prd) a partir do mesmo bundle, com deploy de prd só pelo CD.
- Camada de consumo com metric view.

## Arquitetura

_[a completar: descrição do fluxo do diagrama acima, etapa por etapa]_

| Etapa | Onde roda | O que faz |
|---|---|---|
| Ingestão | GitHub Actions (`ingestao-ans.yml`) | baixa os ZIPs da ANS por competência e UF, grava na landing com manifesto |
| Landing | Volume `landing.ans` | arquivos imutáveis: `competencia=AAAAMM/uf=XX/versao=N/` |
| Bronze | Pipeline (Auto Loader) | append de todas as versões, com colunas de linhagem `dl_*` |
| Silver | Pipeline (materialized view) | versão vigente, tipagem, expectations, chave de 12 colunas |
| Gold | Pipeline (materialized views) | dimensões e fatos do domínio de carteira |
| Consumo | Metric views | `mercado` e `perfil`: medidas e dimensões únicas para dashboard e SQL |

## Camadas e objetos

_[a completar: tabela por esquema com objetos, grão e chave]_

- `landing`: volumes `ans` e `controle`
- `bronze_ans.icb_beneficiarios`
- `silver_ans.icb_beneficiarios`
- `gold_carteira`: `d_operadora`, `d_municipio`, `d_plano`, `f_beneficiarios_competencia`, `f_mercado_operadora_uf`, `f_perfil_uf`
- `consumo_carteira`: metric views `mercado` e `perfil`
- `stage`: `execucoes_eventos`, `execucoes`, event log do pipeline

## Qualidade e reconciliação

_[a completar: expectations, regra de versão vigente, chave natural e evidência]_

- `verificacao_competencias.sql`: contagem por competência em cada camada e unicidade da chave. Catálogo como variável.

## Ambientes e entrega (CI/CD)

| | dev | prd |
|---|---|---|
| Catálogo | `saude_dev` | `saude_prd` |
| Competências | a partir de 202601 | a partir de 202105 (histórico completo) |
| Deploy | local, pela CLI | só pelo CD, a partir da `main` |

- **CI** (`ci.yml`): em todo PR, compila o Python e valida o bundle em dev e prd.
- **CD** (`cd.yml`): no merge da `main` que altere o bundle, valida e implanta em prd.
- **Ingestão** (`ingestao-ans.yml`): agendada nos dias 3 a 12, às 9h (Brasília); ambiente e UFs por variáveis do repositório.

_[a completar: fluxo de PR, proteção da main, environments e secrets]_

## Consumo

_[a completar: metric view, dashboard e exemplos de consulta]_

```sql
SELECT competencia, uf, MEASURE(beneficiarios_ativos) AS ativos
FROM saude_prd.consumo_carteira.mercado
GROUP BY ALL
ORDER BY ALL;
```

## Como rodar

_[a completar: pré-requisitos, bootstrap, secrets, deploy em dev, primeira carga]_

1. Rodar `infra/bootstrap.sql` (catálogos, esquemas e volumes).
2. Configurar os environments `dev` e `prd` no GitHub com `DATABRICKS_HOST` e `DATABRICKS_TOKEN`.
3. `databricks bundle deploy -t dev` e `databricks bundle run -t dev`.
4. Disparar a ingestão manualmente (Actions → ingestao-ans → Run workflow).

## Estrutura do repositório

```
.github/workflows/   ci.yml · cd.yml · ingestao-ans.yml
consumo/             metric views (aplicadas fora do bundle)
docs/img/            diagramas
extracao/            extrator da ANS e controle de execuções
infra/               bootstrap do Unity Catalog
resources/           definição do pipeline (bundle)
src/pipeline/        bronze · silver · gold · controle
databricks.yml       bundle e targets dev, hml, prd
```

## Decisões de arquitetura

_[a completar: uma linha por decisão, com o porquê]_

## Números

_[a completar: competências, UFs, linhas por camada, tempos de execução]_

## Próximos passos

- Dashboard de negócio e de operação
- Disparo automático do pipeline após a ingestão
- IDSS da ANS como segunda fonte
