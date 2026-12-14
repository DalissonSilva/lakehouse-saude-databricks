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
-- Documentação (YAML 1.1): cada dimensão e medida tem display_name, comment, synonyms e,
-- nas medidas, format. É o que o dashboard, o Genie e o Catalog Explorer exibem. Na 1.1 os
-- comentários com # dentro do YAML são descartados ao salvar: toda regra que importa fica
-- em comment. Requer Databricks Runtime 17.3 ou superior (SQL warehouse serverless atende).
--
-- Governança: a regra de cada medida pertence ao owner da metric view no Unity Catalog. Só
-- o owner (ou quem tem MANAGE) recria a view. Mudança passa por PR com aprovação do owner
-- (CODEOWNERS). No Free o owner é quem cria. No corporativo, transferir para o grupo da área:
--   ALTER VIEW saude_prd.consumo_carteira.mercado OWNER TO `grp_owner_carteira`;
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
version: 1.1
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
    display_name: Competência
    comment: Mês de referência da ANS (primeiro dia do mês). Ativos são a foto desse mês.
    synonyms: ['mês', 'mês de referência', 'período']
  - name: ano
    expr: year(competencia)
    display_name: Ano
    comment: Ano da competência. Para ativos, filtrar uma competência do ano, nunca somar os meses.
  - name: uf
    expr: sg_uf
    display_name: UF
    comment: UF de residência do beneficiário. XX = não identificada pela ANS.
    synonyms: ['estado', 'unidade federativa']
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
    display_name: Região
    comment: Região geográfica derivada da UF (IBGE). XX vira Não identificada.
  - name: cd_operadora
    expr: cd_operadora
    display_name: Registro ANS
    comment: Registro da operadora na ANS.
    synonyms: ['registro ANS', 'código da operadora']
  - name: operadora
    expr: d_operadora.nm_razao_social
    display_name: Operadora
    comment: Razão social da operadora. Grupos econômicos (ex. Hapvida e NotreDame Intermédica) aparecem com registros separados.
    synonyms: ['operadora de saúde', 'plano', 'empresa']
  - name: modalidade
    expr: d_operadora.modalidade_operadora
    display_name: Modalidade
    comment: Modalidade da operadora (cooperativa médica, medicina de grupo, seguradora, odontologia de grupo etc.).
  - name: contratacao
    expr: de_contratacao_plano
    display_name: Tipo de contratação
    comment: Tipo de contratação do plano como publicado pela ANS.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"
    display_name: Grupo de contratação
    comment: Coletivo empresarial, coletivo por adesão e individual ou familiar somam cerca de 99,97% dos ativos. Combinações e variantes com ou sem patrocínio vão para Outros.
    synonyms: ['contratação', 'tipo de plano']
  - name: cobertura
    expr: cobertura_assist_plan
    display_name: Cobertura
    comment: Médico-hospitalar ou odontológico. As duas carteiras não se somam, porque o mesmo beneficiário pode ter os dois planos. Filtrar sempre uma cobertura.
    synonyms: ['tipo de cobertura', 'médico ou odonto', 'assistência']

measures:
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
    display_name: Beneficiários ativos
    comment: Estoque de vínculos ativos no mês (não são pessoas distintas). Soma entre UFs, operadoras e perfis, nunca entre competências.
    synonyms: ['ativos', 'carteira', 'vidas', 'beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
    display_name: Beneficiários aderidos
    comment: Entradas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['adesões', 'entradas', 'novos beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
    display_name: Beneficiários cancelados
    comment: Saídas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['cancelamentos', 'saídas']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
    display_name: Saldo de movimentação
    comment: Aderidos menos cancelados no mês. Pode diferir da variação de ativos por ajustes cadastrais da ANS.
    synonyms: ['saldo', 'saldo líquido']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: operadoras_com_beneficiario
    expr: COUNT(DISTINCT CASE WHEN qt_beneficiario_ativo > 0 THEN cd_operadora END)
    display_name: Operadoras com beneficiário
    comment: Operadoras com pelo menos um ativo no recorte. Não somar entre recortes, porque é contagem distinta.
    synonyms: ['operadoras', 'quantidade de operadoras']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
    display_name: Linhas de origem
    comment: Linhas da silver por trás do número. Usada na reconciliação com a silver, não é indicador de negócio.
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
$$;

CREATE OR REPLACE VIEW saude_dev.consumo_carteira.perfil
WITH METRICS
LANGUAGE YAML
COMMENT 'Perfil da carteira por competência, UF, sexo, faixa etária, contratação, segmentação e vínculo (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 1.1
source: saude_dev.gold_carteira.f_perfil_uf

dimensions:
  - name: competencia
    expr: competencia
    display_name: Competência
    comment: Mês de referência da ANS (primeiro dia do mês). Ativos são a foto desse mês.
    synonyms: ['mês', 'mês de referência', 'período']
  - name: ano
    expr: year(competencia)
    display_name: Ano
    comment: Ano da competência. Para ativos, filtrar uma competência do ano, nunca somar os meses.
  - name: uf
    expr: sg_uf
    display_name: UF
    comment: UF de residência do beneficiário. XX = não identificada pela ANS.
    synonyms: ['estado', 'unidade federativa']
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
    display_name: Região
    comment: Região geográfica derivada da UF (IBGE). XX vira Não identificada.
  - name: sexo
    expr: tp_sexo
    display_name: Sexo
    comment: Sexo do beneficiário como publicado pela ANS.
    synonyms: ['gênero']
  - name: faixa_etaria
    expr: de_faixa_etaria
    display_name: Faixa etária
    comment: Faixa etária da ANS. Ordenar por faixa_ordem, nunca alfabeticamente.
    synonyms: ['idade', 'faixa de idade']
  - name: faixa_ordem
    expr: "CASE
             WHEN de_faixa_etaria LIKE 'Menos%' THEN 0
             WHEN de_faixa_etaria RLIKE '^[0-9]' THEN CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT)
             ELSE 999
           END"
    display_name: Ordem da faixa etária
    comment: Idade inicial da faixa (Menos de 1 ano = 0, Informada incorreta = 999). Serve para ordenar a pirâmide.
  - name: faixa_60_mais
    expr: "CASE
             WHEN de_faixa_etaria RLIKE '^[0-9]'
                  AND CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT) >= 60 THEN 'Sim'
             WHEN de_faixa_etaria LIKE 'Informada%' THEN 'Não informada'
             ELSE 'Não'
           END"
    display_name: 60 anos ou mais
    comment: Sim para faixas a partir de 60 anos. Base do indicador de envelhecimento da carteira.
    synonyms: ['idosos', 'terceira idade']
  - name: contratacao
    expr: de_contratacao_plano
    display_name: Tipo de contratação
    comment: Tipo de contratação do plano como publicado pela ANS.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"
    display_name: Grupo de contratação
    comment: Coletivo empresarial, coletivo por adesão e individual ou familiar somam cerca de 99,97% dos ativos. Combinações e variantes com ou sem patrocínio vão para Outros.
    synonyms: ['contratação', 'tipo de plano']
  - name: segmentacao
    expr: de_segmentacao_plano
    display_name: Segmentação assistencial
    comment: Segmentação do plano (ambulatorial, hospitalar, referência, odontológico etc.).
  - name: vinculo
    expr: tipo_vinculo
    display_name: Tipo de vínculo
    comment: Titular ou dependente.
    synonyms: ['titular ou dependente']
  - name: cobertura
    expr: cobertura_assist_plan
    display_name: Cobertura
    comment: Médico-hospitalar ou odontológico. As duas carteiras não se somam, porque o mesmo beneficiário pode ter os dois planos. Filtrar sempre uma cobertura.
    synonyms: ['tipo de cobertura', 'médico ou odonto', 'assistência']

measures:
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
    display_name: Beneficiários ativos
    comment: Estoque de vínculos ativos no mês (não são pessoas distintas). Soma entre UFs, operadoras e perfis, nunca entre competências.
    synonyms: ['ativos', 'carteira', 'vidas', 'beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
    display_name: Beneficiários aderidos
    comment: Entradas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['adesões', 'entradas', 'novos beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
    display_name: Beneficiários cancelados
    comment: Saídas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['cancelamentos', 'saídas']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
    display_name: Saldo de movimentação
    comment: Aderidos menos cancelados no mês. Pode diferir da variação de ativos por ajustes cadastrais da ANS.
    synonyms: ['saldo', 'saldo líquido']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
    display_name: Linhas de origem
    comment: Linhas da silver por trás do número. Usada na reconciliação com a silver, não é indicador de negócio.
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
$$;

-- ---------------------------------------------------------------------
-- Ambiente: prd
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW saude_prd.consumo_carteira.mercado
WITH METRICS
LANGUAGE YAML
COMMENT 'Mercado de planos de saúde por competência, UF, operadora e tipo de contratação (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 1.1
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
    display_name: Competência
    comment: Mês de referência da ANS (primeiro dia do mês). Ativos são a foto desse mês.
    synonyms: ['mês', 'mês de referência', 'período']
  - name: ano
    expr: year(competencia)
    display_name: Ano
    comment: Ano da competência. Para ativos, filtrar uma competência do ano, nunca somar os meses.
  - name: uf
    expr: sg_uf
    display_name: UF
    comment: UF de residência do beneficiário. XX = não identificada pela ANS.
    synonyms: ['estado', 'unidade federativa']
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
    display_name: Região
    comment: Região geográfica derivada da UF (IBGE). XX vira Não identificada.
  - name: cd_operadora
    expr: cd_operadora
    display_name: Registro ANS
    comment: Registro da operadora na ANS.
    synonyms: ['registro ANS', 'código da operadora']
  - name: operadora
    expr: d_operadora.nm_razao_social
    display_name: Operadora
    comment: Razão social da operadora. Grupos econômicos (ex. Hapvida e NotreDame Intermédica) aparecem com registros separados.
    synonyms: ['operadora de saúde', 'plano', 'empresa']
  - name: modalidade
    expr: d_operadora.modalidade_operadora
    display_name: Modalidade
    comment: Modalidade da operadora (cooperativa médica, medicina de grupo, seguradora, odontologia de grupo etc.).
  - name: contratacao
    expr: de_contratacao_plano
    display_name: Tipo de contratação
    comment: Tipo de contratação do plano como publicado pela ANS.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"
    display_name: Grupo de contratação
    comment: Coletivo empresarial, coletivo por adesão e individual ou familiar somam cerca de 99,97% dos ativos. Combinações e variantes com ou sem patrocínio vão para Outros.
    synonyms: ['contratação', 'tipo de plano']
  - name: cobertura
    expr: cobertura_assist_plan
    display_name: Cobertura
    comment: Médico-hospitalar ou odontológico. As duas carteiras não se somam, porque o mesmo beneficiário pode ter os dois planos. Filtrar sempre uma cobertura.
    synonyms: ['tipo de cobertura', 'médico ou odonto', 'assistência']

measures:
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
    display_name: Beneficiários ativos
    comment: Estoque de vínculos ativos no mês (não são pessoas distintas). Soma entre UFs, operadoras e perfis, nunca entre competências.
    synonyms: ['ativos', 'carteira', 'vidas', 'beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
    display_name: Beneficiários aderidos
    comment: Entradas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['adesões', 'entradas', 'novos beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
    display_name: Beneficiários cancelados
    comment: Saídas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['cancelamentos', 'saídas']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
    display_name: Saldo de movimentação
    comment: Aderidos menos cancelados no mês. Pode diferir da variação de ativos por ajustes cadastrais da ANS.
    synonyms: ['saldo', 'saldo líquido']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: operadoras_com_beneficiario
    expr: COUNT(DISTINCT CASE WHEN qt_beneficiario_ativo > 0 THEN cd_operadora END)
    display_name: Operadoras com beneficiário
    comment: Operadoras com pelo menos um ativo no recorte. Não somar entre recortes, porque é contagem distinta.
    synonyms: ['operadoras', 'quantidade de operadoras']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
    display_name: Linhas de origem
    comment: Linhas da silver por trás do número. Usada na reconciliação com a silver, não é indicador de negócio.
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
$$;

CREATE OR REPLACE VIEW saude_prd.consumo_carteira.perfil
WITH METRICS
LANGUAGE YAML
COMMENT 'Perfil da carteira por competência, UF, sexo, faixa etária, contratação, segmentação e vínculo (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 1.1
source: saude_prd.gold_carteira.f_perfil_uf

dimensions:
  - name: competencia
    expr: competencia
    display_name: Competência
    comment: Mês de referência da ANS (primeiro dia do mês). Ativos são a foto desse mês.
    synonyms: ['mês', 'mês de referência', 'período']
  - name: ano
    expr: year(competencia)
    display_name: Ano
    comment: Ano da competência. Para ativos, filtrar uma competência do ano, nunca somar os meses.
  - name: uf
    expr: sg_uf
    display_name: UF
    comment: UF de residência do beneficiário. XX = não identificada pela ANS.
    synonyms: ['estado', 'unidade federativa']
  - name: regiao
    expr: "CASE
             WHEN sg_uf IN ('AC','AM','AP','PA','RO','RR','TO') THEN 'Norte'
             WHEN sg_uf IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
             WHEN sg_uf IN ('DF','GO','MS','MT') THEN 'Centro-Oeste'
             WHEN sg_uf IN ('ES','MG','RJ','SP') THEN 'Sudeste'
             WHEN sg_uf IN ('PR','RS','SC') THEN 'Sul'
             ELSE 'Não identificada'
           END"
    display_name: Região
    comment: Região geográfica derivada da UF (IBGE). XX vira Não identificada.
  - name: sexo
    expr: tp_sexo
    display_name: Sexo
    comment: Sexo do beneficiário como publicado pela ANS.
    synonyms: ['gênero']
  - name: faixa_etaria
    expr: de_faixa_etaria
    display_name: Faixa etária
    comment: Faixa etária da ANS. Ordenar por faixa_ordem, nunca alfabeticamente.
    synonyms: ['idade', 'faixa de idade']
  - name: faixa_ordem
    expr: "CASE
             WHEN de_faixa_etaria LIKE 'Menos%' THEN 0
             WHEN de_faixa_etaria RLIKE '^[0-9]' THEN CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT)
             ELSE 999
           END"
    display_name: Ordem da faixa etária
    comment: Idade inicial da faixa (Menos de 1 ano = 0, Informada incorreta = 999). Serve para ordenar a pirâmide.
  - name: faixa_60_mais
    expr: "CASE
             WHEN de_faixa_etaria RLIKE '^[0-9]'
                  AND CAST(regexp_extract(de_faixa_etaria, '^([0-9]+)', 1) AS INT) >= 60 THEN 'Sim'
             WHEN de_faixa_etaria LIKE 'Informada%' THEN 'Não informada'
             ELSE 'Não'
           END"
    display_name: 60 anos ou mais
    comment: Sim para faixas a partir de 60 anos. Base do indicador de envelhecimento da carteira.
    synonyms: ['idosos', 'terceira idade']
  - name: contratacao
    expr: de_contratacao_plano
    display_name: Tipo de contratação
    comment: Tipo de contratação do plano como publicado pela ANS.
  - name: contratacao_grupo
    expr: "CASE de_contratacao_plano
             WHEN 'Coletivo Empresarial'   THEN 'Coletivo empresarial'
             WHEN 'Coletivo por Adesão'    THEN 'Coletivo por adesão'
             WHEN 'Individual ou Familiar' THEN 'Individual ou familiar'
             ELSE 'Outros'
           END"
    display_name: Grupo de contratação
    comment: Coletivo empresarial, coletivo por adesão e individual ou familiar somam cerca de 99,97% dos ativos. Combinações e variantes com ou sem patrocínio vão para Outros.
    synonyms: ['contratação', 'tipo de plano']
  - name: segmentacao
    expr: de_segmentacao_plano
    display_name: Segmentação assistencial
    comment: Segmentação do plano (ambulatorial, hospitalar, referência, odontológico etc.).
  - name: vinculo
    expr: tipo_vinculo
    display_name: Tipo de vínculo
    comment: Titular ou dependente.
    synonyms: ['titular ou dependente']
  - name: cobertura
    expr: cobertura_assist_plan
    display_name: Cobertura
    comment: Médico-hospitalar ou odontológico. As duas carteiras não se somam, porque o mesmo beneficiário pode ter os dois planos. Filtrar sempre uma cobertura.
    synonyms: ['tipo de cobertura', 'médico ou odonto', 'assistência']

measures:
  - name: beneficiarios_ativos
    expr: SUM(qt_beneficiario_ativo)
    display_name: Beneficiários ativos
    comment: Estoque de vínculos ativos no mês (não são pessoas distintas). Soma entre UFs, operadoras e perfis, nunca entre competências.
    synonyms: ['ativos', 'carteira', 'vidas', 'beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_aderidos
    expr: SUM(qt_beneficiario_aderido)
    display_name: Beneficiários aderidos
    comment: Entradas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['adesões', 'entradas', 'novos beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
    display_name: Beneficiários cancelados
    comment: Saídas no mês (fluxo). Definição a confirmar no dicionário da ANS.
    synonyms: ['cancelamentos', 'saídas']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: saldo_movimentacao
    expr: SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)
    display_name: Saldo de movimentação
    comment: Aderidos menos cancelados no mês. Pode diferir da variação de ativos por ajustes cadastrais da ANS.
    synonyms: ['saldo', 'saldo líquido']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: linhas_origem
    expr: SUM(qt_linhas_origem)
    display_name: Linhas de origem
    comment: Linhas da silver por trás do número. Usada na reconciliação com a silver, não é indicador de negócio.
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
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
