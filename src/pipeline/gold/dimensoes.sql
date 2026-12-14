-- Dimensões do domínio de carteira.
-- TRANSITÓRIO: nesta primeira entrega as dimensões são derivadas do próprio fato.
-- Serão substituídas pelos cadastros oficiais da ANS (operadoras ativas ∪ canceladas;
-- características dos produtos), que são as chaves estrangeiras indicadas no dicionário.
-- Atributo que varia entre competências: vale o da competência mais recente (max_by).

CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.d_operadora (
  cd_operadora                        STRING    COMMENT 'Código de registro da operadora de plano de saúde na ANS (Registro ANS).',
  nm_razao_social                     STRING    COMMENT 'Razão social da operadora na competência mais recente.',
  nr_cnpj                             STRING    COMMENT 'CNPJ da operadora na competência mais recente, 14 dígitos com zero à esquerda.',
  modalidade_operadora                STRING    COMMENT 'Modalidade da operadora na competência mais recente.',
  ultima_competencia_com_beneficiario DATE      COMMENT 'Última competência em que a operadora aparece no consolidado.',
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
  cd_municipio STRING    COMMENT 'Código IBGE do município de residência do beneficiário, sem o dígito verificador, informado pela operadora ao SIB/ANS.',
  nm_municipio STRING    COMMENT 'Nome do município na competência mais recente.',
  sg_uf        STRING    COMMENT 'UF do município na competência mais recente.',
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
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.d_plano (
  cd_operadora             STRING    COMMENT 'Código de registro da operadora de plano de saúde na ANS (Registro ANS).',
  cd_plano                 STRING    COMMENT 'Código do plano registrado ou cadastrado na ANS ao qual o beneficiário está vinculado. -1 = plano não identificado.',
  tp_vigencia_plano        STRING    COMMENT 'Início da vigência do plano para comercialização. A = anterior à Lei 9.656/1998, P = posterior à lei ou adaptado.',
  de_vigencia_plano        STRING    COMMENT 'Descrição de tp_vigencia_plano: anterior à Lei 9.656/1998 ou posterior/adaptado.',
  de_contratacao_plano     STRING    COMMENT 'Tipo de contratação do plano na competência mais recente.',
  de_segmentacao_plano     STRING    COMMENT 'Segmentação assistencial do plano na competência mais recente. Com cd_plano = -1 representa só uma das segmentações.',
  de_abrg_geografica_plano STRING    COMMENT 'Abrangência geográfica do plano na competência mais recente.',
  cobertura_assist_plan    STRING    COMMENT 'Cobertura do plano na competência mais recente: Médico-hospitalar ou Exclusivamente odontológica.'
)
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
