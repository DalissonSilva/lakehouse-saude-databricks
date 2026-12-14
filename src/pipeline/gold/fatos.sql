-- Fatos do domínio de carteira.

-- Fato de snapshot periódico no grão da origem: uma linha por competência e
-- combinação operadora × município × sexo × faixa etária × plano × vínculo.
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.f_beneficiarios_competencia (
  competencia               DATE      COMMENT 'Competência dos dados (ID_CMPT_MOVEL, AAAA-MM na origem), como primeiro dia do mês.',
  cd_operadora              STRING    COMMENT 'Código de registro da operadora de plano de saúde na ANS (Registro ANS).',
  cd_municipio              STRING    COMMENT 'Código IBGE do município de residência do beneficiário, sem o dígito verificador, informado pela operadora ao SIB/ANS.',
  cd_plano                  STRING    COMMENT 'Código do plano registrado ou cadastrado na ANS ao qual o beneficiário está vinculado. -1 = plano não identificado.',
  tp_vigencia_plano         STRING    COMMENT 'Início da vigência do plano para comercialização. A = anterior à Lei 9.656/1998, P = posterior à lei ou adaptado.',
  tp_sexo                   STRING    COMMENT 'Sexo do beneficiário informado pela operadora ao SIB/ANS. M = Masculino, F = Feminino.',
  de_faixa_etaria           STRING    COMMENT 'Faixa etária do beneficiário.',
  de_faixa_etaria_reaj      STRING    COMMENT 'Faixa etária do beneficiário usada no reajuste do plano, definida pela Lei 9.656 (contratos a partir de 02/01/1999).',
  tipo_vinculo              STRING    COMMENT 'Tipo de vínculo do beneficiário: Titular, Dependente ou Não informado.',
  qt_beneficiario_ativo     BIGINT    COMMENT 'Quantidade de beneficiários ativos na competência (estoque de vínculos, não pessoas distintas). Não somar entre competências.',
  qt_beneficiario_aderido   BIGINT    COMMENT 'Quantidade de beneficiários aderidos na competência (fluxo do mês).',
  qt_beneficiario_cancelado BIGINT    COMMENT 'Quantidade de beneficiários cancelados na competência (fluxo do mês).',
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
CREATE OR REFRESH MATERIALIZED VIEW gold_carteira.f_carteira_operadora_uf (
  competencia               DATE      COMMENT 'Competência dos dados (ID_CMPT_MOVEL, AAAA-MM na origem), como primeiro dia do mês.',
  cd_operadora              STRING    COMMENT 'Código de registro da operadora de plano de saúde na ANS (Registro ANS).',
  sg_uf                     STRING    COMMENT 'Sigla da UF de residência do beneficiário. EX = exterior, XX = não identificado.',
  qt_beneficiario_ativo     BIGINT    COMMENT 'Soma de ativos no grão da tabela (estoque). Não somar entre competências.',
  qt_beneficiario_aderido   BIGINT    COMMENT 'Soma de aderidos no grão da tabela (fluxo do mês).',
  qt_beneficiario_cancelado BIGINT    COMMENT 'Soma de cancelados no grão da tabela (fluxo do mês).',
  qt_linhas_origem          BIGINT    COMMENT 'Quantidade de linhas da silver agregadas nesta linha. Usada na reconciliação com a silver.'
)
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
  competencia               DATE      COMMENT 'Competência dos dados (ID_CMPT_MOVEL, AAAA-MM na origem), como primeiro dia do mês.',
  cd_operadora              STRING    COMMENT 'Código de registro da operadora de plano de saúde na ANS (Registro ANS).',
  sg_uf                     STRING    COMMENT 'Sigla da UF de residência do beneficiário. EX = exterior, XX = não identificado.',
  de_contratacao_plano      STRING    COMMENT 'Tipo de contratação do plano: individual ou familiar, coletivo empresarial, coletivo por adesão ou combinações desses.',
  cobertura_assist_plan     STRING    COMMENT 'Cobertura do plano: Médico-hospitalar (com ou sem cobertura odontológica) ou Exclusivamente odontológica. As duas carteiras não se somam.',
  qt_beneficiario_ativo     BIGINT    COMMENT 'Soma de ativos no grão da tabela (estoque). Não somar entre competências.',
  qt_beneficiario_aderido   BIGINT    COMMENT 'Soma de aderidos no grão da tabela (fluxo do mês).',
  qt_beneficiario_cancelado BIGINT    COMMENT 'Soma de cancelados no grão da tabela (fluxo do mês).',
  qt_linhas_origem          BIGINT    COMMENT 'Quantidade de linhas da silver agregadas nesta linha. Usada na reconciliação com a silver.',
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
  competencia               DATE      COMMENT 'Competência dos dados (ID_CMPT_MOVEL, AAAA-MM na origem), como primeiro dia do mês.',
  sg_uf                     STRING    COMMENT 'Sigla da UF de residência do beneficiário. EX = exterior, XX = não identificado.',
  tp_sexo                   STRING    COMMENT 'Sexo do beneficiário informado pela operadora ao SIB/ANS. M = Masculino, F = Feminino.',
  de_faixa_etaria           STRING    COMMENT 'Faixa etária do beneficiário.',
  de_contratacao_plano      STRING    COMMENT 'Tipo de contratação do plano: individual ou familiar, coletivo empresarial, coletivo por adesão ou combinações desses.',
  de_segmentacao_plano      STRING    COMMENT 'Segmentação assistencial do plano: ambulatorial, hospitalar com ou sem obstetrícia, odontológico, referência e combinações.',
  tipo_vinculo              STRING    COMMENT 'Tipo de vínculo do beneficiário: Titular, Dependente ou Não informado.',
  cobertura_assist_plan     STRING    COMMENT 'Cobertura do plano: Médico-hospitalar (com ou sem cobertura odontológica) ou Exclusivamente odontológica. As duas carteiras não se somam.',
  qt_beneficiario_ativo     BIGINT    COMMENT 'Soma de ativos no grão da tabela (estoque). Não somar entre competências.',
  qt_beneficiario_aderido   BIGINT    COMMENT 'Soma de aderidos no grão da tabela (fluxo do mês).',
  qt_beneficiario_cancelado BIGINT    COMMENT 'Soma de cancelados no grão da tabela (fluxo do mês).',
  qt_linhas_origem          BIGINT    COMMENT 'Quantidade de linhas da silver agregadas nesta linha. Usada na reconciliação com a silver.',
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
