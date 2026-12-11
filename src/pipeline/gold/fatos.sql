-- Fatos do domínio de carteira.

-- Fato de snapshot periódico no grão da origem: uma linha por competência e
-- combinação operadora × município × sexo × faixa etária × plano × vínculo.
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.f_beneficiarios_competencia (
  CONSTRAINT ativos_nao_negativos EXPECT (qt_beneficiario_ativo >= 0)
)
COMMENT 'Beneficiários por competência no grão da ANS. Chaves para d_operadora, d_municipio e d_plano.'
AS
SELECT
  competencia,
  cd_operadora,                       -- -> d_operadora
  cd_municipio,                       -- -> d_municipio
  cd_plano,                           -- -> d_plano (com cd_operadora e tp_vigencia_plano)
  tp_vigencia_plano,
  tp_sexo,                            -- atributos de baixa cardinalidade mantidos no fato
  de_faixa_etaria,
  de_faixa_etaria_reaj,
  tipo_vinculo,
  qt_beneficiario_ativo,
  qt_beneficiario_aderido,
  qt_beneficiario_cancelado
FROM silver_ans.icb_beneficiarios;

-- Fato resumo com GRÃO FIXO: competência × operadora × UF.
-- Pensado para o app e para o dashboard: evita somar o fato detalhado a cada consulta
-- e elimina contagem dobrada por agregação em grão errado.
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.f_carteira_operadora_uf
COMMENT 'Resumo mensal por operadora e UF: ativos, aderidos e cancelados. Grão fixo: competencia, cd_operadora, sg_uf.'
AS
SELECT
  competencia,
  cd_operadora,
  sg_uf,
  sum(qt_beneficiario_ativo)      AS qt_beneficiario_ativo,
  sum(qt_beneficiario_aderido)    AS qt_beneficiario_aderido,
  sum(qt_beneficiario_cancelado)  AS qt_beneficiario_cancelado,
  count(*)                        AS qt_linhas_origem
FROM silver_ans.icb_beneficiarios
GROUP BY competencia, cd_operadora, sg_uf;

-- Fatos agregados do dashboard (10/12/2026, documento "Indicadores e dashboard da
-- carteira de beneficiários"). Grão escolhido pelas perguntas de cada página e
-- medido em prd na 202610 (projeção para 66 competências entre parênteses).
-- Aderidos e cancelados: somados como movimentação do mês, A VALIDAR no dicionário
-- da ANS antes de publicar indicadores de fluxo.
-- cobertura_assist_plan (11/12/2026): o consolidado traz planos médico-hospitalares e
-- odontológicos juntos. Sem ela no grão, ativos somariam vínculos dos dois mercados e
-- participação, top 10 e HHI comparariam operadoras de mercados diferentes. Com ela o
-- volume chega no máximo ao dobro (202610: 10,4 mi linhas médico + 5,4 mi odonto na silver).

-- Mercado e operadoras: competência × operadora × UF × contratação × cobertura
-- (sem cobertura: 20.644 linhas/mês, ~1,4 mi; com ela, até o dobro). Páginas 1 a 3.
-- Substituirá f_carteira_operadora_uf, que fica até o dashboard estar de pé.
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.f_mercado_operadora_uf (
  CONSTRAINT ativos_nao_negativos EXPECT (qt_beneficiario_ativo >= 0)
)
COMMENT 'Mercado mensal por operadora, UF, tipo de contratação e cobertura (médico-hospitalar ou odontológica): ativos, aderidos e cancelados. Grão fixo: competencia, cd_operadora, sg_uf, de_contratacao_plano, cobertura_assist_plan.'
AS
SELECT
  competencia,
  cd_operadora,
  sg_uf,
  de_contratacao_plano,
  cobertura_assist_plan,
  sum(qt_beneficiario_ativo)      AS qt_beneficiario_ativo,
  sum(qt_beneficiario_aderido)    AS qt_beneficiario_aderido,
  sum(qt_beneficiario_cancelado)  AS qt_beneficiario_cancelado,
  count(*)                        AS qt_linhas_origem
FROM silver_ans.icb_beneficiarios
GROUP BY competencia, cd_operadora, sg_uf, de_contratacao_plano, cobertura_assist_plan;

-- Perfil da carteira, sem operadora, com cobertura (sem cobertura: 44.556 linhas/mês,
-- ~2,9 mi; com ela, até o dobro). Página 4.
-- Perfil POR operadora daria 13,4 mi de linhas: fica de fora até uma pergunta pedir.
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.f_perfil_uf (
  CONSTRAINT ativos_nao_negativos EXPECT (qt_beneficiario_ativo >= 0)
)
COMMENT 'Perfil mensal da carteira por UF: sexo, faixa etária, contratação, segmentação, vínculo e cobertura. Grão fixo: competencia, sg_uf, tp_sexo, de_faixa_etaria, de_contratacao_plano, de_segmentacao_plano, tipo_vinculo, cobertura_assist_plan.'
AS
SELECT
  competencia,
  sg_uf,
  tp_sexo,
  de_faixa_etaria,
  de_contratacao_plano,
  de_segmentacao_plano,
  tipo_vinculo,
  cobertura_assist_plan,
  sum(qt_beneficiario_ativo)      AS qt_beneficiario_ativo,
  sum(qt_beneficiario_aderido)    AS qt_beneficiario_aderido,
  sum(qt_beneficiario_cancelado)  AS qt_beneficiario_cancelado,
  count(*)                        AS qt_linhas_origem
FROM silver_ans.icb_beneficiarios
GROUP BY competencia, sg_uf, tp_sexo, de_faixa_etaria, de_contratacao_plano,
         de_segmentacao_plano, tipo_vinculo, cobertura_assist_plan;
