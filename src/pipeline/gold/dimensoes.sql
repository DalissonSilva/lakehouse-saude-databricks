-- Dimensões do domínio de carteira.
-- TRANSITÓRIO: nesta primeira entrega as dimensões são derivadas do próprio fato.
-- Serão substituídas pelos cadastros oficiais da ANS (operadoras ativas ∪ canceladas;
-- características dos produtos), que são as chaves estrangeiras indicadas no dicionário.
-- Atributo que varia entre competências: vale o da competência mais recente (max_by).

CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.d_operadora (
  CONSTRAINT operadora_com_nome EXPECT (nm_razao_social IS NOT NULL)
)
COMMENT 'Operadoras de plano de saúde. Chave: cd_operadora (registro ANS). Transitória: derivada do consolidado.'
AS
SELECT
  cd_operadora,
  max_by(nm_razao_social, competencia)       AS nm_razao_social,
  max_by(nr_cnpj, competencia)               AS nr_cnpj,
  max_by(modalidade_operadora, competencia)  AS modalidade_operadora,
  max(competencia)                           AS ultima_competencia_com_beneficiario
FROM silver_ans.icb_beneficiarios
GROUP BY cd_operadora;

CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.d_municipio (
  CONSTRAINT municipio_com_nome EXPECT (nm_municipio IS NOT NULL)
)
COMMENT 'Municípios de residência do beneficiário. Chave: cd_municipio (IBGE, 6 dígitos, sem dígito verificador).'
AS
SELECT
  cd_municipio,
  max_by(nm_municipio, competencia)  AS nm_municipio,
  max_by(sg_uf, competencia)         AS sg_uf
FROM silver_ans.icb_beneficiarios
GROUP BY cd_municipio;

-- Ressalva (09/12/2026): com cd_plano = -1 (plano não identificado) a mesma chave
-- (cd_operadora, '-1', tp_vigencia_plano) aparece com mais de uma segmentação na mesma
-- competência, e o max_by guarda só uma. Para esses planos, segmentação, contratação e
-- abrangência da dimensão não representam todas as linhas do fato. Ver a chave da silver.
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.d_plano
COMMENT 'Planos de saúde. Chave composta: cd_operadora, cd_plano, tp_vigencia_plano (conforme dicionário da ANS). Transitória.'
AS
SELECT
  cd_operadora,
  cd_plano,
  tp_vigencia_plano,
  CASE tp_vigencia_plano
    WHEN 'A' THEN 'Anterior à Lei 9.656/1998'
    WHEN 'P' THEN 'Posterior à Lei 9.656/1998 ou adaptado'
  END                                             AS de_vigencia_plano,
  max_by(de_contratacao_plano, competencia)       AS de_contratacao_plano,
  max_by(de_segmentacao_plano, competencia)       AS de_segmentacao_plano,
  max_by(de_abrg_geografica_plano, competencia)   AS de_abrg_geografica_plano,
  max_by(cobertura_assist_plan, competencia)      AS cobertura_assist_plan
FROM silver_ans.icb_beneficiarios
GROUP BY cd_operadora, cd_plano, tp_vigencia_plano;
