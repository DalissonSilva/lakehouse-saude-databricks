# Dicionário de indicadores

<!-- Gerado por governanca/glossario.py. Não editar: mudar a fonte e rodar o gerador. -->

A definição vem das metric views (`consumo/metric_views/`) e a responsabilidade, de
`governanca/tags.yml`. O mesmo conteúdo está em `consumo_carteira.glossario_indicadores`; a página de
glossário do dashboard mostra só os indicadores das metric views. Como mudar: [processo](processo_indicadores_governanca.md).

## Indicadores

Medidas das metric views, com tag no Unity Catalog.

| Indicador | Nome técnico | Definição | Fórmula | Nível | Owner · steward | SLA | Status | Metric views |
|---|---|---|---|---|---|---|---|---|
| Beneficiários ativos | `beneficiarios_ativos` | Estoque de vínculos ativos no mês (não são pessoas distintas). Soma entre UFs, operadoras e perfis, nunca entre competências. | `SUM(qt_beneficiario_ativo)` | Estratégico | Gerência de Mercado · Analista | Mensal | Oficial | mercado, perfil |
| Beneficiários aderidos | `beneficiarios_aderidos` | Quantidade de beneficiários aderidos na competência, como a ANS publica (fluxo do mês). A ANS não detalha o que conta como adesão. | `SUM(qt_beneficiario_aderido)` | Tático | Gerência de Mercado · Analista | Mensal | Oficial | mercado, perfil |
| Beneficiários cancelados | `beneficiarios_cancelados` | Quantidade de beneficiários cancelados na competência, como a ANS publica (fluxo do mês). A ANS não detalha o que conta como cancelamento. | `SUM(qt_beneficiario_cancelado)` | Tático | Gerência de Mercado · Analista | Mensal | Oficial | mercado, perfil |
| Saldo de movimentação | `saldo_movimentacao` | Aderidos menos cancelados no mês. Pode diferir da variação de ativos por ajustes cadastrais da ANS. | `SUM(qt_beneficiario_aderido) - SUM(qt_beneficiario_cancelado)` | Tático | Gerência de Mercado · Analista | Mensal | Oficial | mercado, perfil |
| Operadoras com beneficiário | `operadoras_com_beneficiario` | Operadoras com pelo menos um ativo no recorte. Não somar entre recortes, porque é contagem distinta. | `COUNT(DISTINCT CASE WHEN qt_beneficiario_ativo > 0 THEN cd_operadora END)` | Tático | Gerência de Mercado · Analista | Mensal | Oficial | mercado |

## Indicadores calculados no painel

Fórmula na consulta do dashboard, sobre as medidas acima. Não são coluna do Unity Catalog e não
recebem tag: owner, steward e SLA são os da metric view de origem.

| Indicador | Nome técnico | Definição | Cálculo | Owner · steward | SLA | Status | Origem |
|---|---|---|---|---|---|---|---|
| Variação mensal | `variacao_mensal` | Diferença de beneficiários ativos em relação à competência anterior, no recorte filtrado. | ativos da competência - ativos da competência anterior | Gerência de Mercado · Analista | Mensal | Em validação | mercado |
| Variação em 12 meses (%) | `variacao_12m_pct` | Crescimento dos beneficiários ativos em relação a 12 competências antes. Vazio sem 12 meses de histórico. | 100 × (ativos da competência ÷ ativos de 12 competências antes - 1) | Gerência de Mercado · Analista | Mensal | Em validação | mercado |
| Participação de mercado (%) | `participacao_pct` | Fatia dos beneficiários ativos do recorte em cada operadora. Muda conforme os filtros do painel. | 100 × ativos da operadora ÷ ativos de todas as operadoras do recorte | Gerência de Mercado · Analista | Mensal | Em validação | mercado |
| Índice de concentração (HHI) | `hhi` | Índice Herfindahl-Hirschman (0 a 10.000). Até 1.500 baixa, de 1.500 a 2.500 moderada, acima de 2.500 alta. Não inclui a UF XX. | soma dos quadrados da participação (%) de cada operadora | Gerência de Mercado · Analista | Mensal | Em validação | mercado |
| Fatia das 10 maiores (%) | `top10_pct` | Parte dos beneficiários ativos que está nas 10 maiores operadoras do recorte. Não inclui UF não identificada (XX). | soma da participação (%) das 10 maiores operadoras | Gerência de Mercado · Analista | Mensal | Em validação | mercado |
| Beneficiários com 60 anos ou mais (%) | `pct_60_mais` | Parte dos beneficiários ativos a partir de 60 anos (envelhecimento da carteira). Faixa não informada entra só no total. | 100 × ativos com 60 anos ou mais ÷ ativos do recorte | Gerência de Mercado · Analista | Mensal | Em validação | perfil |
| Beneficiários do sexo feminino (%) | `pct_feminino` | Parte dos beneficiários ativos do sexo feminino no recorte. | 100 × ativos do sexo feminino ÷ ativos do recorte | Gerência de Mercado · Analista | Mensal | Em validação | perfil |
| Distribuição da carteira (%) | `pct` | Parte dos beneficiários ativos em cada categoria de contratação, segmentação ou vínculo. Cada distribuição soma 100%. | 100 × ativos da categoria ÷ ativos do recorte | Gerência de Mercado · Analista | Mensal | Em validação | perfil |

## Dimensões

| Dimensão | Nome técnico | Definição | Sinônimos | Owner · steward | Status | Metric views |
|---|---|---|---|---|---|---|
| Competência | `competencia` | Mês de referência da ANS (primeiro dia do mês). Ativos são a foto desse mês. | mês, mês de referência, período | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| Ano | `ano` | Ano da competência. Para ativos, filtrar uma competência do ano, nunca somar os meses. | – | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| UF | `uf` | UF de residência do beneficiário. XX = não identificada pela ANS. | estado, unidade federativa | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| Região | `regiao` | Região geográfica derivada da UF (IBGE). XX vira Não identificada. | – | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| Registro ANS | `cd_operadora` | Registro da operadora na ANS. | registro ANS, código da operadora | Gerência de Mercado · Analista | Oficial | mercado |
| Operadora | `operadora` | Razão social da operadora. Grupos econômicos (ex. Hapvida e NotreDame Intermédica) aparecem com registros separados. | operadora de saúde, plano, empresa | Gerência de Mercado · Analista | Oficial | mercado |
| Modalidade | `modalidade` | Modalidade da operadora (cooperativa médica, medicina de grupo, seguradora, odontologia de grupo etc.). | – | Gerência de Mercado · Analista | Oficial | mercado |
| Tipo de contratação | `contratacao` | Tipo de contratação do plano como publicado pela ANS. | – | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| Grupo de contratação | `contratacao_grupo` | Coletivo empresarial, coletivo por adesão e individual ou familiar somam cerca de 99,97% dos ativos. Combinações e variantes com ou sem patrocínio vão para Outros. | contratação, tipo de plano | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| Cobertura | `cobertura` | Médico-hospitalar ou odontológico. As duas carteiras não se somam, porque o mesmo beneficiário pode ter os dois planos. Filtrar sempre uma cobertura. | tipo de cobertura, médico ou odonto, assistência | Gerência de Mercado · Analista | Oficial | mercado, perfil |
| Sexo | `sexo` | Sexo do beneficiário como publicado pela ANS. | gênero | Gerência de Mercado · Analista | Oficial | perfil |
| Faixa etária | `faixa_etaria` | Faixa etária da ANS. Ordenar por faixa_ordem, nunca alfabeticamente. | idade, faixa de idade | Gerência de Mercado · Analista | Oficial | perfil |
| Ordem da faixa etária | `faixa_ordem` | Idade inicial da faixa (Menos de 1 ano = 0, Informada incorreta = 999). Serve para ordenar a pirâmide. | – | Gerência de Mercado · Analista | Oficial | perfil |
| 60 anos ou mais | `faixa_60_mais` | Sim para faixas a partir de 60 anos. Base do indicador de envelhecimento da carteira. | idosos, terceira idade | Gerência de Mercado · Analista | Oficial | perfil |
| Segmentação assistencial | `segmentacao` | Segmentação do plano (ambulatorial, hospitalar, referência, odontológico etc.). | – | Gerência de Mercado · Analista | Oficial | perfil |
| Tipo de vínculo | `vinculo` | Titular ou dependente. | titular ou dependente | Gerência de Mercado · Analista | Oficial | perfil |

## Medidas técnicas

Usadas na reconciliação. Não são indicador de negócio.

| Medida | Nome técnico | Definição | Fórmula | Metric views |
|---|---|---|---|---|
| Linhas de origem | `linhas_origem` | Linhas da silver por trás do número. Usada na reconciliação com a silver, não é indicador de negócio. | `SUM(qt_linhas_origem)` | mercado, perfil |
