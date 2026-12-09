-- Uma linha por execução da ingestão (run_id + tentativa do GitHub Actions).
-- Fonte: stage.execucoes_eventos (eventos inicio, etapa e fim gravados pelo workflow).
--
-- status_execucao:
--   sucesso / falha / cancelada  -> veio do evento fim (job.status do GitHub)
--   sem_fim                      -> tem início e não tem fim: em andamento ou o runner caiu
--   local                        -> execução fora do GitHub: só existe a etapa
-- Horários em UTC e em America/Maceio.

CREATE OR REFRESH MATERIALIZED VIEW stage.execucoes
COMMENT 'Uma linha por execução da ingestão da ANS no GitHub Actions: início, fim, duração, status e totais gravados.'
AS
WITH por_execucao AS (
  SELECT
    run_id,
    tentativa,
    max(catalogo)                                                        AS catalogo,
    max(CASE WHEN evento = 'inicio' THEN ambiente END)                   AS ambiente,
    max(gatilho)                                                         AS gatilho,
    max(CASE WHEN evento = 'inicio' THEN parametro_modo END)             AS modo,
    max(CASE WHEN evento = 'inicio' THEN parametro_ufs END)              AS ufs,
    max(CASE WHEN evento = 'inicio' THEN parametro_competencias END)     AS competencias,
    max(branch)                                                          AS branch,
    max(commit)                                                          AS commit,
    max(url_execucao)                                                    AS url_execucao,
    max(CASE WHEN evento = 'etapa' THEN extrator END)                    AS extrator,
    min(CASE WHEN evento = 'inicio' THEN registrado_em END)              AS inicio_utc,
    max(CASE WHEN evento = 'fim' THEN registrado_em END)                 AS fim_utc,
    max(CASE WHEN evento = 'fim' THEN status END)                        AS status_job,
    count(CASE WHEN evento = 'etapa' THEN 1 END)                         AS etapas,
    count(CASE WHEN evento = 'etapa' AND status = 'erro' THEN 1 END)     AS etapas_com_erro,
    max(CASE WHEN evento = 'etapa' AND status = 'erro' THEN erro END)    AS erro,
    coalesce(sum(CASE WHEN evento = 'etapa' THEN novas END), 0)          AS novas,
    coalesce(sum(CASE WHEN evento = 'etapa' THEN republicadas END), 0)   AS republicadas,
    coalesce(sum(CASE WHEN evento = 'etapa' THEN sem_mudanca END), 0)    AS sem_mudanca,
    coalesce(sum(CASE WHEN evento = 'etapa'
                      THEN aggregate(itens, 0L, (acc, x) -> acc + coalesce(x.linhas, 0L)) END), 0)
                                                                         AS linhas_gravadas
  FROM stage.execucoes_eventos
  GROUP BY run_id, tentativa
)
SELECT
  run_id,
  tentativa,
  catalogo,
  ambiente,
  gatilho,
  modo,
  ufs,
  competencias,
  CASE
    WHEN status_job = 'success'   THEN 'sucesso'
    WHEN status_job = 'failure'   THEN 'falha'
    WHEN status_job = 'cancelled' THEN 'cancelada'
    WHEN inicio_utc IS NULL       THEN 'local'
    ELSE 'sem_fim'
  END                                                         AS status_execucao,
  inicio_utc,
  fim_utc,
  from_utc_timestamp(inicio_utc, 'America/Maceio')            AS inicio_local,
  from_utc_timestamp(fim_utc, 'America/Maceio')               AS fim_local,
  round(timestampdiff(SECOND, inicio_utc, fim_utc) / 60.0, 1) AS duracao_min,
  novas,
  republicadas,
  sem_mudanca,
  linhas_gravadas,
  etapas,
  etapas_com_erro,
  erro,
  extrator,
  branch,
  commit,
  url_execucao
FROM por_execucao;
