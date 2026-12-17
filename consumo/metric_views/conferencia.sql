-- Conferência: as metric views têm de bater com a silver, por competência.
-- Deve retornar 0 linhas. Qualquer linha falha a aplicação (CD e execução local).
WITH mv_mercado AS (
  SELECT competencia, MEASURE(beneficiarios_ativos) AS ativos, MEASURE(linhas_origem) AS linhas
  FROM {{catalogo}}.consumo_carteira.mercado GROUP BY competencia
),
mv_perfil AS (
  SELECT competencia, MEASURE(beneficiarios_ativos) AS ativos, MEASURE(linhas_origem) AS linhas
  FROM {{catalogo}}.consumo_carteira.perfil GROUP BY competencia
),
silver AS (
  SELECT competencia, sum(qt_beneficiario_ativo) AS ativos, count(*) AS linhas
  FROM {{catalogo}}.silver_ans.icb_beneficiarios GROUP BY competencia
)
SELECT s.competencia, s.ativos, m.ativos AS ativos_mercado, p.ativos AS ativos_perfil,
       s.linhas, m.linhas AS linhas_mercado, p.linhas AS linhas_perfil
FROM silver s
LEFT JOIN mv_mercado m USING (competencia)
LEFT JOIN mv_perfil p  USING (competencia)
WHERE s.ativos IS DISTINCT FROM m.ativos OR s.ativos IS DISTINCT FROM p.ativos
   OR s.linhas IS DISTINCT FROM m.linhas OR s.linhas IS DISTINCT FROM p.linhas;
