-- =====================================================================
-- Camada de consumo: metric views da carteira de beneficiários
-- =====================================================================
-- Definem UMA VEZ medidas e dimensões do domínio, para dashboard, Genie e SQL.
-- Não guardam dados: são computadas na consulta, sobre os fatos agregados da gold.
-- Por isso ficam fora do pipeline e não precisam de refresh.
--
--   mercado  -> gold_carteira.f_mercado_operadora_uf + d_operadora
--   perfil   -> gold_carteira.f_perfil_uf
--
-- Desenho: documento "Indicadores e dashboard da carteira de beneficiários".
--
-- cobertura: o consolidado da ANS mistura planos médico-hospitalares e odontológicos.
-- Indicadores de mercado (participação, top 10, HHI) só fazem sentido DENTRO de uma
-- cobertura. O dashboard filtra médico-hospitalar por padrão. Depende da coluna
-- cobertura_assist_plan nos fatos da gold (aplicar depois do pipeline que a criou).
--
-- Aplicação: manual, fora do bundle (como o bootstrap), depois do pipeline ter criado
-- os fatos. CREATE OR REPLACE: rodar de novo só redefine as views.
--
-- As duas seções (dev e prd) são IGUAIS, exceto o catálogo. Ele vai por extenso de
-- propósito: nome relativo dependeria do catálogo de quem consulta. Ao mudar uma
-- métrica, mude nas duas.
--
-- Consulta: medidas sempre com MEASURE(), dimensões no GROUP BY.
--   SELECT competencia, regiao, MEASURE(beneficiarios_ativos)
--   FROM saude_prd.consumo_carteira.mercado
--   GROUP BY ALL ORDER BY ALL;
-- =====================================================================


-- ---------------------------------------------------------------------
-- Ambiente: dev
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW saude_dev.consumo_carteira.mercado
WITH METRICS
LANGUAGE YAML
COMMENT 'Mercado de planos de saúde por competência, UF, operadora e tipo de contratação (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 0.1
# Indicadores 1 a 12 do documento de indicadores (páginas Visão geral, Mercado e Concentração).
source: saude_dev.gold_carteira.f_mercado_operadora_uf

joins:
  # Nome do join diferente de qualquer dimensão: com o mesmo nome, "operadora.x" seria lido
  # como campo de struct da dimensão "operadora" (erro INVALID_EXTRACT_BASE_FIELD_TYPE).
  - name: d_operadora
    source: saude_dev.gold_carteira.d_operadora
    on: source.cd_operadora = d_operadora.cd_operadora

dimensions:
  - name: competencia
    expr: competencia
  - name: ano
    expr: year(competencia)
  - name: uf
    expr: sg_uf
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
  - name: cd_operadora
    expr: cd_operadora
  - name: operadora
    expr: d_operadora.nm_razao_social
  - name: modalidade
    expr: d_operadora.modalidade_operadora
  - name: contratacao
    expr: de_contratacao_plano
  - name: cobertura
    expr: cobertura_assist_plan
  # Coletivo empresarial, coletivo por adesão e individual ou familiar somam ~99,97% dos
  # ativos. Combinações e variantes "com/sem patrocínio" vão para Outros.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"

measures:
  # ESTOQUE (semiaditivo): soma entre UFs, operadoras e perfis, NUNCA entre competências.
  # Use sempre com competencia como dimensão ou com filtro de uma competência.
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
  # Fluxo do mês (A VALIDAR no dicionário da ANS): somável também no tempo.
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
  - name: operadoras_com_beneficiario
    expr: COUNT(DISTINCT CASE WHEN qt_beneficiario_ativo > 0 THEN cd_operadora END)
  # Rastreabilidade: linhas da silver por trás do número (bate com a reconciliação).
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
# Variações, participação, top 10 e HHI: calculados no dashboard (dependem de comparar
# competências ou ranquear operadoras).
$$;

CREATE OR REPLACE VIEW saude_dev.consumo_carteira.perfil
WITH METRICS
LANGUAGE YAML
COMMENT 'Perfil da carteira por competência, UF, sexo, faixa etária, contratação, segmentação e vínculo (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 0.1
# Indicadores 1, 12, 13 e 14 do documento de indicadores (página Perfil).
source: saude_dev.gold_carteira.f_perfil_uf

dimensions:
  - name: competencia
    expr: competencia
  - name: ano
    expr: year(competencia)
  - name: uf
    expr: sg_uf
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
  - name: sexo
    expr: tp_sexo
  - name: faixa_etaria
    expr: de_faixa_etaria
  # Ordem numérica das faixas da ANS ("Menos de 1 ano" = 0, "80 anos ou mais" = 80,
  # "Informada Incorreta" = 999): a ordem alfabética põe "5 a 9" depois de "45 a 49".
  - name: faixa_ordem
    expr: "CASE
             WHEN de_faixa_etaria LIKE 'Menos%' THEN 0
             WHEN de_faixa_etaria RLIKE '^[0-9]' THEN CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT)
             ELSE 999
           END"
  - name: faixa_60_mais
    expr: "CASE
             WHEN de_faixa_etaria RLIKE '^[0-9]'
                  AND CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT) >= 60 THEN 'Sim'
             WHEN de_faixa_etaria LIKE 'Informada%' THEN 'Não informada'
             ELSE 'Não'
           END"
  - name: contratacao
    expr: de_contratacao_plano
  - name: segmentacao
    expr: de_segmentacao_plano
  - name: vinculo
    expr: tipo_vinculo
  - name: cobertura
    expr: cobertura_assist_plan
  # Coletivo empresarial, coletivo por adesão e individual ou familiar somam ~99,97% dos
  # ativos. Combinações e variantes "com/sem patrocínio" vão para Outros.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"

measures:
  # ESTOQUE (semiaditivo): soma entre UFs, operadoras e perfis, NUNCA entre competências.
  # Use sempre com competencia como dimensão ou com filtro de uma competência.
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
  # Fluxo do mês (A VALIDAR no dicionário da ANS): somável também no tempo.
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
$$;


-- ---------------------------------------------------------------------
-- Ambiente: prd
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW saude_prd.consumo_carteira.mercado
WITH METRICS
LANGUAGE YAML
COMMENT 'Mercado de planos de saúde por competência, UF, operadora e tipo de contratação (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 0.1
# Indicadores 1 a 12 do documento de indicadores (páginas Visão geral, Mercado e Concentração).
source: saude_prd.gold_carteira.f_mercado_operadora_uf

joins:
  # Nome do join diferente de qualquer dimensão: com o mesmo nome, "operadora.x" seria lido
  # como campo de struct da dimensão "operadora" (erro INVALID_EXTRACT_BASE_FIELD_TYPE).
  - name: d_operadora
    source: saude_prd.gold_carteira.d_operadora
    on: source.cd_operadora = d_operadora.cd_operadora

dimensions:
  - name: competencia
    expr: competencia
  - name: ano
    expr: year(competencia)
  - name: uf
    expr: sg_uf
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
  - name: cd_operadora
    expr: cd_operadora
  - name: operadora
    expr: d_operadora.nm_razao_social
  - name: modalidade
    expr: d_operadora.modalidade_operadora
  - name: contratacao
    expr: de_contratacao_plano
  - name: cobertura
    expr: cobertura_assist_plan
  # Coletivo empresarial, coletivo por adesão e individual ou familiar somam ~99,97% dos
  # ativos. Combinações e variantes "com/sem patrocínio" vão para Outros.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"

measures:
  # ESTOQUE (semiaditivo): soma entre UFs, operadoras e perfis, NUNCA entre competências.
  # Use sempre com competencia como dimensão ou com filtro de uma competência.
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
  # Fluxo do mês (A VALIDAR no dicionário da ANS): somável também no tempo.
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
  - name: operadoras_com_beneficiario
    expr: COUNT(DISTINCT CASE WHEN qt_beneficiario_ativo > 0 THEN cd_operadora END)
  # Rastreabilidade: linhas da silver por trás do número (bate com a reconciliação).
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
# Variações, participação, top 10 e HHI: calculados no dashboard (dependem de comparar
# competências ou ranquear operadoras).
$$;

CREATE OR REPLACE VIEW saude_prd.consumo_carteira.perfil
WITH METRICS
LANGUAGE YAML
COMMENT 'Perfil da carteira por competência, UF, sexo, faixa etária, contratação, segmentação e vínculo (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 0.1
# Indicadores 1, 12, 13 e 14 do documento de indicadores (página Perfil).
source: saude_prd.gold_carteira.f_perfil_uf

dimensions:
  - name: competencia
    expr: competencia
  - name: ano
    expr: year(competencia)
  - name: uf
    expr: sg_uf
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
  - name: sexo
    expr: tp_sexo
  - name: faixa_etaria
    expr: de_faixa_etaria
  # Ordem numérica das faixas da ANS ("Menos de 1 ano" = 0, "80 anos ou mais" = 80,
  # "Informada Incorreta" = 999): a ordem alfabética põe "5 a 9" depois de "45 a 49".
  - name: faixa_ordem
    expr: "CASE
             WHEN de_faixa_etaria LIKE 'Menos%' THEN 0
             WHEN de_faixa_etaria RLIKE '^[0-9]' THEN CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT)
             ELSE 999
           END"
  - name: faixa_60_mais
    expr: "CASE
             WHEN de_faixa_etaria RLIKE '^[0-9]'
                  AND CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT) >= 60 THEN 'Sim'
             WHEN de_faixa_etaria LIKE 'Informada%' THEN 'Não informada'
             ELSE 'Não'
           END"
  - name: contratacao
    expr: de_contratacao_plano
  - name: segmentacao
    expr: de_segmentacao_plano
  - name: vinculo
    expr: tipo_vinculo
  - name: cobertura
    expr: cobertura_assist_plan
  # Coletivo empresarial, coletivo por adesão e individual ou familiar somam ~99,97% dos
  # ativos. Combinações e variantes "com/sem patrocínio" vão para Outros.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"

measures:
  # ESTOQUE (semiaditivo): soma entre UFs, operadoras e perfis, NUNCA entre competências.
  # Use sempre com competencia como dimensão ou com filtro de uma competência.
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
  # Fluxo do mês (A VALIDAR no dicionário da ANS): somável também no tempo.
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
$$;


-- ---------------------------------------------------------------------
-- Conferência (troque saude_dev pelo catálogo nas 3 referências): as metric views têm
-- de bater com a silver. Deve retornar 0 linhas.
-- ---------------------------------------------------------------------
WITH mv_mercado AS (
  SELECT competencia, MEASURE(beneficiarios_ativos) AS ativos, MEASURE(linhas_origem) AS linhas
  FROM saude_dev.consumo_carteira.mercado GROUP BY competencia
),
mv_perfil AS (
  SELECT competencia, MEASURE(beneficiarios_ativos) AS ativos, MEASURE(linhas_origem) AS linhas
  FROM saude_dev.consumo_carteira.perfil GROUP BY competencia
),
silver AS (
  SELECT competencia, sum(qt_beneficiario_ativo) AS ativos, count(*) AS linhas
  FROM saude_dev.silver_ans.icb_beneficiarios GROUP BY competencia
)
SELECT s.competencia, s.ativos, m.ativos AS ativos_mercado, p.ativos AS ativos_perfil,
       s.linhas, m.linhas AS linhas_mercado, p.linhas AS linhas_perfil
FROM silver s
LEFT JOIN mv_mercado m USING (competencia)
LEFT JOIN mv_perfil p  USING (competencia)
WHERE s.ativos IS DISTINCT FROM m.ativos OR s.ativos IS DISTINCT FROM p.ativos
   OR s.linhas IS DISTINCT FROM m.linhas OR s.linhas IS DISTINCT FROM p.linhas;
