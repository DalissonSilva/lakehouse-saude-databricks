# Custo da plataforma

Este documento registra quanto o projeto custa, de onde vem cada parcela e quanto custaria numa conta AWS com cluster clássico e S3 próprio. Todos os valores são a **preço de lista, em USD**. No Free Edition nada é cobrado, e o número responde "quanto custaria", sem desconto negociado.

Os números vêm das tabelas de sistema (`system.billing.usage` e `system.billing.list_prices`), consultadas pelas views do schema `custo_plataforma` ([custo/custo_plataforma.sql](../custo/custo_plataforma.sql)). O dashboard **Custo da plataforma** mostra as mesmas views.

Situação em 15/12/2026: entre 20/11 e 14/12, o workspace consumiu **US$ 62,50** em computação e cerca de **US$ 3** em armazenamento.

## 1. Os tipos de custo

Uma plataforma Databricks tem duas faturas possíveis: a da **Databricks** e a do **provedor de nuvem** (AWS, Azure, GCP). O que cai em cada uma depende de o compute ser serverless ou clássico e de o storage ser gerenciado ou próprio.

| Tipo | Unidade | Quem cobra (serverless) | Quem cobra (clássico, conta própria) | Neste projeto |
|---|---|---|---|---|
| Computação: pipelines, jobs, notebooks | DBU | Databricks (a máquina está incluída no DBU) | Databricks cobra o DBU; a AWS cobra EC2 e EBS | serverless |
| Computação: SQL warehouse | DBU | Databricks | Databricks + EC2 (warehouse clássico ou pro) | serverless |
| Armazenamento | DSU ou GB-mês | Databricks (default storage) | AWS (S3 do bucket próprio) | default storage |
| Operações de storage | DSU ou requisições | Databricks (tier 1 e tier 2) | AWS (PUT, GET, LIST no S3) | default storage |
| Rede | GB | Databricks (conectividade e egress serverless) | AWS (NAT gateway, egress, entre regiões) | próximo de zero |
| Serviços gerenciados | DBU | Databricks (predictive optimization, data quality monitoring) | Databricks | sim |
| IA e Genie | DBU | Databricks | Databricks | Genie gratuito no Free |

**Por que isso importa:** o DBU do serverless parece mais caro que o do clássico, mas já inclui a máquina. A comparação justa é **DBU serverless** contra **DBU clássico + EC2 + tempo ocioso do cluster**. No clássico, o cluster também cobra enquanto sobe e enquanto espera o desligamento automático.

### Preço depende do SKU, do plano e da região

- **SKU:** cada produto tem um preço por DBU. Neste workspace, o SQL serverless sai a US$ 0,70 por DBU e o compute de jobs serverless, que roda os pipelines, a US$ 0,35 por DBU.
- **Plano:** Premium e Enterprise têm preços diferentes para o mesmo SKU.
- **Região:** o mesmo SKU custa mais caro em São Paulo. No `list_prices` deste workspace, o compute serverless de uso geral Enterprise custa US$ 0,95 por DBU em us-east-2 (Ohio) e US$ 1,14 em sa-east-1 (São Paulo). Para uma operadora de saúde que precise manter os dados no Brasil, essa diferença de cerca de 20% entra no orçamento.

## 2. Custo realizado (20/11 a 14/12/2026)

![Custo por execução do pipeline em dev e prd](img/custo_pipeline.png)

| Produto | US$ | % | US$/DBU |
|---|---|---|---|
| SQL (warehouse do dashboard e consultas) | 40,54 | 65% | 0,70 |
| DLT (pipelines dev e prd) | 13,56 | 22% | 0,35 |
| Notebook serverless | 3,73 | 6% | 0,75 |
| Jobs | 1,74 | 3% | 0,35 |
| Predictive optimization | 1,66 | 3% | 0,35 |
| Data quality monitoring | 1,28 | 2% | 0,35 |
| **Total de computação** | **62,50** | | |

- **O maior custo é consulta, não pipeline.** O warehouse concentrou o uso nos dias de desenvolvimento do dashboard: US$ 11,39 em 09/12 e US$ 8,01 em 11/12.
- **Carga de histórico versus rotina.** A carga das 66 competências em prd levou de 45 a 48 minutos e custou cerca de US$ 6. Uma execução de rotina leva cerca de 1,2 minuto e custa de US$ 0,12 a 0,17.
- **Sem dado novo, nada é recalculado.** No event log, as materialized views escolhem `NO_OP` quando a origem não mudou. O recálculo completo só aconteceu na carga do histórico (o planejador rejeitou o incremental por tamanho da mudança), na primeira computação de um fato e quando o SQL de uma tabela mudou.

## 3. Armazenamento

![GB médio armazenado e custo do default storage x S3 Standard](img/custo_armazenamento.png)

1 DSU de espaço equivale a 1 GB-mês. As operações são cobradas à parte: 0,2174 DSU por mil operações de tier 1 (PUT, COPY, POST, LIST) e 0,0174 DSU por mil de tier 2 (GET e demais).

| Mês | GB médio | Espaço US$ | Operações US$ |
|---|---|---|---|
| jul/2026 | 21 | 0,48 | 0,10 |
| ago/2026 | 51 | 1,17 | 0,12 |
| set/2026 | 27 | 0,61 | 0,60 |
| out/2026 | 25 | 0,57 | 0,60 |
| nov/2026 | 13 | 0,29 | 0,46 |
| dez/2026 (1 a 15, projetado) | cerca de 170 | 1,92 | 1,12 |

- **Preço observado do DSU:** US$ 0,023 por GB-mês. É o mesmo patamar do S3 Standard de referência (cerca de US$ 0,023 por GB-mês em us-east). No espaço, o default storage não sai mais caro que um bucket próprio.
- **As operações pesam quase tanto quanto o espaço** nos meses de carga. Num bucket próprio, o S3 também cobra requisições, então esse custo não desaparece.
- **Os números são do workspace inteiro**, incluindo outros experimentos. Para isolar o projeto, use o `DESCRIBE DETAIL` por tabela (`sizeInBytes`).

## 4. Projeção mensal de prd em regime

![Projeção mensal e parâmetros](img/custo_cenarios.png)

A view `projecao_mensal` calcula a projeção a partir do uso real e da tabela `parametros`.

| Cenário | Componente | Como calcula | Ordem de grandeza |
|---|---|---|---|
| Databricks serverless (hoje) | Pipeline | mediana da execução de rotina × 10 execuções/mês | cerca de US$ 1,50 |
| Databricks serverless (hoje) | Warehouse SQL | custo por hora ativa × horas/dia × 22 dias úteis | US$ 30 a 60 (depende do uso) |
| Databricks serverless (hoje) | Armazenamento | GB médio × preço do DSU + operações | US$ 4 a 6 |
| AWS com cluster clássico | DBU Databricks | minutos de cluster × DBU/hora × preço do DBU de jobs clássico | parâmetro a informar |
| AWS com cluster clássico | EC2 | minutos de cluster × custo da instância/hora | parâmetro a informar |
| AWS com cluster clássico | S3 | GB médio × S3 Standard (requisições à parte) | cerca de US$ 4 |

O cenário clássico fica vazio até os parâmetros `ec2_usd_hora_cluster`, `dbu_hora_cluster` e `minutos_cluster_execucao` serem preenchidos com a instância escolhida. Assim, nenhum preço de máquina entra sem fonte e data.

**Leitura para uma carga como esta:** o pipeline roda cerca de 10 vezes por mês e por pouco mais de um minuto. No clássico, só a subida do cluster já leva alguns minutos por execução. Para cargas curtas e esporádicas, o serverless tende a sair mais barato, e o warehouse do dashboard continua sendo a maior parcela nos dois cenários. O clássico compensa em cargas longas e contínuas, com instância reservada ou spot.

## 5. Onde atuar

| Alavanca | Afeta | Como |
|---|---|---|
| Fatos agregados para o dashboard | Warehouse | o dashboard lê dezenas de milhares de linhas em vez de 16 milhões por mês (já feito) |
| Desligamento automático e tamanho do warehouse | Warehouse | auto-stop curto e o menor tamanho que atende |
| Execução só com dado novo | Pipeline | a ingestão só dispara o pipeline quando há arquivo novo (tarefa 7.3) |
| Retenção e `VACUUM` | Armazenamento | `delta.deletedFileRetentionDuration` e predictive optimization |
| Ciclo de vida da landing | Armazenamento (bucket próprio) | mover arquivos antigos para S3 Infrequent Access ou Glacier |
| Região | Tudo | comparar us-east e sa-east no `list_prices` antes de decidir |

## No ambiente corporativo

- **Tags de custo:** `custom_tags` nos clusters, jobs e pipelines (centro de custo, domínio, ambiente) e `budget policies` no serverless, para ratear a fatura por área. Aqui o ambiente é identificado pelo event log de cada pipeline.
- **Orçamento e alerta:** orçamentos no console da conta Databricks e alerta SQL sobre `custo_mensal` quando o mês passar do previsto.
- **Fatura da nuvem:** com compute clássico, juntar o `system.billing` ao Cost and Usage Report da AWS (EC2, EBS, S3, NAT) pelo mesmo conjunto de tags.
- **Preço negociado:** o custo real usa o desconto do contrato (commit). O preço de lista serve para comparar cenários, não para fechar orçamento.
- **Acesso:** o dashboard de custo fica restrito ao grupo do AD de FinOps e da plataforma.

## Fontes

- [Monitor default storage costs (Databricks)](https://docs.databricks.com/aws/en/admin/usage/default-storage)
- [Default storage pricing (Databricks)](https://www.databricks.com/product/pricing/storage)
- [Amazon S3 pricing](https://aws.amazon.com/s3/pricing/) e [AWS Pricing Calculator](https://calculator.aws/)
- `system.billing.usage` e `system.billing.list_prices` deste workspace, consultados em 14 e 15/12/2026
