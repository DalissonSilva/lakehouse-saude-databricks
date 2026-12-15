-- Unicidade da chave natural da silver (tarefa 1.4), como expectation.
-- Substitui a segunda consulta do verificacao_competencias.sql.
--
-- Uma linha por competência: linhas da silver e combinações distintas das 12 colunas
-- da chave. Precisam ser iguais: senão o update FALHA.
-- Ação FAIL (decisão de 15/12/2026): chave duplicada quebra o grão de tudo a jusante.
-- Se falhar, NÃO mudar a chave sozinho: investigar a duplicata (a consulta manual
-- do verificacao_competencias.sql lista operadoras e planos envolvidos).
--
-- count(DISTINCT struct(...)) e não count(DISTINCT col1, col2, ...): a forma com
-- várias colunas ignora linhas com qualquer coluna nula; o struct conta todas.
--
-- Um só nível de agregação de propósito. A primeira versão (agrupar pela chave e
-- depois por competência) fazia o planejamento falhar em toda execução
-- ("Planning failed ... fallback to CompleteRecompute", dev, 15/12/2026): recalculava
-- a silver inteira mesmo sem dado novo.
--
-- A falha marca o update como falho. Tabelas que já tinham sido atualizadas no mesmo
-- update não voltam atrás: esta é uma verificação que para o pipeline e avisa, não uma
-- barreira na frente da gold.

CREATE OR REFRESH MATERIALIZED VIEW stage.qualidade_chave_icb (
  competencia         DATE   COMMENT 'Competência dos dados, como primeiro dia do mês.',
  linhas              BIGINT COMMENT 'Linhas da silver na competência.',
  chaves              BIGINT COMMENT 'Combinações distintas das 12 colunas da chave natural.',
  linhas_excedentes   BIGINT COMMENT 'linhas - chaves: linhas a mais por chave repetida. Precisa ser 0.',
  CONSTRAINT chave_natural_unica EXPECT (linhas = chaves) ON VIOLATION FAIL UPDATE
)
COMMENT 'Unicidade da chave natural de 12 colunas da silver do consolidado de beneficiários, por competência.'
AS
SELECT
  competencia,
  count(*)                                              AS linhas,
  count(DISTINCT struct(competencia, cd_operadora, cd_municipio, tp_sexo,
                        de_faixa_etaria, de_faixa_etaria_reaj, cd_plano,
                        tp_vigencia_plano, tipo_vinculo, de_contratacao_plano,
                        de_abrg_geografica_plano, de_segmentacao_plano)) AS chaves,
  count(*) - count(DISTINCT struct(competencia, cd_operadora, cd_municipio, tp_sexo,
                        de_faixa_etaria, de_faixa_etaria_reaj, cd_plano,
                        tp_vigencia_plano, tipo_vinculo, de_contratacao_plano,
                        de_abrg_geografica_plano, de_segmentacao_plano)) AS linhas_excedentes
FROM silver_ans.icb_beneficiarios
GROUP BY competencia;
