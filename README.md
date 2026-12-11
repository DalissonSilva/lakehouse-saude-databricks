# Lakehouse de saúde suplementar · dados abertos da ANS no Databricks

Lakehouse de ponta a ponta sobre o **consolidado de beneficiários da ANS**: todas as operadoras de planos de saúde do país, 27 UFs mais a UF não identificada (XX), mensal desde 05/2021. Foi construído no **Databricks Free Edition** com Unity Catalog, Spark Declarative Pipelines, metric views, dashboard AI/BI e Asset Bundles, e é entregue por **PR → CI → CD** no GitHub Actions.

O objetivo é mostrar, num projeto público e reproduzível, as mesmas práticas de uma plataforma corporativa: landing imutável, camadas com responsabilidade clara, chave natural validada, reconciliação entre camadas, ambientes separados, deploy de produção só pelo CD e uma camada semântica única para o consumo.

![Fluxo completo](docs/img/fluxo_completo.png)

## Sumário

- [Perguntas de negócio](#perguntas-de-negócio)
- [Arquitetura](#arquitetura)
- [Camadas e objetos](#camadas-e-objetos)
- [Qualidade e reconciliação](#qualidade-e-reconciliação)
- [Ambientes e entrega (CI/CD)](#ambientes-e-entrega-cicd)
- [Consumo](#consumo)
- [Como rodar](#como-rodar)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Decisões de arquitetura](#decisões-de-arquitetura)
- [Números](#números)

## Perguntas de negócio

O dashboard responde a quatro perguntas sobre o mercado de planos de saúde:

1. **Tamanho e tendência:** quantos beneficiários ativos existem e como evoluem no mês e em 12 meses?
2. **Mercado:** quais operadoras lideram, quais ganham e perdem beneficiários, e qual a participação de cada uma no recorte?
3. **Concentração:** o mercado de cada UF está concentrado em poucas operadoras (HHI, fatia das 10 maiores)?
4. **Perfil:** qual a composição por faixa etária, sexo, tipo de contratação, segmentação e vínculo?

## Arquitetura

| Etapa | Onde roda | O que faz |
|---|---|---|
| Ingestão | GitHub Actions (`ingestao-ans.yml`) | baixa os ZIPs da ANS por competência e UF e grava na landing com manifesto (data de modificação e tamanho na origem) |
| Landing | Volume `landing.ans` | arquivos imutáveis em `competencia=AAAAMM/uf=XX/versao=N/`. Republicação da ANS vira nova versão, nunca sobrescreve |
| Controle | Volume `landing.controle` + pipeline | cada execução da ingestão grava um evento. O pipeline consolida em `stage.execucoes` |
| Bronze | Pipeline (Auto Loader, append) | todas as versões de todos os arquivos, como vieram, com colunas de linhagem `dl_*` |
| Silver | Pipeline (materialized view) | versão vigente por competência/UF, tipagem, limpeza, expectations, chave natural de 12 colunas |
| Gold | Pipeline (materialized views) | dimensões, fato no grão da ANS e fatos agregados para consumo |
| Consumo | Metric views + dashboard AI/BI | `mercado` e `perfil` definem medidas e dimensões uma vez só. O dashboard de 4 páginas lê delas |

Fluxo mensal: a ANS publica entre os dias 3 e 12. A ingestão agendada roda nesses dias às 9h (Brasília), carrega o que é novo e verifica republicações por HEAD request contra o manifesto. Depois o pipeline é disparado, e só o que mudou é reprocessado.

## Camadas e objetos

Um catálogo por ambiente (`saude_dev`, `saude_prd`), criado pelo `infra/bootstrap.sql`.

| Esquema | Objetos | Grão / chave |
|---|---|---|
| `landing` | volumes `ans` e `controle` | arquivo por competência, UF e versão |
| `bronze_ans` | `icb_beneficiarios` | linha do arquivo, todas as versões |
| `silver_ans` | `icb_beneficiarios` | competência + 11 colunas de atributo do vínculo (chave natural de 12 colunas) |
| `gold_carteira` | `d_operadora`, `d_municipio`, `d_plano` | registro ANS · código IBGE · operadora + plano + vigência |
| `gold_carteira` | `f_beneficiarios_competencia` | grão da ANS (igual à silver) |
| `gold_carteira` | `f_mercado_operadora_uf` | competência × operadora × UF × contratação × cobertura |
| `gold_carteira` | `f_perfil_uf` | competência × UF × sexo × faixa etária × contratação × segmentação × vínculo × cobertura |
| `gold_carteira` | `f_carteira_operadora_uf` | competência × operadora × UF |
| `consumo_carteira` | metric views `mercado` e `perfil` | camada semântica sobre os fatos agregados |
| `stage` | `execucoes_eventos`, `execucoes`, event log do pipeline | operação |

A chave natural da silver tem 12 colunas: `competencia`, `cd_operadora`, `cd_municipio`, `tp_sexo`, `de_faixa_etaria`, `de_faixa_etaria_reaj`, `cd_plano`, `tp_vigencia_plano`, `tipo_vinculo`, `de_contratacao_plano`, `de_abrg_geografica_plano` e `de_segmentacao_plano`. Ela foi validada no histórico completo (66 competências, 28 UFs, zero duplicatas). Retirar qualquer coluna gera duplicata. O motivo de cada uma está documentado no próprio SQL.

## Qualidade e reconciliação

**Expectations na silver:**
- competência obrigatória: interrompe a atualização se faltar;
- competência do conteúdo igual à do caminho do arquivo;
- operadora informada;
- domínios de sexo e de vigência do plano;
- plano pós-lei numérico;
- CNPJ com 14 dígitos;
- quantidades não negativas;
- detector de texto com encoding errado.

**Regra de versão vigente:** a silver usa só a maior `dl_versao` de cada competência/UF. Uma republicação da ANS entra como nova versão na landing e na bronze, e a silver passa a refletir a versão nova sem full refresh. As versões antigas ficam na bronze para auditoria.

**Reconciliação** (`verificacao_competencias.sql`, com o catálogo como variável): por competência, compara as linhas do manifesto, da bronze (versão vigente), da silver e da gold detalhada com as linhas de origem somadas nos fatos agregados. Tudo precisa bater (`confere = true`). Também verifica a unicidade da chave de 12 colunas. A regra é não ajustar nenhuma regra para fazer número bater: diferença se investiga.

**Metric views:** o script de criação termina com uma conferência das medidas contra a silver, que precisa retornar zero linhas.

## Ambientes e entrega (CI/CD)

| | dev | prd |
|---|---|---|
| Catálogo | `saude_dev` | `saude_prd` |
| Competências | a partir de 202601 (recorte) | a partir de 202105 (histórico completo) |
| Deploy do bundle | local, pela CLI | só pelo CD, a partir da `main` |
| Ingestão | manual (`workflow_dispatch`) | agendada, 28 UFs |

Um target `hml` está declarado no bundle e não é implantado. No Free, ele duplicaria cota e pipeline. Num workspace pago, apontaria para o workspace de homologação.

**Fluxo de mudança:**
1. Branch e diff aplicados localmente.
2. Teste em dev: `bundle deploy -t dev`, `bundle run -t dev` e verificação com `saude_dev`.
3. PR com descrição padronizada: o que muda, o que não muda, como testar.
4. CI verde e revisão registrando o teste.
5. Squash merge.
6. CD implanta em prd. O pipeline de prd é disparado e a verificação roda com `saude_prd`.

**Workflows:**
- `ci.yml`: em todo PR, compila o Python e valida o bundle em dev e prd.
- `cd.yml`: em push na `main` que altere `databricks.yml`, `resources/**` ou `src/**`, valida e implanta em prd, com concorrência serializada.
- `ingestao-ans.yml`: agendada nos dias 3 a 12. Ambiente e UFs vêm de variáveis do repositório, e só a `main` grava em prd.

**Segredos:** host e token ficam nos *environments* `dev` e `prd` do GitHub. O repositório não guarda id de workspace, de warehouse nem e-mail. O caminho de prd usa interpolação do usuário, e o warehouse do dashboard é resolvido por `lookup` do nome.

## Consumo

**Metric views** (`consumo/metric_views_carteira.sql`, esquema `consumo_carteira`). Definem uma vez as medidas e dimensões usadas pelo dashboard, e pelo SQL ad hoc.

| Metric view | Fonte | Dimensões | Medidas |
|---|---|---|---|
| `mercado` | `f_mercado_operadora_uf` + `d_operadora` | competência, ano, UF, região, operadora, modalidade, contratação, grupo de contratação, cobertura | ativos, aderidos, cancelados, saldo, operadoras com beneficiário |
| `perfil` | `f_perfil_uf` | competência, ano, UF, região, sexo, faixa etária (com ordem numérica e indicador 60+), contratação, grupo de contratação, segmentação, vínculo, cobertura | ativos, aderidos, cancelados, saldo |

Regras de uso:
- `beneficiarios_ativos` é **estoque**: soma entre UFs e operadoras, nunca entre competências.
- **Cobertura sempre filtrada:** o arquivo da ANS mistura planos médico-hospitalares e odontológicos, e somar os dois conta duas vezes quem tem os dois planos.
- Razões como participação, HHI e percentuais são calculadas sobre o recorte, nunca somadas.
- Concentração é por registro na ANS: operadoras do mesmo grupo econômico aparecem separadas.

```sql
SELECT competencia, regiao, MEASURE(beneficiarios_ativos) AS ativos
FROM saude_prd.consumo_carteira.mercado
WHERE cobertura = 'Médico-hospitalar'
GROUP BY ALL
ORDER BY ALL;
```

**Dashboard AI/BI** "Carteira de beneficiários (ANS)" (`src/dashboards/`), versionado no bundle e publicado em prd pelo CD. Tem 4 páginas: Visão geral, Mercado e operadoras, Concentração e Perfil. Os filtros globais são competência, cobertura, região e UF, implementados como parâmetros para que participação e concentração sejam recalculadas no recorte.

Os datasets não têm catálogo no nome. `dataset_catalog: ${var.catalogo}` faz o mesmo arquivo ler dev ou prd. O layout é editado no UI, na cópia de dev, e trazido para o repositório com `bundle generate dashboard --resource`.

## Como rodar

Pré-requisitos:
- workspace Databricks (o Free Edition basta);
- Databricks CLI com perfil configurado;
- repositório no GitHub com Actions.

1. **Unity Catalog:** rode `infra/bootstrap.sql` para criar os catálogos, esquemas e volumes dos dois ambientes. É idempotente.
2. **Segredos:** crie os environments `dev` e `prd` no GitHub, cada um com `DATABRICKS_HOST` e `DATABRICKS_TOKEN`.
3. **Primeira carga em dev:** em Actions → ingestao-ans → Run workflow, escolha o ambiente `dev`, as UFs e as competências.
4. **Pipeline em dev:** `databricks bundle deploy -t dev` e `databricks bundle run -t dev lakehouse_saude`.
5. **Conferência:** rode `verificacao_competencias.sql` com `saude_dev`. Todas as linhas devem dar `confere = true`.
6. **Metric views:** rode a seção dev de `consumo/metric_views_carteira.sql` e a conferência do fim do arquivo.
7. **Produção:** faça o merge na `main`. O CD implanta o bundle em prd. Para a ingestão agendada em prd, crie as variáveis `AMBIENTE_AGENDADO=prd` e `UFS_AGENDADAS`.

## Estrutura do repositório

```
.github/workflows/   ci.yml · cd.yml · ingestao-ans.yml
consumo/             metric views (aplicadas fora do bundle)
docs/img/            diagramas
extracao/            extrator da ANS e controle de execuções
infra/               bootstrap do Unity Catalog
resources/           pipeline e dashboard (bundle)
src/pipeline/        bronze · silver · gold · controle
src/dashboards/      dashboard AI/BI (.lvdash.json)
databricks.yml       bundle, variáveis e targets dev, hml, prd
verificacao_competencias.sql   reconciliação entre camadas
```

## Decisões de arquitetura

- **Ingestão fora do Databricks.** O download da ANS roda no GitHub Actions e grava no volume. O Databricks só lê o que já está na landing, o que separa a responsabilidade de extração da de processamento.
- **Landing imutável e versionada.** Uma republicação da ANS vira `versao=N+1` e nunca sobrescreve. Isso dá auditoria completa e reprocessamento sem perda.
- **Bronze em append, silver com versão vigente.** A troca de versão acontece na silver, por regra, sem full refresh e sem apagar histórico.
- **Silver sem regra de negócio.** É o espelho tratado da origem, no mesmo grão. Regras e agregações ficam na gold.
- **Chave natural validada no histórico completo, não numa amostra.** A 12ª coluna (`de_segmentacao_plano`) só apareceu como necessária ao testar todas as competências.
- **Fatos agregados para consumo.** O fato no grão da ANS tem cerca de 16 milhões de linhas por mês e fica para análise ad hoc. O dashboard lê fatos agregados de dezenas de milhares de linhas por mês.
- **Cobertura no grão dos fatos agregados.** Médico-hospitalar e odontológico são mercados diferentes e não se somam.
- **Metric views como camada semântica.** Medidas definidas uma vez. Variações, participação e HHI ficam no dashboard, porque dependem do recorte.
- **Um único pipeline.** Restrição do Free, um pipeline ativo por tipo. Bronze, silver, gold e controle ficam no mesmo DAG.
- **Prd só pelo CD.** A máquina local nunca implanta em prd. O que é aplicado à mão (bootstrap e metric views) segue a mesma regra: dev antes do merge como teste, prd depois do merge a partir da `main`.
- **Nenhum identificador de ambiente no repositório.** Host e token ficam em environments, o caminho de prd vem por interpolação, o warehouse por lookup e o catálogo por variável.

## Números

Medidos em prd em dezembro de 2026, competência 202610.

| Métrica | Valor |
|---|---|
| Competências carregadas | 66 (202105 a 202610) |
| UFs | 27 + XX |
| Arquivos na landing | 1.848 combinações de competência × UF (66 × 28), mais 243 versões republicadas detectadas em 10/12/2026 |
| Linhas no fato do grão da ANS em 202610 | 15.832.329 |
| Beneficiários médico-hospitalares em 202610 | 53,2 milhões (+1,16% em 12 meses) |
| Beneficiários odontológicos em 202610 | 37,6 milhões (+7,2% em 12 meses) |
| Operadoras com beneficiário (médico-hospitalar) | 665 |
| Ingestão mensal sem novidades | cerca de 13 min de carga e 51 min de verificação de republicações |
| Pipeline sem mudança na origem | atualização incremental, sem reprocessar as camadas |
