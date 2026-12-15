-- =====================================================================
-- Bootstrap do Unity Catalog - lakehouse de saúde suplementar (ANS)
-- =====================================================================
-- Infraestrutura de plataforma: catálogos, esquemas e o volume de landing.
-- Roda uma vez por ambiente, fora do bundle. Numa empresa, isso seria
-- responsabilidade do time de plataforma (Terraform).
--
-- O que NÃO está aqui: tabelas e views. Elas são criadas pelo pipeline
-- declarativo do bundle, dentro destes esquemas.
--
-- Idempotente: só usa IF NOT EXISTS. Rodar de novo não altera nem apaga nada.
-- Os dois ambientes têm exatamente os mesmos esquemas; só o catálogo muda.
-- =====================================================================


-- ---------------------------------------------------------------------
-- Ambiente: dev
-- ---------------------------------------------------------------------
CREATE CATALOG IF NOT EXISTS saude_dev
  COMMENT 'Lakehouse de saúde suplementar com dados abertos da ANS - ambiente de desenvolvimento';

USE CATALOG saude_dev;

CREATE SCHEMA IF NOT EXISTS landing
  COMMENT 'Arquivos brutos como chegam da origem. Imutáveis; cada pasta é fechada por um _manifest.json';

CREATE VOLUME IF NOT EXISTS landing.ans
  COMMENT 'Landing da ANS: icb/competencia=AAAAMM/uf=XX e cadastros/extracao=AAAAMMDD';

CREATE VOLUME IF NOT EXISTS landing.controle
  COMMENT 'Eventos das execuções de ingestão fora do Databricks (GitHub Actions): execucoes/<run_id>-<tentativa>-<evento>.json. Lidos pelo pipeline em stage.execucoes';

CREATE SCHEMA IF NOT EXISTS bronze_ans
  COMMENT 'Bronze da ANS: consolidado de beneficiários (append por competência) e cadastros (snapshot CDC)';

CREATE SCHEMA IF NOT EXISTS bronze_sintetico
  COMMENT 'Bronze sintética: protocolo, conta e item, gerados para o experimento de exclusão em cascata';

CREATE SCHEMA IF NOT EXISTS silver_ans
  COMMENT 'Espelho tratado da bronze_ans: mesmo grão, tipagem explícita, expectations, sem regra de negócio';

CREATE SCHEMA IF NOT EXISTS silver_sintetico
  COMMENT 'Espelho tratado da bronze_sintetico';

CREATE SCHEMA IF NOT EXISTS gold_carteira
  COMMENT 'Domínio de carteira de beneficiários: fatos e dimensões para consumo';

CREATE SCHEMA IF NOT EXISTS documentacao
  COMMENT 'Dicionário de dados da ANS, tabelas de domínio e glossário de indicadores';

CREATE SCHEMA IF NOT EXISTS stage
  COMMENT 'Event log do pipeline e objetos técnicos de operação. Não apagar: o pipeline depende dele';

CREATE SCHEMA IF NOT EXISTS consumo_carteira
  COMMENT 'Camada de consumo do domínio de carteira: metric views sobre a gold. Fora do pipeline (consumo/)';

CREATE SCHEMA IF NOT EXISTS custo_plataforma
  COMMENT 'Custo da plataforma a preço de lista (USD): uso diário, mensal, por execução, armazenamento e projeção. Fora do pipeline (custo/)';


-- ---------------------------------------------------------------------
-- Ambiente: prd
-- ---------------------------------------------------------------------
CREATE CATALOG IF NOT EXISTS saude_prd
  COMMENT 'Lakehouse de saúde suplementar com dados abertos da ANS - ambiente de produção';

USE CATALOG saude_prd;

CREATE SCHEMA IF NOT EXISTS landing
  COMMENT 'Arquivos brutos como chegam da origem. Imutáveis; cada pasta é fechada por um _manifest.json';

CREATE VOLUME IF NOT EXISTS landing.ans
  COMMENT 'Landing da ANS: icb/competencia=AAAAMM/uf=XX e cadastros/extracao=AAAAMMDD';

CREATE VOLUME IF NOT EXISTS landing.controle
  COMMENT 'Eventos das execuções de ingestão fora do Databricks (GitHub Actions): execucoes/<run_id>-<tentativa>-<evento>.json. Lidos pelo pipeline em stage.execucoes';

CREATE SCHEMA IF NOT EXISTS bronze_ans
  COMMENT 'Bronze da ANS: consolidado de beneficiários (append por competência) e cadastros (snapshot CDC)';

CREATE SCHEMA IF NOT EXISTS bronze_sintetico
  COMMENT 'Bronze sintética: protocolo, conta e item, gerados para o experimento de exclusão em cascata';

CREATE SCHEMA IF NOT EXISTS silver_ans
  COMMENT 'Espelho tratado da bronze_ans: mesmo grão, tipagem explícita, expectations, sem regra de negócio';

CREATE SCHEMA IF NOT EXISTS silver_sintetico
  COMMENT 'Espelho tratado da bronze_sintetico';

CREATE SCHEMA IF NOT EXISTS gold_carteira
  COMMENT 'Domínio de carteira de beneficiários: fatos e dimensões para consumo';

CREATE SCHEMA IF NOT EXISTS documentacao
  COMMENT 'Dicionário de dados da ANS, tabelas de domínio e glossário de indicadores';

CREATE SCHEMA IF NOT EXISTS stage
  COMMENT 'Event log do pipeline e objetos técnicos de operação. Não apagar: o pipeline depende dele';

CREATE SCHEMA IF NOT EXISTS consumo_carteira
  COMMENT 'Camada de consumo do domínio de carteira: metric views sobre a gold. Fora do pipeline (consumo/)';

CREATE SCHEMA IF NOT EXISTS custo_plataforma
  COMMENT 'Custo da plataforma a preço de lista (USD): uso diário, mensal, por execução, armazenamento e projeção. Fora do pipeline (custo/)';


-- ---------------------------------------------------------------------
-- Conferência: deve listar 11 esquemas por catálogo
-- (landing, bronze_ans, bronze_sintetico, silver_ans, silver_sintetico,
--  gold_carteira, consumo_carteira, custo_plataforma, documentacao, stage, information_schema)
-- ---------------------------------------------------------------------
SELECT catalog_name, schema_name, comment
FROM system.information_schema.schemata
WHERE catalog_name IN ('saude_dev', 'saude_prd')
ORDER BY catalog_name, schema_name;
