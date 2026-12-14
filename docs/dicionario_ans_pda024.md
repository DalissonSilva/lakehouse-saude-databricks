# Dicionário da ANS: informações consolidadas de beneficiários (pda-024)

Cópia do dicionário oficial publicado pela ANS (área responsável GEPIN/DIDES, atualizado em 25/06/2024). É a fonte dos comentários de coluna da silver e da gold. Os nomes da bronze são os da coluna "Campo"; na silver e na gold viram minúsculos (`ID_CMPT_MOVEL` vira `competencia`).

| Campo | Tipo | Tamanho | Descrição (ANS) |
|---|---|---|---|
| `ID_CMPT_MOVEL` | CHAR | 7 | Competência dos dados no formato AAAA-MM |
| `CD_OPERADORA` | CHAR | 6 | Código de registro da operadora de plano de saúde na ANS. |
| `NM_RAZAO_SOCIAL` | VARCHAR | 140 | Razão Social da Operadora |
| `NR_CNPJ` | NUMBER | 14 | CNPJ da Operadora |
| `MODALIDADE_OPERADORA` | VARCHAR | 40 | Classificação das operadoras de planos privados de assistência à saúde de acordo com seu estatuto jurídico:<br>Administradora<br>Cooperativa Médica<br>Cooperativa odontológica<br>Autogestão<br>Medicina de Grupo<br>Odontologia de Grupo<br>Filantropia<br>Seguradora  Especializada em Saúde<br>Seguradora<br>Administradora de Benefícios |
| `SG_UF` | CHAR | 2 | Sigla da unidade da federação de residência do beneficiário:<br>AC Acre<br>AL Alagoas<br>AP Amapá<br>AM Amazonas<br>BA Bahia<br>CE Ceará<br>DF Distrito Federal<br>ES Espírito Santo<br>GO Goiás<br>MA Maranhão<br>MT Mato Grosso<br>MS Mato Grosso do Sul<br>MG Minas Gerais<br>PA Pará<br>PB Paraíba<br>PR Paraná<br>PE Pernambuco<br>PI Piauí<br>RJ Rio de Janeiro<br>RN Rio Grande do Norte<br>RS Rio Grande do Sul<br>RO Rondônia<br>RR Roraima<br>SC Santa Catarina<br>SP São Paulo<br>SE Sergipe<br>TO Tocantins<br>EX Exterior<br>XX Não Identificado |
| `CD_MUNICIPIO` | NUMBER | 6 | Código no Instituto Brasileiro de Geografia e Estatística (IBGE) do munícipio de residência do beneficiário, sem o dígito verificador,informado pela operadora de plano de saúde ao SIB/ANS. |
| `NM_MUNICIPIO` | VARCHAR | 50 | Nome do munícipio de residência do beneficiário |
| `TP_SEXO` | CHAR | 1 | Identificação do sexo do beneficiário,informado pela operadora de plano de saúde ao SIB/ANS.<br>M = Masculino;<br>F = Feminino. |
| `DE_FAIXA_ETARIA` | VARCHAR | 16 | Faixa etária do beneficiário |
| `DE_FAIXA_ETARIA_REAJ` | VARCHAR | 16 | Faixa etária do beneficiária utilizada para o  reajuste do plano definida pela Lei 9.656(contratados a partir de 02 de janeiro de 1999) |
| `CD_PLANO` | CHAR | 30 | Código do plano registrado ou cadastrado na ANS no qual o beneficiário possui vínculo |
| `TP_VIGENCIA_PLANO` | CHAR | 1 | Início da vigência do plano para comercialização:<br>A = Anterior à Lei 9656/1998<br>P = Posterior à Lei 9656/1998 ou planos adaptados à lei |
| `DE_CONTRATACAO_PLANO` | VARCHAR | 70 | Tipo de contratação do plano do beneficiário:<br>Individual ou familiar<br>Coletivo empresarial<br>Coletivo por adesão<br>Individual ou Familiar + Coletivo Empresarial<br>Individual ou Familiar + Coletivo por Adesão<br>Coletivo Empresarial + Coletivo por Adesão<br>Individual + Coletivo Empresarial + Coletivo por Adesão |
| `DE_SEGMENTACAO_PLANO` | VARCHAR | 100 | Tipo de segmentação assistencial do plano do beneficiário:<br>Ambulatorial (Ambulatorial)<br>Hospitalar com obstetrícia (Hosp c/ obst)<br>Hospitalar sem obstetrícia (Hosp s/ obst)<br>Odontológico (Odontológico)<br>Referência (Amb + hosp c/ obst)<br>Ambulatorial + Hospitalar com obstetrícia (Amb + hosp c/ obst)<br>Ambulatorial + Hospitalar sem obstetrícia (Amb + hosp s/ obst)<br>Ambulatorial + Odontológico (Ambulatorial)<br>Hosp c/ obstetrícia + Hosp s/ obstetrícia (Hosp c/s obst)<br>Hospitalar com obstetrícia + Odontológico (Hosp c/ obst)<br>Hospitalar sem obstetrícia + Odontológico (Hosp s/ obst)<br>Amb + Hosp c/s Obstetrícia (Amb + hosp c/s obst)<br>Ambulatorial + Hospitalar com obstetrícia + Odontológico (Amb + hosp c/ obst)<br>Ambulatorial + Hospitalar sem obstetrícia + Odontológico (Amb + hosp s/ obst)<br>Hosp c/s  Obstetrícia + Odont (Hosp c/s obst) |
| `DE_ABRG_GEOGRAFICA_PLANO` | VARCHAR | 60 | Tipo de abrangência do plano do beneficiário:<br>Nacional<br>Grupo de estados<br>Estadual<br>Grupo de municípios<br>Municipal<br>Outras |
| `COBERTURA_ASSIST_PLAN` | VARCHAR | 17 | Tipo de cobertura de plano do beneficiário<br>Médico-hospitalar com ou sem cobertura odontológica<br>Exclusivamente Odontológica |
| `TIPO_VINCULO` | VARCHAR | 16 | Tipo de vinculo do beneficiário:<br>Titular<br>Depedente<br>Nao Informado |
| `QT_BENEFICIARIO_ATIVO` | NUMBER | 15 | Quantidade de beneficiários ativos na competência |
| `QT_BENEFICIARIO_ADERIDO` | NUMBER | 15 | Quantidade de beneficiários aderidos na competência |
| `QT_BENEFICIARIO_CANCELADO` | NUMBER | 15 | Quantidade de beneficiários cancelados na competência |
| `DT_CARGA` | DATE | 29 | Data de carga da tabela: data/hora |

**Observações da ANS**

- (a) O campo "CD_OPERADORA" é chave estrangeira da chave primária "Registro ANS"  dos conjuntos de dados abertos  "Operadoras de planos de saúde Ativas" e "Operadoras de planos de saúde Canceladas".
- (b) Os campos "CD_OPERADORA", "CD_PLANO" e "VIGENCIA_PLANO" compõem chave estrangeira da chave primária composta dos campos "Registro ANS", "Código do Plano" e "Vigencia_Plano" do conjunto de dados "Características dos produtos da saúde suplementar".
