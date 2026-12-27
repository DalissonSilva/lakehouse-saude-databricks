-- Metric view mercado. Template: {{catalogo}} é trocado pelo catálogo do ambiente
-- por consumo/aplicar_metric_views.py. Um arquivo, um comando: a Statement Execution API
-- executa um comando por chamada.
CREATE OR REPLACE VIEW {{catalogo}}.consumo_carteira.mercado
WITH METRICS
LANGUAGE YAML
COMMENT 'Mercado de planos de saúde por competência, UF, operadora e tipo de contratação (ANS). Ativos são estoque: não somar entre competências.'
AS $$
version: 1.1
source: {{catalogo}}.gold_carteira.f_mercado_operadora_uf

joins:
  # Nome do join diferente de qualquer dimensão: com o mesmo nome, "operadora.x" seria lido
  # como campo de struct da dimensão "operadora" (erro INVALID_EXTRACT_BASE_FIELD_TYPE).
  - name: d_operadora
    source: {{catalogo}}.gold_carteira.d_operadora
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
