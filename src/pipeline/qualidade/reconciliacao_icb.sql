-- Reconciliação entre camadas (tarefa 1.5), como expectation.
-- Substitui a primeira consulta do verificacao_competencias.sql.
--
-- Uma linha por competência (AAAAMM), com as linhas de cada camada:
--   manifesto     linhas contadas na extração, versão vigente de cada UF (stage.icb_manifestos)
--   bronze        linhas da bronze NAS VERSÕES dos manifestos vigentes
--   silver        linhas da silver
--   gold_detalhe  linhas de f_beneficiarios_competencia
--   gold_resumo, gold_mercado, gold_perfil
--                 soma de qt_linhas_origem de cada fato agregado
-- Todas precisam ser iguais. Uma regra por par de camadas, para o event log dizer
-- ONDE a contagem quebrou. Ação FAIL (decisão de 15/12/2026).
-- Se falhar, NÃO ajustar regra para fazer número bater: investigar a diferença.
--
-- Competência que existe numa camada e não em outra entra com 0 na que falta
-- (coalesce), e falha: nulo numa expectation não deixaria claro o que aconteceu.
--
-- Falha esperada e benigna: pipeline disparado DURANTE uma extração. O CSV de uma
-- versão nova pode entrar na bronze antes do manifesto existir. A silver passa a usar
-- essa versão e bronze_bate_silver falha. Rodar de novo depois que a extração termina
-- resolve, sem full refresh.
--
-- A falha marca o update como falho. Tabelas já atualizadas no mesmo update não
-- voltam atrás: é verificação que para e avisa, não barreira na frente da gold.
--
-- Custo (medido em dev, 15/12/2026): sem dado novo, NO_OP. Quando alguma camada muda,
-- COMPLETE_RECOMPUTE: o planejador recusa o plano incremental
-- (INCREMENTAL_PLAN_REJECTED_BY_COST_MODEL / EXCESSIVE_OPERATOR_NESTING, efeito dos
-- vários agregados e junções). Releitura de bronze, silver e gold uma vez por carga
-- mensal: cerca de 1 min em dev (10 competências). Em prd, conferir a duração na
-- primeira execução depois do CD.

CREATE OR REFRESH MATERIALIZED VIEW stage.qualidade_reconciliacao_icb (
  competencia          STRING COMMENT 'Competência AAAAMM.',
  ufs_manifesto        BIGINT COMMENT 'UFs com manifesto na competência.',
  linhas_manifesto     BIGINT COMMENT 'Linhas contadas na extração, versão vigente de cada UF.',
  linhas_bronze        BIGINT COMMENT 'Linhas da bronze nas versões dos manifestos vigentes.',
  linhas_silver        BIGINT COMMENT 'Linhas da silver.',
  linhas_gold_detalhe  BIGINT COMMENT 'Linhas de gold_carteira.f_beneficiarios_competencia.',
  linhas_gold_resumo   BIGINT COMMENT 'Soma de qt_linhas_origem de gold_carteira.f_carteira_operadora_uf.',
  linhas_gold_mercado  BIGINT COMMENT 'Soma de qt_linhas_origem de gold_carteira.f_mercado_operadora_uf.',
  linhas_gold_perfil   BIGINT COMMENT 'Soma de qt_linhas_origem de gold_carteira.f_perfil_uf.',
  CONSTRAINT manifesto_bate_bronze    EXPECT (linhas_manifesto = linhas_bronze)      ON VIOLATION FAIL UPDATE,
  CONSTRAINT bronze_bate_silver       EXPECT (linhas_bronze = linhas_silver)         ON VIOLATION FAIL UPDATE,
  CONSTRAINT silver_bate_gold_detalhe EXPECT (linhas_silver = linhas_gold_detalhe)   ON VIOLATION FAIL UPDATE,
  CONSTRAINT silver_bate_gold_resumo  EXPECT (linhas_silver = linhas_gold_resumo)    ON VIOLATION FAIL UPDATE,
  CONSTRAINT silver_bate_gold_mercado EXPECT (linhas_silver = linhas_gold_mercado)   ON VIOLATION FAIL UPDATE,
  CONSTRAINT silver_bate_gold_perfil  EXPECT (linhas_silver = linhas_gold_perfil)    ON VIOLATION FAIL UPDATE
)
COMMENT 'Reconciliação de linhas por competência: manifesto, bronze, silver e fatos da gold.'
AS
WITH manifesto AS (
  -- max(linhas): o mesmo manifesto lido duas vezes não pode dobrar a contagem
  SELECT dl_competencia, dl_uf, dl_versao, max(linhas) AS linhas
  FROM stage.icb_manifestos
  GROUP BY dl_competencia, dl_uf, dl_versao
),
manifesto_vigente AS (
  SELECT dl_competencia, dl_uf, dl_versao, linhas
  FROM (SELECT *, max(dl_versao) OVER (PARTITION BY dl_competencia, dl_uf) AS versao_vigente
        FROM manifesto)
  WHERE dl_versao = versao_vigente
),
bronze_versao AS (
  -- agrega antes de cruzar: a bronze tem todas as versões de todos os arquivos
  SELECT dl_competencia, dl_uf, dl_versao, count(*) AS linhas
  FROM bronze_ans.icb_beneficiarios
  GROUP BY dl_competencia, dl_uf, dl_versao
),
m AS (
  SELECT mv.dl_competencia AS competencia,
         count(*)                     AS ufs,
         sum(mv.linhas)               AS linhas_manifesto,
         sum(coalesce(bv.linhas, 0))  AS linhas_bronze
  FROM manifesto_vigente mv
  LEFT JOIN bronze_versao bv
    ON bv.dl_competencia = mv.dl_competencia
   AND bv.dl_uf          = mv.dl_uf
   AND bv.dl_versao      = mv.dl_versao
  GROUP BY mv.dl_competencia
),
s AS (
  SELECT dl_competencia AS competencia, count(*) AS linhas
  FROM silver_ans.icb_beneficiarios GROUP BY dl_competencia
),
gd AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, count(*) AS linhas
  FROM gold_carteira.f_beneficiarios_competencia GROUP BY 1
),
gr AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, sum(qt_linhas_origem) AS linhas
  FROM gold_carteira.f_carteira_operadora_uf GROUP BY 1
),
gm AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, sum(qt_linhas_origem) AS linhas
  FROM gold_carteira.f_mercado_operadora_uf GROUP BY 1
),
gp AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, sum(qt_linhas_origem) AS linhas
  FROM gold_carteira.f_perfil_uf GROUP BY 1
),
competencias AS (
  SELECT competencia FROM m  UNION
  SELECT competencia FROM s  UNION
  SELECT competencia FROM gd UNION
  SELECT competencia FROM gr UNION
  SELECT competencia FROM gm UNION
  SELECT competencia FROM gp
)
SELECT
  c.competencia,
  coalesce(m.ufs, 0)               AS ufs_manifesto,
  coalesce(m.linhas_manifesto, 0)  AS linhas_manifesto,
  coalesce(m.linhas_bronze, 0)     AS linhas_bronze,
  coalesce(s.linhas, 0)            AS linhas_silver,
  coalesce(gd.linhas, 0)           AS linhas_gold_detalhe,
  coalesce(gr.linhas, 0)           AS linhas_gold_resumo,
  coalesce(gm.linhas, 0)           AS linhas_gold_mercado,
  coalesce(gp.linhas, 0)           AS linhas_gold_perfil
FROM competencias c
LEFT JOIN m  ON m.competencia  = c.competencia
LEFT JOIN s  ON s.competencia  = c.competencia
LEFT JOIN gd ON gd.competencia = c.competencia
LEFT JOIN gr ON gr.competencia = c.competencia
LEFT JOIN gm ON gm.competencia = c.competencia
LEFT JOIN gp ON gp.competencia = c.competencia;
