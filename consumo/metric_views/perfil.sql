-- Metric view perfil. Template: {{catalogo}} é trocado pelo catálogo do ambiente
-- por consumo/aplicar_metric_views.py. Um arquivo, um comando: a Statement Execution API
-- executa um comando por chamada.
CREATE OR REPLACE VIEW {{catalogo}}.consumo_carteira.perfil
WITH METRICS
LANGUAGE YAML
COMMENT 'Perfil da carteira por competência, UF, sexo, faixa etária, contratação, segmentação e vínculo (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 1.1
source: {{catalogo}}.gold_carteira.f_perfil_uf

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
    comment: Quantidade de beneficiários aderidos na competência, como a ANS publica (fluxo do mês). A ANS não detalha o que conta como adesão.
    synonyms: ['adesões', 'entradas', 'novos beneficiários']
    format:
      type: number
      decimal_places:
        type: exact
        places: 0
  - name: beneficiarios_cancelados
    expr: SUM(qt_beneficiario_cancelado)
    display_name: Beneficiários cancelados
    comment: Quantidade de beneficiários cancelados na competência, como a ANS publica (fluxo do mês). A ANS não detalha o que conta como cancelamento.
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
