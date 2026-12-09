"""Controle das execuções da ingestão (GitHub Actions) dentro do Databricks.

A extração da ANS roda no GitHub, fora do Databricks. Cada execução grava eventos
JSON na landing (ver extracao/controle.py): inicio, etapa-<modo> e fim. Esta tabela
os lê como chegaram, só append. A visão por execução está em execucoes.sql.

O event log do pipeline (stage.event_log_lakehouse_saude) cobre o processamento no
Databricks; esta tabela cobre o que acontece antes, inclusive execuções que falharam
ou não gravaram nenhum arquivo de dados.
"""
from pyspark import pipelines as dp
from pyspark.sql import functions as F
from pyspark.sql.types import (ArrayType, IntegerType, LongType, StringType,
                               StructField, StructType)

LANDING_CONTROLE = spark.conf.get("landing_controle")

# Esquema explícito: os três eventos têm campos diferentes e a inferência variaria
# conforme o primeiro arquivo lido.
ITEM = StructType([
    StructField("competencia", StringType()),
    StructField("uf", StringType()),
    StructField("acao", StringType()),                  # carregada | republicada
    StructField("versao", IntegerType()),
    StructField("linhas", LongType()),
    StructField("linhas_versao_anterior", LongType()),
])
EVENTO = StructType([
    StructField("evento", StringType()),                # inicio | etapa | fim
    StructField("registrado_em", StringType()),         # ISO 8601 UTC
    StructField("catalogo", StringType()),
    StructField("versao_controle", StringType()),
    StructField("run_id", StringType()),
    StructField("tentativa", IntegerType()),
    StructField("workflow", StringType()),
    StructField("gatilho", StringType()),               # schedule | workflow_dispatch | local
    StructField("branch", StringType()),
    StructField("commit", StringType()),
    StructField("url_execucao", StringType()),
    # inicio
    StructField("ambiente", StringType()),
    StructField("parametro_modo", StringType()),
    StructField("parametro_ufs", StringType()),
    StructField("parametro_competencias", StringType()),
    # etapa
    StructField("modo", StringType()),
    StructField("status", StringType()),                # etapa: sucesso | erro; fim: success | failure | cancelled
    StructField("erro", StringType()),
    StructField("extrator", StringType()),
    StructField("ufs", ArrayType(StringType())),
    StructField("competencias", ArrayType(StringType())),
    StructField("novas", LongType()),
    StructField("republicadas", LongType()),
    StructField("sem_mudanca", LongType()),
    StructField("itens", ArrayType(ITEM)),
])


@dp.table(
    name="stage.execucoes_eventos",
    comment="Eventos das execuções de ingestão da ANS no GitHub Actions (inicio, etapa, fim), como chegaram.",
)
@dp.expect("evento_conhecido", "evento IN ('inicio', 'etapa', 'fim')")
@dp.expect("com_run_id", "run_id IS NOT NULL")
def execucoes_eventos():
    return (
        spark.readStream.format("cloudFiles")
        .option("cloudFiles.format", "json")
        .option("pathGlobFilter", "*.json")
        .schema(EVENTO)
        .load(LANDING_CONTROLE)
        .withColumn("registrado_em", F.to_timestamp("registrado_em"))
        .withColumn("dl_arquivo", F.col("_metadata.file_path"))
        .withColumn("dl_carregado_em", F.current_timestamp())
    )
