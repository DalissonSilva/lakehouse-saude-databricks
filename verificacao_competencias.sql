-- INVESTIGAÇÃO MANUAL. A regra oficial roda no pipeline desde 15/12/2026, como
-- expectations com FAIL: stage.qualidade_reconciliacao_icb e stage.qualidade_chave_icb
-- (src/pipeline/qualidade/). Use este arquivo quando uma delas falhar: ele lê o
-- manifesto direto da landing e lista operadoras e planos de uma duplicata.
--
-- Conferência origem x destino, por competência, todas as UFs carregadas.
-- Em cada linha, todas as colunas de contagem devem ser IGUAIS e "confere" = true.
-- Se alguma não bater, não ajustar regra: investigar a diferença.
-- Considera só a última versão de cada competência/UF (a mesma regra da silver).
-- Ambiente: troque só o DEFAULT de catalogo (saude_dev ou saude_prd). A competência
-- inicial segue a variável do bundle no ambiente: dev 202601, prd 202105.

DECLARE OR REPLACE VARIABLE catalogo STRING DEFAULT 'saude_dev';
DECLARE OR REPLACE VARIABLE competencia_inicial STRING;
SET VAR competencia_inicial = CASE catalogo WHEN 'saude_prd' THEN '202105' ELSE '202601' END;

WITH manifestos AS (
  -- CAST: o caminho competencia=AAAAMM também vira coluna de partição, possivelmente numérica
  SELECT CAST(competencia AS STRING) AS competencia, CAST(uf AS STRING) AS uf,
         CAST(versao AS INT) AS versao, CAST(linhas AS BIGINT) AS linhas,
         max(CAST(versao AS INT)) OVER (PARTITION BY competencia, uf) AS versao_vigente
  FROM read_files(concat('/Volumes/', catalogo, '/landing/ans/icb/competencia=*/uf=*/versao=*/manifesto.json'),
                  format => 'json', multiLine => true)
  WHERE CAST(competencia AS STRING) >= competencia_inicial
),
origem AS (
  SELECT competencia, count(*) AS ufs, sum(linhas) AS linhas
  FROM manifestos WHERE versao = versao_vigente
  GROUP BY competencia
),
bronze_vigente AS (
  SELECT dl_competencia AS competencia, count(*) AS linhas
  FROM (SELECT dl_competencia, dl_versao,
               max(dl_versao) OVER (PARTITION BY dl_competencia, dl_uf) AS v
        FROM IDENTIFIER(catalogo || '.bronze_ans.icb_beneficiarios'))
  WHERE dl_versao = v
  GROUP BY dl_competencia
),
silver AS (
  SELECT dl_competencia AS competencia, count(*) AS linhas
  FROM IDENTIFIER(catalogo || '.silver_ans.icb_beneficiarios') GROUP BY dl_competencia
),
gold_detalhe AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, count(*) AS linhas
  FROM IDENTIFIER(catalogo || '.gold_carteira.f_beneficiarios_competencia') GROUP BY 1
),
gold_resumo AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, sum(qt_linhas_origem) AS linhas
  FROM IDENTIFIER(catalogo || '.gold_carteira.f_carteira_operadora_uf') GROUP BY 1
),
gold_mercado AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, sum(qt_linhas_origem) AS linhas
  FROM IDENTIFIER(catalogo || '.gold_carteira.f_mercado_operadora_uf') GROUP BY 1
),
gold_perfil AS (
  SELECT date_format(competencia, 'yyyyMM') AS competencia, sum(qt_linhas_origem) AS linhas
  FROM IDENTIFIER(catalogo || '.gold_carteira.f_perfil_uf') GROUP BY 1
)
SELECT o.competencia,
       o.ufs,
       o.linhas  AS origem,
       b.linhas  AS bronze,
       s.linhas  AS silver,
       gd.linhas AS gold_detalhe,
       gr.linhas AS gold_resumo,
       gm.linhas AS gold_mercado,
       gp.linhas AS gold_perfil,
       (o.linhas = b.linhas AND b.linhas = s.linhas
        AND s.linhas = gd.linhas AND gd.linhas = gr.linhas
        AND gr.linhas = gm.linhas AND gm.linhas = gp.linhas) AS confere
FROM origem o
LEFT JOIN bronze_vigente b USING (competencia)
LEFT JOIN silver s         USING (competencia)
LEFT JOIN gold_detalhe gd  USING (competencia)
LEFT JOIN gold_resumo gr   USING (competencia)
LEFT JOIN gold_mercado gm  USING (competencia)
LEFT JOIN gold_perfil gp   USING (competencia)
ORDER BY o.competencia;

-- Unicidade da chave natural da silver, 12 colunas (validada em 09/12/2026 em prd,
-- 202105–202610): deve retornar 0 linhas.
-- Se retornar, NÃO mudar a chave sozinho: investigar a duplicata.
SELECT competencia, count(*) AS grupos_duplicados, sum(n) AS linhas_envolvidas,
       collect_set(cd_operadora) AS operadoras, collect_set(cd_plano) AS planos
FROM (
  SELECT competencia, cd_operadora, cd_municipio, tp_sexo, de_faixa_etaria,
         de_faixa_etaria_reaj, cd_plano, tp_vigencia_plano, tipo_vinculo,
         de_contratacao_plano, de_abrg_geografica_plano, de_segmentacao_plano,
         count(*) AS n
  FROM IDENTIFIER(catalogo || '.silver_ans.icb_beneficiarios')
  GROUP BY ALL
  HAVING count(*) > 1
)
GROUP BY competencia
ORDER BY competencia;
