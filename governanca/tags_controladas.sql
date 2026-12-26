-- Tags controladas (governed tags) do grupo responsabilidade. Rodar UMA vez por conta, por
-- quem tem CREATE de tags controladas (admin do workspace, por padrão). Valem para a conta
-- inteira: criadas uma vez, servem a saude_dev e saude_prd. Fora do CD de propósito.
--
-- Já existem no workspace deste projeto desde 24/12/2026: não rodar de novo (CREATE falha se
-- a chave existir). Valor novo: ALTER GOVERNED TAG <chave> SET VALUES (<lista inteira>), e o
-- mesmo valor em governanca/tags.yml. SET VALUES substitui a lista toda.
--
-- Depois de criar, em Governar > Tags controladas > Permissões, dar ASSIGN só ao grupo da
-- governança e à identidade que roda o CD.
CREATE GOVERNED TAG data_owner DESCRIPTION 'Gerência que responde pela regra do indicador' VALUES ('gerencia_mercado', 'gerencia_dados');
CREATE GOVERNED TAG data_steward DESCRIPTION 'Nível de quem cuida do indicador no dia a dia, designado pelo owner' VALUES ('assistente', 'analista', 'especialista', 'supervisao', 'coordenacao');
CREATE GOVERNED TAG sla DESCRIPTION 'Periodicidade de atualização combinada' VALUES ('diario', 'mensal');
CREATE GOVERNED TAG status DESCRIPTION 'Situação da regra de negócio' VALUES ('em_validacao', 'oficial', 'descontinuado');
CREATE GOVERNED TAG nivel_indicador DESCRIPTION 'Nível de decisão que o indicador atende. Só em medidas' VALUES ('estrategico', 'tatico', 'operacional');

-- Conferência
SHOW GOVERNED TAGS;
