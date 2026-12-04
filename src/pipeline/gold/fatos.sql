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
