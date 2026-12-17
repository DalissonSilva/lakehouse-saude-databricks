-- =====================================================================
-- Grupos e permissões - lakehouse de saúde suplementar (ANS)
-- =====================================================================
-- Permissão sempre por grupo, nunca por pessoa. Roda depois do bootstrap.sql, por um
-- admin, uma vez. Idempotente: GRANT repetido não muda nada.
--
-- O service principal e os grupos são criados pela UI (Configurações > Identidade e
-- acesso), não por SQL. Passo a passo em docs/identidade_prd.md.
--
--   sp-lakehouse-prd                service principal: identidade de execução do pipeline
--                                   de prd (run_as). Sem segredo: não autentica, não há
--                                   token para vazar ou expirar.
--   grp_lakehouse_sp_prd            só o SP. Recebe o que o pipeline precisa em saude_prd;
--                                   trocar de SP é trocar o membro, sem refazer GRANT.
--   grp_lakehouse_engenharia        quem desenvolve e o usuário do CD. Owner das metric
--                                   views de prd e implanta o pipeline como o SP.
--   grp_consumo_carteira_leitores   quem consome o painel e as metric views de prd.
--
-- O owner dos catálogos continua sendo o admin que rodou o bootstrap: no Free não há
-- console de conta nem time de plataforma. No corporativo, owner seria um grupo de admins.
-- =====================================================================


-- ---------------------------------------------------------------------
-- Service principal: o que o pipeline de prd lê e escreve
-- ---------------------------------------------------------------------
-- No catálogo, herdado por todos os esquemas: o pipeline escreve em bronze, silver, gold e
-- stage, e lê a landing.
-- WRITE VOLUME fica de fora: a ingestão grava a landing com a credencial do GitHub.
GRANT USE CATALOG, USE SCHEMA, SELECT, MODIFY,
      CREATE TABLE, CREATE MATERIALIZED VIEW, READ VOLUME
  ON CATALOG saude_prd TO `grp_lakehouse_sp_prd`;


-- ---------------------------------------------------------------------
-- Engenharia: leitura de prd e owner das metric views
-- ---------------------------------------------------------------------
-- Com o pipeline rodando como o SP, as tabelas que ele publica (bronze, silver, gold, stage,
-- incluindo o event log) passam a ser do SP: quem implanta perde a leitura que tinha por ser
-- dono (visto em saude_dev em 17/12/2026: sem SELECT no event log). A leitura volta por grupo,
-- no catálogo, herdada por todos os esquemas: a conferência das metric views lê a silver, o
-- controle de execuções e a página de Governança leem stage, e as views leem a gold com o
-- direito do owner. consumo/aplicar_metric_views.py passa as views para este grupo
-- (ALTER VIEW ... OWNER TO): quem não é admin só transfere view para grupo do qual faz parte.
GRANT USE CATALOG, USE SCHEMA, SELECT ON CATALOG saude_prd TO `grp_lakehouse_engenharia`;


-- ---------------------------------------------------------------------
-- Leitores do consumo de prd
-- ---------------------------------------------------------------------
-- Metric views leem a gold com o direito do owner (o grupo): o leitor não precisa de SELECT
-- na gold, só na view. stage entra porque a página de Governança do painel lê o event log,
-- as execuções e as verificações de qualidade (embed_credentials: false).
GRANT USE CATALOG ON CATALOG saude_prd                          TO `grp_consumo_carteira_leitores`;
GRANT USE SCHEMA, SELECT ON SCHEMA saude_prd.consumo_carteira   TO `grp_consumo_carteira_leitores`;
GRANT USE SCHEMA, SELECT ON SCHEMA saude_prd.stage              TO `grp_consumo_carteira_leitores`;


-- ---------------------------------------------------------------------
-- Conferência
-- ---------------------------------------------------------------------
SHOW GRANTS ON CATALOG saude_prd;                   -- os três grupos
SHOW GRANTS ON SCHEMA saude_prd.consumo_carteira;   -- leitores: USE SCHEMA, SELECT

-- Depois do merge: views com grp_lakehouse_engenharia; tabelas do pipeline com o SP
-- (application id) depois da primeira atualização como ele.
SELECT table_schema, table_name, table_owner
FROM saude_prd.information_schema.tables
WHERE table_schema IN ('consumo_carteira', 'gold_carteira', 'silver_ans', 'bronze_ans', 'stage')
ORDER BY ALL;
