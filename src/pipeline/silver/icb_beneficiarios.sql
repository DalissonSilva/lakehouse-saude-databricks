-- Silver do consolidado de beneficiários da ANS.
-- Espelho tratado da bronze: MESMO GRÃO, sem regra de negócio.
-- Tratamentos:
--   1. Só a versão vigente (maior dl_versao) de cada competência/UF.
--   2. Nomes em snake_case minúsculo.
--   3. trim em todo texto; vazio vira nulo, EXCETO nas colunas da chave natural
--      (vazio pode ser valor legítimo de chave e não pode virar nulo).
--   4. Tipagem explícita. Códigos ficam STRING: nr_cnpj tem zero à esquerda e
--      cd_plano de plano anterior à Lei 9.656 tem hífen ('040-0638').
--      Quantidades são BIGINT: inteiras e exatas (nada de ponto flutuante).
--   5. Sem current_timestamp() na seleção: manteria a MV fora do refresh incremental.
--
-- Comentários de coluna: dicionário da ANS (docs/dicionario_ans_pda024.md, versão de
-- 25/06/2024). Os tipos da lista de colunas têm de bater com a consulta abaixo.
--
-- Chave natural, 12 colunas (validada em 09/12/2026 em prd: 202105 a 202610,
-- 66 competências, 28 UFs, 0 duplicatas):
--   competencia, cd_operadora, cd_municipio, tp_sexo, de_faixa_etaria,
--   de_faixa_etaria_reaj, cd_plano, tp_vigencia_plano, tipo_vinculo,
--   de_contratacao_plano, de_abrg_geografica_plano, de_segmentacao_plano
-- Histórico: de 06/12 a 09/12 a chave tinha 11 colunas (sem de_segmentacao_plano),
-- validada só em 2026. No histórico completo, as 11 colunas repetem em 76 grupos
-- (152 linhas) de 39 competências (202105–202109 e 202205–202502). Todos com
-- cd_plano = -1 (plano não identificado), em 4 operadoras: 310361, 413267, 324299 e
-- 325082. Cada par difere só na segmentação (ex.: com e sem obstetrícia): sem plano
-- identificado, a segmentação deixa de ser atributo do plano e passa a distinguir linhas.
-- Mínima: retirar qualquer uma das 11 primeiras gera duplicata (teste em 202609; sem
-- tp_vigencia_plano são 40 colisões, sem cd_operadora 1.450); retirar a segmentação
-- gera os 76 grupos acima.
-- de_segmentacao_plano nunca vem nula nem vazia na origem (0 de 963.224.497 linhas da
-- bronze em 09/12/2026), por isso o nullif abaixo não altera nenhum valor da chave.
-- cobertura_assist_plan é atributo, não chave.

CREATE OR REFRESH MATERIALIZED VIEW silver_ans.icb_beneficiarios (
  competencia               DATE      COMMENT 'Competência dos dados (ID_CMPT_MOVEL, AAAA-MM na origem), como primeiro dia do mês.',
  cd_operadora              STRING    COMMENT 'Código de registro da operadora de plano de saúde na ANS (Registro ANS).',
  cd_municipio              STRING    COMMENT 'Código IBGE do município de residência do beneficiário, sem o dígito verificador, informado pela operadora ao SIB/ANS.',
  tp_sexo                   STRING    COMMENT 'Sexo do beneficiário informado pela operadora ao SIB/ANS. M = Masculino, F = Feminino.',
  de_faixa_etaria           STRING    COMMENT 'Faixa etária do beneficiário.',
  de_faixa_etaria_reaj      STRING    COMMENT 'Faixa etária do beneficiário usada no reajuste do plano, definida pela Lei 9.656 (contratos a partir de 02/01/1999).',
  cd_plano                  STRING    COMMENT 'Código do plano registrado ou cadastrado na ANS ao qual o beneficiário está vinculado. -1 = plano não identificado.',
  tp_vigencia_plano         STRING    COMMENT 'Início da vigência do plano para comercialização. A = anterior à Lei 9.656/1998, P = posterior à lei ou adaptado.',
  tipo_vinculo              STRING    COMMENT 'Tipo de vínculo do beneficiário: Titular, Dependente ou Não informado.',
  de_contratacao_plano      STRING    COMMENT 'Tipo de contratação do plano: individual ou familiar, coletivo empresarial, coletivo por adesão ou combinações desses.',
  de_abrg_geografica_plano  STRING    COMMENT 'Abrangência geográfica do plano: nacional, grupo de estados, estadual, grupo de municípios, municipal ou outras.',
  nm_razao_social           STRING    COMMENT 'Razão social da operadora.',
  nr_cnpj                   STRING    COMMENT 'CNPJ da operadora, 14 dígitos com zero à esquerda (texto, não número).',
  modalidade_operadora      STRING    COMMENT 'Modalidade da operadora pelo estatuto jurídico: administradora, cooperativa médica, cooperativa odontológica, autogestão, medicina de grupo, odontologia de grupo, filantropia, seguradora especializada em saúde, seguradora, administradora de benefícios.',
  sg_uf                     STRING    COMMENT 'Sigla da UF de residência do beneficiário. EX = exterior, XX = não identificado.',
  nm_municipio              STRING    COMMENT 'Nome do município de residência do beneficiário.',
  de_segmentacao_plano      STRING    COMMENT 'Segmentação assistencial do plano: ambulatorial, hospitalar com ou sem obstetrícia, odontológico, referência e combinações.',
  cobertura_assist_plan     STRING    COMMENT 'Cobertura do plano: Médico-hospitalar (com ou sem cobertura odontológica) ou Exclusivamente odontológica. As duas carteiras não se somam.',
  qt_beneficiario_ativo     BIGINT    COMMENT 'Quantidade de beneficiários ativos na competência (estoque de vínculos, não pessoas distintas). Não somar entre competências.',
  qt_beneficiario_aderido   BIGINT    COMMENT 'Quantidade de beneficiários aderidos na competência (fluxo do mês).',
  qt_beneficiario_cancelado BIGINT    COMMENT 'Quantidade de beneficiários cancelados na competência (fluxo do mês).',
  dt_carga                  DATE      COMMENT 'Data de carga da tabela na ANS (DT_CARGA, data e hora na origem).',
  dl_competencia            STRING    COMMENT 'Metadado de carga: competência AAAAMM lida do caminho do arquivo na landing.',
  dl_uf                     STRING    COMMENT 'Metadado de carga: UF lida do caminho do arquivo na landing.',
  dl_versao                 INT       COMMENT 'Metadado de carga: versão do arquivo na landing. A silver usa a maior versão de cada competência e UF.',
  dl_arquivo                STRING    COMMENT 'Metadado de carga: caminho completo do arquivo de origem na landing.',
  dl_carregado_em           TIMESTAMP COMMENT 'Metadado de carga: momento em que a linha entrou na bronze.',
  -- Sem competência não há como posicionar a linha: interrompe a atualização
  CONSTRAINT competencia_valida       EXPECT (competencia IS NOT NULL) ON VIOLATION FAIL UPDATE,
  -- Arquivo e caminho precisam concordar sobre a competência
  CONSTRAINT competencia_bate_caminho EXPECT (date_format(competencia, 'yyyyMM') = dl_competencia),
  CONSTRAINT operadora_informada      EXPECT (cd_operadora IS NOT NULL AND cd_operadora <> ''),
  CONSTRAINT sexo_no_dominio          EXPECT (tp_sexo IN ('M', 'F')),
  CONSTRAINT vigencia_no_dominio      EXPECT (tp_vigencia_plano IN ('A', 'P')),
  -- Plano posterior à lei é numérico; anterior segue outro formato
  CONSTRAINT plano_pos_lei_numerico   EXPECT (tp_vigencia_plano <> 'P' OR cd_plano RLIKE '^[0-9]+$'),
  CONSTRAINT cnpj_14_digitos          EXPECT (nr_cnpj RLIKE '^[0-9]{14}$'),
  CONSTRAINT quantidades_validas      EXPECT (qt_beneficiario_ativo >= 0
                                              AND qt_beneficiario_aderido >= 0
                                              AND qt_beneficiario_cancelado >= 0),
  -- Detecta texto lido com encoding errado ('Ã©', 'Ã³'...). 'Ã' seguido de letra
  -- comum ('SÃO', 'MARANHÃO') é português legítimo e não é pego.
  CONSTRAINT sem_mojibake             EXPECT (NOT concat_ws('|', nm_razao_social, nm_municipio,
                                                 de_segmentacao_plano, cobertura_assist_plan)
                                                 RLIKE 'Ã[\\x{80}-\\x{BF}]')
)
COMMENT 'Consolidado de beneficiários da ANS, versão vigente por competência/UF, tipado e limpo. Mesmo grão da bronze.'
AS
WITH versionada AS (
  SELECT
    *,
    max(dl_versao) OVER (PARTITION BY dl_competencia, dl_uf) AS dl_versao_vigente
  FROM bronze_ans.icb_beneficiarios
)
SELECT
  -- chave natural: só trim
  to_date(concat(trim(ID_CMPT_MOVEL), '-01'))           AS competencia,
  trim(CD_OPERADORA)                                    AS cd_operadora,
  trim(CD_MUNICIPIO)                                    AS cd_municipio,
  trim(TP_SEXO)                                         AS tp_sexo,
  trim(DE_FAIXA_ETARIA)                                 AS de_faixa_etaria,
  trim(DE_FAIXA_ETARIA_REAJ)                            AS de_faixa_etaria_reaj,
  trim(CD_PLANO)                                        AS cd_plano,
  trim(TP_VIGENCIA_PLANO)                               AS tp_vigencia_plano,
  trim(TIPO_VINCULO)                                    AS tipo_vinculo,
  trim(DE_CONTRATACAO_PLANO)                            AS de_contratacao_plano,
  trim(DE_ABRG_GEOGRAFICA_PLANO)                        AS de_abrg_geografica_plano,

  -- atributos: trim e vazio -> nulo
  nullif(trim(NM_RAZAO_SOCIAL), '')                     AS nm_razao_social,
  nullif(trim(NR_CNPJ), '')                             AS nr_cnpj,
  nullif(trim(MODALIDADE_OPERADORA), '')                AS modalidade_operadora,
  nullif(trim(SG_UF), '')                               AS sg_uf,
  nullif(trim(NM_MUNICIPIO), '')                        AS nm_municipio,
  nullif(trim(DE_SEGMENTACAO_PLANO), '')                AS de_segmentacao_plano,
  nullif(trim(COBERTURA_ASSIST_PLAN), '')               AS cobertura_assist_plan,

  -- medidas
  CAST(trim(QT_BENEFICIARIO_ATIVO)     AS BIGINT)       AS qt_beneficiario_ativo,
  CAST(trim(QT_BENEFICIARIO_ADERIDO)   AS BIGINT)       AS qt_beneficiario_aderido,
  CAST(trim(QT_BENEFICIARIO_CANCELADO) AS BIGINT)       AS qt_beneficiario_cancelado,
  to_date(trim(DT_CARGA))                               AS dt_carga,

  -- rastreabilidade até o arquivo de origem
  dl_competencia,
  dl_uf,
  dl_versao,
  dl_arquivo,
  dl_carregado_em
FROM versionada
WHERE dl_versao = dl_versao_vigente;
