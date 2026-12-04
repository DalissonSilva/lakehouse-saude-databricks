-- Conferência origem x destino, competência 202609, todas as UFs.
-- Todas as contagens abaixo devem ser IGUAIS. Se alguma não bater, não ajustar regra:
-- investigar a diferença.

WITH manifestos AS (
  SELECT sum(linhas) AS linhas
  FROM read_files('/Volumes/saude_dev/landing/ans/icb/competencia=202609/uf=*/versao=*/_manifest.json',
                  format => 'json', multiLine => true)
)
SELECT 'manifestos (origem)'         AS etapa, (SELECT linhas FROM manifestos) AS linhas
UNION ALL
SELECT 'bronze',  count(*) FROM saude_dev.bronze_ans.icb_beneficiarios WHERE dl_competencia = '202609'
UNION ALL
SELECT 'silver',  count(*) FROM saude_dev.silver_ans.icb_beneficiarios WHERE dl_competencia = '202609'
UNION ALL
SELECT 'gold detalhe', count(*) FROM saude_dev.gold_carteira.f_beneficiarios_competencia
                       WHERE competencia = DATE'2026-09-01'
UNION ALL
SELECT 'gold resumo (soma de linhas)', sum(qt_linhas_origem) FROM saude_dev.gold_carteira.f_carteira_operadora_uf
                       WHERE competencia = DATE'2026-09-01';

-- Unicidade da chave natural na silver: deve retornar 0
SELECT count(*) AS grupos_duplicados
FROM (
  SELECT competencia, cd_operadora, cd_municipio, tp_sexo, de_faixa_etaria,
         de_faixa_etaria_reaj, cd_plano, tp_vigencia_plano, tipo_vinculo
  FROM saude_dev.silver_ans.icb_beneficiarios
  GROUP BY ALL
  HAVING count(*) > 1
);
