-- =====================================================================
-- Custo da plataforma: parâmetros, views de custo e projeção
-- =====================================================================
-- Fonte: tabelas de sistema do Databricks (system.billing.usage e list_prices) e o
-- event log dos pipelines. Custo calculado a PREÇO DE LISTA, em USD: no Free nada é
-- cobrado, e o número responde "quanto custaria", sem desconto negociado.
--
-- O custo é do WORKSPACE, não do catálogo: as views de dev e de prd leem os mesmos
-- dados e classificam cada linha por ambiente (pipeline de dev, de prd ou outro uso).
-- Existem nos dois catálogos só para seguir o fluxo dev -> PR -> prd.
--
--   parametros               tabela   premissas da projeção e preços de referência fora do Databricks
--   uso_diario               view     uma linha por dia x produto x SKU x tipo x recurso, com custo
--   custo_mensal             view     mês x categoria x produto x ambiente
--   custo_execucao_pipeline  view     custo e duração de cada execução dos pipelines do projeto
--   armazenamento_mensal     view     GB médio, custo de espaço e de operações, equivalente S3
--   projecao_mensal          view     custo mensal de prd em regime: Databricks hoje e cenário AWS clássico
--
-- Aplicação: manual, fora do bundle (como as metric views), em dev e depois em prd a
-- partir da main. Idempotente: CREATE OR REPLACE nas views; a tabela de parâmetros só
-- recebe as linhas que ainda não existem (valor alterado à mão é preservado).
--
-- Detalhamento dos tipos de custo e dos cenários: docs/custo.md.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Ambiente: dev
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS saude_dev.custo_plataforma
  COMMENT 'Custo da plataforma a preço de lista (USD): uso diário, mensal, por execução, armazenamento e projeção. Fora do pipeline (custo/)';

-- Premissas e preços que não estão no system.billing. Valor NULL = ainda não informado:
-- a projeção mostra o item como não calculado, em vez de inventar número.
CREATE TABLE IF NOT EXISTS saude_dev.custo_plataforma.parametros (
  parametro       STRING  NOT NULL COMMENT 'Chave do parâmetro',
  valor           DOUBLE           COMMENT 'Valor numérico. NULL = não informado',
  unidade         STRING           COMMENT 'Unidade do valor',
  descricao       STRING           COMMENT 'O que o parâmetro representa',
  fonte           STRING           COMMENT 'De onde veio o valor (link ou premissa)',
  data_referencia DATE             COMMENT 'Data da cotação ou da premissa'
)
COMMENT 'Premissas da projeção de custo e preços de referência fora do Databricks (AWS, câmbio). Atualizar com UPDATE e registrar fonte e data.';

MERGE INTO saude_dev.custo_plataforma.parametros AS p
USING (
  SELECT * FROM VALUES
    ('execucoes_pipeline_mes', 10.0,  'execuções/mês', 'Execuções do pipeline de prd por mês (ingestão nos dias 3 a 12)', 'premissa do projeto', DATE'2026-12-15'),
    ('horas_warehouse_dia',    1.0,   'horas/dia',     'Horas de warehouse SQL ativo por dia útil (uso do dashboard)', 'premissa do projeto', DATE'2026-12-15'),
    ('dias_uteis_mes',         22.0,  'dias',          'Dias úteis por mês', 'premissa do projeto', DATE'2026-12-15'),
    ('s3_standard_usd_gb_mes', 0.023, 'USD/GB-mês',    'S3 Standard, primeiros 50 TB, us-east', 'https://aws.amazon.com/s3/pricing/ (confirmar no AWS Pricing Calculator)', DATE'2026-12-15'),
    ('ec2_usd_hora_cluster',   NULL,  'USD/hora',      'Custo EC2 on-demand do cluster clássico inteiro (driver + workers)', 'preencher pelo AWS Pricing Calculator', NULL),
    ('dbu_hora_cluster',       NULL,  'DBU/hora',      'DBU por hora do mesmo cluster clássico (soma dos nós)', 'preencher pela página de preços da Databricks', NULL),
    ('minutos_cluster_execucao', NULL, 'minutos',      'Minutos de cluster clássico por execução, incluindo subida do cluster', 'preencher após teste ou premissa', NULL),
    ('cambio_usd_brl',         NULL,  'BRL por USD',   'Câmbio para exibir em reais (o cálculo fica em USD)', 'preencher com a cotação e a data', NULL)
  AS v(parametro, valor, unidade, descricao, fonte, data_referencia)
) AS v
ON p.parametro = v.parametro
WHEN NOT MATCHED THEN INSERT *;


CREATE OR REPLACE VIEW saude_dev.custo_plataforma.uso_diario
COMMENT 'Uso diário do workspace com custo a preço de lista (USD). Categoria: Computação, Armazenamento, Genie, Rede. Ambiente: prd e dev pelos pipelines do projeto; o resto é compartilhado.'
AS
WITH pipelines AS (
  -- Ambiente de cada pipeline do projeto, pelo event log de cada catálogo (sem id no código)
  SELECT DISTINCT origin.pipeline_id AS pipeline_id, 'prd' AS ambiente
  FROM saude_prd.stage.event_log_lakehouse_saude
  UNION
  SELECT DISTINCT origin.pipeline_id, 'dev'
  FROM saude_dev.stage.event_log_lakehouse_saude
)
SELECT
  u.usage_date                                              AS data,
  date_trunc('MONTH', u.usage_date)                         AS mes,
  CASE
    WHEN u.billing_origin_product = 'DEFAULT_STORAGE' THEN 'Armazenamento'
    WHEN u.billing_origin_product = 'GENIE'           THEN 'Genie'
    WHEN u.billing_origin_product = 'NETWORKING'      THEN 'Rede'
    ELSE 'Computação'
  END                                                       AS categoria,
  u.billing_origin_product                                  AS produto,
  u.sku_name                                                AS sku,
  u.usage_type                                              AS tipo_uso,
  u.usage_unit                                              AS unidade,
  CASE
    WHEN p.ambiente IS NOT NULL                     THEN p.ambiente
    WHEN u.usage_metadata.dlt_pipeline_id IS NOT NULL THEN 'outro pipeline'
    ELSE 'compartilhado'
  END                                                       AS ambiente,
  coalesce(u.usage_metadata.dlt_pipeline_id,
           u.usage_metadata.warehouse_id,
           u.usage_metadata.job_id)                         AS recurso_id,
  u.usage_metadata.dlt_update_id                            AS execucao_id,
  sum(u.usage_quantity)                                     AS quantidade,
  max(lp.pricing.default)                                   AS preco_lista_usd,
  -- SKU sem preço de lista (ex.: GENIE_FREE_USAGE) entra com custo 0 e fica marcado
  coalesce(sum(u.usage_quantity * lp.pricing.default), 0)   AS custo_usd,
  max(lp.pricing.default) IS NULL                           AS sem_preco_lista
FROM system.billing.usage u
LEFT JOIN system.billing.list_prices lp
  ON  u.sku_name = lp.sku_name
  AND u.cloud    = lp.cloud
  AND u.usage_end_time >= lp.price_start_time
  AND (lp.price_end_time IS NULL OR u.usage_end_time < lp.price_end_time)
LEFT JOIN pipelines p
  ON u.usage_metadata.dlt_pipeline_id = p.pipeline_id
GROUP BY ALL;


CREATE OR REPLACE VIEW saude_dev.custo_plataforma.custo_mensal
COMMENT 'Custo mensal a preço de lista (USD) por categoria, produto e ambiente.'
AS
SELECT
  mes,
  categoria,
  produto,
  ambiente,
  round(sum(quantidade), 3) AS quantidade,
  max(unidade)              AS unidade,
  round(sum(custo_usd), 2)  AS custo_usd
FROM saude_dev.custo_plataforma.uso_diario
GROUP BY ALL;


CREATE OR REPLACE VIEW saude_dev.custo_plataforma.custo_execucao_pipeline
COMMENT 'Custo e duração de cada execução (update) dos pipelines do projeto. Uso sem execucao_id (manutenção fora de um update) fica fora desta view e aparece em uso_diario.'
AS
WITH eventos AS (
  SELECT 'prd' AS ambiente, origin.update_id AS execucao_id, timestamp
  FROM saude_prd.stage.event_log_lakehouse_saude
  WHERE origin.update_id IS NOT NULL
  UNION ALL
  SELECT 'dev', origin.update_id, timestamp
  FROM saude_dev.stage.event_log_lakehouse_saude
  WHERE origin.update_id IS NOT NULL
),
duracao AS (
  SELECT ambiente, execucao_id, min(timestamp) AS inicio, max(timestamp) AS fim
  FROM eventos
  GROUP BY ALL
)
SELECT
  u.ambiente,
  u.execucao_id,
  d.inicio,
  d.fim,
  round((unix_timestamp(d.fim) - unix_timestamp(d.inicio)) / 60.0, 1) AS minutos,
  round(sum(u.quantidade), 3)                                         AS dbus,
  round(sum(u.custo_usd), 4)                                          AS custo_usd
FROM saude_dev.custo_plataforma.uso_diario u
LEFT JOIN duracao d
  ON u.execucao_id = d.execucao_id
WHERE u.execucao_id IS NOT NULL
  AND u.ambiente IN ('prd', 'dev')
GROUP BY ALL;


CREATE OR REPLACE VIEW saude_dev.custo_plataforma.armazenamento_mensal
COMMENT 'Armazenamento padrão (default storage) por mês: GB médio armazenado, custo de espaço e de operações, e o equivalente em S3 Standard com o preço de parametros. 1 DSU de espaço = 1 GB-mês.'
AS
WITH base AS (
  SELECT
    mes,
    sum(CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN quantidade END) AS dsu_espaco,
    sum(CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN custo_usd  END) AS custo_espaco_usd,
    sum(CASE WHEN tipo_uso = 'API_OPERATION' THEN custo_usd  END) AS custo_operacoes_usd,
    count(DISTINCT CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN data END) AS dias_com_registro,
    max(CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN data END)            AS ultimo_dia
  FROM saude_dev.custo_plataforma.uso_diario
  WHERE categoria = 'Armazenamento'
  GROUP BY mes
)
SELECT
  b.mes,
  b.dias_com_registro,
  -- Mês fechado: DSU de espaço já é GB-mês. Mês em andamento: o DSU cobre só até o último
  -- dia com registro; projeta para o mês inteiro.
  round(CASE WHEN b.mes = date_trunc('MONTH', current_date())
             THEN b.dsu_espaco * day(last_day(b.mes)) / nullif(day(b.ultimo_dia), 0)
             ELSE b.dsu_espaco END, 1)                                           AS gb_medio,
  round(b.custo_espaco_usd / nullif(b.dsu_espaco, 0), 4)                         AS preco_dsu_usd,
  round(b.custo_espaco_usd, 2)                                                   AS custo_espaco_usd,
  round(b.custo_operacoes_usd, 2)                                                AS custo_operacoes_usd,
  round(coalesce(b.custo_espaco_usd, 0) + coalesce(b.custo_operacoes_usd, 0), 2) AS custo_total_usd,
  round(CASE WHEN b.mes = date_trunc('MONTH', current_date())
             THEN b.dsu_espaco * day(last_day(b.mes)) / nullif(day(b.ultimo_dia), 0)
             ELSE b.dsu_espaco END * s3.valor, 2)                                AS s3_espaco_equivalente_usd
FROM base b
CROSS JOIN (SELECT valor FROM saude_dev.custo_plataforma.parametros
            WHERE parametro = 's3_standard_usd_gb_mes') s3;


CREATE OR REPLACE VIEW saude_dev.custo_plataforma.projecao_mensal
COMMENT 'Projeção do custo mensal de prd em regime (USD): componentes do Databricks serverless observados no uso real e o cenário AWS com cluster clássico e S3, a partir de parametros. Linha sem parâmetro informado fica com custo NULL.'
AS
WITH par AS (
  SELECT
    max(CASE WHEN parametro = 'execucoes_pipeline_mes'   THEN valor END) AS execucoes_mes,
    max(CASE WHEN parametro = 'horas_warehouse_dia'      THEN valor END) AS horas_dia,
    max(CASE WHEN parametro = 'dias_uteis_mes'           THEN valor END) AS dias_uteis,
    max(CASE WHEN parametro = 's3_standard_usd_gb_mes'   THEN valor END) AS s3_gb_mes,
    max(CASE WHEN parametro = 'ec2_usd_hora_cluster'     THEN valor END) AS ec2_hora,
    max(CASE WHEN parametro = 'dbu_hora_cluster'         THEN valor END) AS dbu_hora,
    max(CASE WHEN parametro = 'minutos_cluster_execucao' THEN valor END) AS minutos_exec
  FROM saude_dev.custo_plataforma.parametros
),
execucao_rotina AS (
  -- Execução típica de prd: mediana das execuções de até 10 min (exclui cargas de histórico)
  SELECT percentile_approx(custo_usd, 0.5) AS custo_exec
  FROM saude_dev.custo_plataforma.custo_execucao_pipeline
  WHERE ambiente = 'prd' AND minutos <= 10
),
warehouse AS (
  -- Custo observado por hora ativa do warehouse SQL nos últimos 30 dias
  SELECT sum(u.usage_quantity * lp.pricing.default)
         / nullif(count(DISTINCT date_trunc('HOUR', u.usage_start_time)), 0) AS custo_hora
  FROM system.billing.usage u
  JOIN system.billing.list_prices lp
    ON  u.sku_name = lp.sku_name AND u.cloud = lp.cloud
    AND u.usage_end_time >= lp.price_start_time
    AND (lp.price_end_time IS NULL OR u.usage_end_time < lp.price_end_time)
  WHERE u.billing_origin_product = 'SQL'
    AND u.usage_date >= current_date() - INTERVAL 30 DAYS
),
storage AS (
  SELECT gb_medio, preco_dsu_usd, custo_operacoes_usd
  FROM saude_dev.custo_plataforma.armazenamento_mensal
  ORDER BY mes DESC
  LIMIT 1
),
preco_classico AS (
  -- Preço de lista do DBU de jobs em compute clássico (sem a infraestrutura, que a AWS cobra à parte)
  SELECT max(pricing.default) AS usd_dbu
  FROM system.billing.list_prices
  WHERE sku_name = 'PREMIUM_JOBS_COMPUTE' AND cloud = 'AWS' AND price_end_time IS NULL
)
SELECT 'Databricks serverless (hoje)' AS cenario, 'Pipeline'  AS componente,
       'Mediana da execução de rotina × execuções/mês. DBU inclui a infraestrutura' AS como_calcula,
       round(e.custo_exec * p.execucoes_mes, 2) AS custo_usd_mes
FROM execucao_rotina e CROSS JOIN par p
UNION ALL
SELECT 'Databricks serverless (hoje)', 'Warehouse SQL (dashboard)',
       'Custo por hora ativa observado × horas/dia × dias úteis',
       round(w.custo_hora * p.horas_dia * p.dias_uteis, 2)
FROM warehouse w CROSS JOIN par p
UNION ALL
SELECT 'Databricks serverless (hoje)', 'Armazenamento padrão',
       'GB médio do último mês × preço do DSU (1 DSU = 1 GB-mês) + operações do último mês',
       round(s.gb_medio * s.preco_dsu_usd + coalesce(s.custo_operacoes_usd, 0), 2)
FROM storage s
UNION ALL
SELECT 'AWS com cluster clássico', 'Pipeline: DBU Databricks',
       'Minutos de cluster por execução × execuções/mês × DBU/hora × preço DBU jobs clássico',
       round(p.minutos_exec / 60 * p.execucoes_mes * p.dbu_hora * c.usd_dbu, 2)
FROM par p CROSS JOIN preco_classico c
UNION ALL
SELECT 'AWS com cluster clássico', 'Pipeline: EC2 (conta AWS)',
       'Minutos de cluster por execução × execuções/mês × custo EC2/hora',
       round(p.minutos_exec / 60 * p.execucoes_mes * p.ec2_hora, 2)
FROM par p
UNION ALL
SELECT 'AWS com cluster clássico', 'Armazenamento: S3 (conta AWS)',
       'GB médio do último mês × S3 Standard; requisições S3 à parte',
       round(s.gb_medio * p.s3_gb_mes, 2)
FROM storage s CROSS JOIN par p;

-- ---------------------------------------------------------------------
-- Ambiente: prd
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS saude_prd.custo_plataforma
  COMMENT 'Custo da plataforma a preço de lista (USD): uso diário, mensal, por execução, armazenamento e projeção. Fora do pipeline (custo/)';

-- Premissas e preços que não estão no system.billing. Valor NULL = ainda não informado:
-- a projeção mostra o item como não calculado, em vez de inventar número.
CREATE TABLE IF NOT EXISTS saude_prd.custo_plataforma.parametros (
  parametro       STRING  NOT NULL COMMENT 'Chave do parâmetro',
  valor           DOUBLE           COMMENT 'Valor numérico. NULL = não informado',
  unidade         STRING           COMMENT 'Unidade do valor',
  descricao       STRING           COMMENT 'O que o parâmetro representa',
  fonte           STRING           COMMENT 'De onde veio o valor (link ou premissa)',
  data_referencia DATE             COMMENT 'Data da cotação ou da premissa'
)
COMMENT 'Premissas da projeção de custo e preços de referência fora do Databricks (AWS, câmbio). Atualizar com UPDATE e registrar fonte e data.';

MERGE INTO saude_prd.custo_plataforma.parametros AS p
USING (
  SELECT * FROM VALUES
    ('execucoes_pipeline_mes', 10.0,  'execuções/mês', 'Execuções do pipeline de prd por mês (ingestão nos dias 3 a 12)', 'premissa do projeto', DATE'2026-12-15'),
    ('horas_warehouse_dia',    1.0,   'horas/dia',     'Horas de warehouse SQL ativo por dia útil (uso do dashboard)', 'premissa do projeto', DATE'2026-12-15'),
    ('dias_uteis_mes',         22.0,  'dias',          'Dias úteis por mês', 'premissa do projeto', DATE'2026-12-15'),
    ('s3_standard_usd_gb_mes', 0.023, 'USD/GB-mês',    'S3 Standard, primeiros 50 TB, us-east', 'https://aws.amazon.com/s3/pricing/ (confirmar no AWS Pricing Calculator)', DATE'2026-12-15'),
    ('ec2_usd_hora_cluster',   NULL,  'USD/hora',      'Custo EC2 on-demand do cluster clássico inteiro (driver + workers)', 'preencher pelo AWS Pricing Calculator', NULL),
    ('dbu_hora_cluster',       NULL,  'DBU/hora',      'DBU por hora do mesmo cluster clássico (soma dos nós)', 'preencher pela página de preços da Databricks', NULL),
    ('minutos_cluster_execucao', NULL, 'minutos',      'Minutos de cluster clássico por execução, incluindo subida do cluster', 'preencher após teste ou premissa', NULL),
    ('cambio_usd_brl',         NULL,  'BRL por USD',   'Câmbio para exibir em reais (o cálculo fica em USD)', 'preencher com a cotação e a data', NULL)
  AS v(parametro, valor, unidade, descricao, fonte, data_referencia)
) AS v
ON p.parametro = v.parametro
WHEN NOT MATCHED THEN INSERT *;


CREATE OR REPLACE VIEW saude_prd.custo_plataforma.uso_diario
COMMENT 'Uso diário do workspace com custo a preço de lista (USD). Categoria: Computação, Armazenamento, Genie, Rede. Ambiente: prd e dev pelos pipelines do projeto; o resto é compartilhado.'
AS
WITH pipelines AS (
  -- Ambiente de cada pipeline do projeto, pelo event log de cada catálogo (sem id no código)
  SELECT DISTINCT origin.pipeline_id AS pipeline_id, 'prd' AS ambiente
  FROM saude_prd.stage.event_log_lakehouse_saude
  UNION
  SELECT DISTINCT origin.pipeline_id, 'dev'
  FROM saude_dev.stage.event_log_lakehouse_saude
)
SELECT
  u.usage_date                                              AS data,
  date_trunc('MONTH', u.usage_date)                         AS mes,
  CASE
    WHEN u.billing_origin_product = 'DEFAULT_STORAGE' THEN 'Armazenamento'
    WHEN u.billing_origin_product = 'GENIE'           THEN 'Genie'
    WHEN u.billing_origin_product = 'NETWORKING'      THEN 'Rede'
    ELSE 'Computação'
  END                                                       AS categoria,
  u.billing_origin_product                                  AS produto,
  u.sku_name                                                AS sku,
  u.usage_type                                              AS tipo_uso,
  u.usage_unit                                              AS unidade,
  CASE
    WHEN p.ambiente IS NOT NULL                     THEN p.ambiente
    WHEN u.usage_metadata.dlt_pipeline_id IS NOT NULL THEN 'outro pipeline'
    ELSE 'compartilhado'
  END                                                       AS ambiente,
  coalesce(u.usage_metadata.dlt_pipeline_id,
           u.usage_metadata.warehouse_id,
           u.usage_metadata.job_id)                         AS recurso_id,
  u.usage_metadata.dlt_update_id                            AS execucao_id,
  sum(u.usage_quantity)                                     AS quantidade,
  max(lp.pricing.default)                                   AS preco_lista_usd,
  -- SKU sem preço de lista (ex.: GENIE_FREE_USAGE) entra com custo 0 e fica marcado
  coalesce(sum(u.usage_quantity * lp.pricing.default), 0)   AS custo_usd,
  max(lp.pricing.default) IS NULL                           AS sem_preco_lista
FROM system.billing.usage u
LEFT JOIN system.billing.list_prices lp
  ON  u.sku_name = lp.sku_name
  AND u.cloud    = lp.cloud
  AND u.usage_end_time >= lp.price_start_time
  AND (lp.price_end_time IS NULL OR u.usage_end_time < lp.price_end_time)
LEFT JOIN pipelines p
  ON u.usage_metadata.dlt_pipeline_id = p.pipeline_id
GROUP BY ALL;


CREATE OR REPLACE VIEW saude_prd.custo_plataforma.custo_mensal
COMMENT 'Custo mensal a preço de lista (USD) por categoria, produto e ambiente.'
AS
SELECT
  mes,
  categoria,
  produto,
  ambiente,
  round(sum(quantidade), 3) AS quantidade,
  max(unidade)              AS unidade,
  round(sum(custo_usd), 2)  AS custo_usd
FROM saude_prd.custo_plataforma.uso_diario
GROUP BY ALL;


CREATE OR REPLACE VIEW saude_prd.custo_plataforma.custo_execucao_pipeline
COMMENT 'Custo e duração de cada execução (update) dos pipelines do projeto. Uso sem execucao_id (manutenção fora de um update) fica fora desta view e aparece em uso_diario.'
AS
WITH eventos AS (
  SELECT 'prd' AS ambiente, origin.update_id AS execucao_id, timestamp
  FROM saude_prd.stage.event_log_lakehouse_saude
  WHERE origin.update_id IS NOT NULL
  UNION ALL
  SELECT 'dev', origin.update_id, timestamp
  FROM saude_dev.stage.event_log_lakehouse_saude
  WHERE origin.update_id IS NOT NULL
),
duracao AS (
  SELECT ambiente, execucao_id, min(timestamp) AS inicio, max(timestamp) AS fim
  FROM eventos
  GROUP BY ALL
)
SELECT
  u.ambiente,
  u.execucao_id,
  d.inicio,
  d.fim,
  round((unix_timestamp(d.fim) - unix_timestamp(d.inicio)) / 60.0, 1) AS minutos,
  round(sum(u.quantidade), 3)                                         AS dbus,
  round(sum(u.custo_usd), 4)                                          AS custo_usd
FROM saude_prd.custo_plataforma.uso_diario u
LEFT JOIN duracao d
  ON u.execucao_id = d.execucao_id
WHERE u.execucao_id IS NOT NULL
  AND u.ambiente IN ('prd', 'dev')
GROUP BY ALL;


CREATE OR REPLACE VIEW saude_prd.custo_plataforma.armazenamento_mensal
COMMENT 'Armazenamento padrão (default storage) por mês: GB médio armazenado, custo de espaço e de operações, e o equivalente em S3 Standard com o preço de parametros. 1 DSU de espaço = 1 GB-mês.'
AS
WITH base AS (
  SELECT
    mes,
    sum(CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN quantidade END) AS dsu_espaco,
    sum(CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN custo_usd  END) AS custo_espaco_usd,
    sum(CASE WHEN tipo_uso = 'API_OPERATION' THEN custo_usd  END) AS custo_operacoes_usd,
    count(DISTINCT CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN data END) AS dias_com_registro,
    max(CASE WHEN tipo_uso = 'STORAGE_SPACE' THEN data END)            AS ultimo_dia
  FROM saude_prd.custo_plataforma.uso_diario
  WHERE categoria = 'Armazenamento'
  GROUP BY mes
)
SELECT
  b.mes,
  b.dias_com_registro,
  -- Mês fechado: DSU de espaço já é GB-mês. Mês em andamento: o DSU cobre só até o último
  -- dia com registro; projeta para o mês inteiro.
  round(CASE WHEN b.mes = date_trunc('MONTH', current_date())
             THEN b.dsu_espaco * day(last_day(b.mes)) / nullif(day(b.ultimo_dia), 0)
             ELSE b.dsu_espaco END, 1)                                           AS gb_medio,
  round(b.custo_espaco_usd / nullif(b.dsu_espaco, 0), 4)                         AS preco_dsu_usd,
  round(b.custo_espaco_usd, 2)                                                   AS custo_espaco_usd,
  round(b.custo_operacoes_usd, 2)                                                AS custo_operacoes_usd,
  round(coalesce(b.custo_espaco_usd, 0) + coalesce(b.custo_operacoes_usd, 0), 2) AS custo_total_usd,
  round(CASE WHEN b.mes = date_trunc('MONTH', current_date())
             THEN b.dsu_espaco * day(last_day(b.mes)) / nullif(day(b.ultimo_dia), 0)
             ELSE b.dsu_espaco END * s3.valor, 2)                                AS s3_espaco_equivalente_usd
FROM base b
CROSS JOIN (SELECT valor FROM saude_prd.custo_plataforma.parametros
            WHERE parametro = 's3_standard_usd_gb_mes') s3;


CREATE OR REPLACE VIEW saude_prd.custo_plataforma.projecao_mensal
COMMENT 'Projeção do custo mensal de prd em regime (USD): componentes do Databricks serverless observados no uso real e o cenário AWS com cluster clássico e S3, a partir de parametros. Linha sem parâmetro informado fica com custo NULL.'
AS
WITH par AS (
  SELECT
    max(CASE WHEN parametro = 'execucoes_pipeline_mes'   THEN valor END) AS execucoes_mes,
    max(CASE WHEN parametro = 'horas_warehouse_dia'      THEN valor END) AS horas_dia,
    max(CASE WHEN parametro = 'dias_uteis_mes'           THEN valor END) AS dias_uteis,
    max(CASE WHEN parametro = 's3_standard_usd_gb_mes'   THEN valor END) AS s3_gb_mes,
    max(CASE WHEN parametro = 'ec2_usd_hora_cluster'     THEN valor END) AS ec2_hora,
    max(CASE WHEN parametro = 'dbu_hora_cluster'         THEN valor END) AS dbu_hora,
    max(CASE WHEN parametro = 'minutos_cluster_execucao' THEN valor END) AS minutos_exec
  FROM saude_prd.custo_plataforma.parametros
),
execucao_rotina AS (
  -- Execução típica de prd: mediana das execuções de até 10 min (exclui cargas de histórico)
  SELECT percentile_approx(custo_usd, 0.5) AS custo_exec
  FROM saude_prd.custo_plataforma.custo_execucao_pipeline
  WHERE ambiente = 'prd' AND minutos <= 10
),
warehouse AS (
  -- Custo observado por hora ativa do warehouse SQL nos últimos 30 dias
  SELECT sum(u.usage_quantity * lp.pricing.default)
         / nullif(count(DISTINCT date_trunc('HOUR', u.usage_start_time)), 0) AS custo_hora
  FROM system.billing.usage u
  JOIN system.billing.list_prices lp
    ON  u.sku_name = lp.sku_name AND u.cloud = lp.cloud
    AND u.usage_end_time >= lp.price_start_time
    AND (lp.price_end_time IS NULL OR u.usage_end_time < lp.price_end_time)
  WHERE u.billing_origin_product = 'SQL'
    AND u.usage_date >= current_date() - INTERVAL 30 DAYS
),
storage AS (
  SELECT gb_medio, preco_dsu_usd, custo_operacoes_usd
  FROM saude_prd.custo_plataforma.armazenamento_mensal
  ORDER BY mes DESC
  LIMIT 1
),
preco_classico AS (
  -- Preço de lista do DBU de jobs em compute clássico (sem a infraestrutura, que a AWS cobra à parte)
  SELECT max(pricing.default) AS usd_dbu
  FROM system.billing.list_prices
  WHERE sku_name = 'PREMIUM_JOBS_COMPUTE' AND cloud = 'AWS' AND price_end_time IS NULL
)
SELECT 'Databricks serverless (hoje)' AS cenario, 'Pipeline'  AS componente,
       'Mediana da execução de rotina × execuções/mês. DBU inclui a infraestrutura' AS como_calcula,
       round(e.custo_exec * p.execucoes_mes, 2) AS custo_usd_mes
FROM execucao_rotina e CROSS JOIN par p
UNION ALL
SELECT 'Databricks serverless (hoje)', 'Warehouse SQL (dashboard)',
       'Custo por hora ativa observado × horas/dia × dias úteis',
       round(w.custo_hora * p.horas_dia * p.dias_uteis, 2)
FROM warehouse w CROSS JOIN par p
UNION ALL
SELECT 'Databricks serverless (hoje)', 'Armazenamento padrão',
       'GB médio do último mês × preço do DSU (1 DSU = 1 GB-mês) + operações do último mês',
       round(s.gb_medio * s.preco_dsu_usd + coalesce(s.custo_operacoes_usd, 0), 2)
FROM storage s
UNION ALL
SELECT 'AWS com cluster clássico', 'Pipeline: DBU Databricks',
       'Minutos de cluster por execução × execuções/mês × DBU/hora × preço DBU jobs clássico',
       round(p.minutos_exec / 60 * p.execucoes_mes * p.dbu_hora * c.usd_dbu, 2)
FROM par p CROSS JOIN preco_classico c
UNION ALL
SELECT 'AWS com cluster clássico', 'Pipeline: EC2 (conta AWS)',
       'Minutos de cluster por execução × execuções/mês × custo EC2/hora',
       round(p.minutos_exec / 60 * p.execucoes_mes * p.ec2_hora, 2)
FROM par p
UNION ALL
SELECT 'AWS com cluster clássico', 'Armazenamento: S3 (conta AWS)',
       'GB médio do último mês × S3 Standard; requisições S3 à parte',
       round(s.gb_medio * p.s3_gb_mes, 2)
FROM storage s CROSS JOIN par p;

-- ---------------------------------------------------------------------
-- Conferência (rodar com o catálogo do ambiente aplicado)
-- ---------------------------------------------------------------------
-- 1. A soma das views bate com o billing bruto dos últimos 30 dias: diferenca = 0
-- SELECT billing, vw, round(billing - vw, 3) AS diferenca
-- FROM (SELECT sum(usage_quantity) AS billing FROM system.billing.usage
--        WHERE usage_date >= current_date() - INTERVAL 30 DAYS)
-- CROSS JOIN (SELECT sum(quantidade) AS vw FROM saude_dev.custo_plataforma.uso_diario
--        WHERE data >= current_date() - INTERVAL 30 DAYS);
--
-- 2. Ambientes reconhecidos: deve listar prd e dev entre os pipelines
-- SELECT ambiente, round(sum(custo_usd), 2) FROM saude_dev.custo_plataforma.uso_diario GROUP BY ALL;
--
-- 3. Projeção: linhas do cenário AWS ficam NULL até preencher os parâmetros.
--    Se "Pipeline: DBU Databricks" seguir NULL depois disso, o SKU PREMIUM_JOBS_COMPUTE
--    não está no list_prices deste workspace: conferir com
--    SELECT DISTINCT sku_name FROM system.billing.list_prices WHERE sku_name LIKE '%JOBS_COMPUTE%';
-- SELECT * FROM saude_dev.custo_plataforma.projecao_mensal;
--
-- 4. Preencher um parâmetro (exemplo; registrar fonte e data):
-- UPDATE saude_dev.custo_plataforma.parametros
--    SET valor = <cotação>, fonte = '<fonte da cotação>', data_referencia = DATE'2026-12-15'
--  WHERE parametro = 'cambio_usd_brl';
