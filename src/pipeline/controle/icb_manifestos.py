"""Manifestos da landing do consolidado de beneficiários (pda-024).

O extrator grava manifesto.json como ÚLTIMO arquivo de cada pasta versao=N (ver
extracao/ans_icb.py): sem ele a versão está incompleta. O campo "linhas" é a contagem
de linhas de dados do CSV feita na extração, antes do upload.

Esta tabela leva essa contagem para dentro do pipeline, para a reconciliação
manifesto x bronze (src/pipeline/qualidade/reconciliacao_icb.sql) rodar como
expectation, sem read_files numa materialized view. Fonte em arquivo obrigaria a
reconciliação a recomputar em toda atualização; tabela Delta deixa ela em NO_OP
quando nada mudou.

Mesmas regras da bronze: competência, UF e versão vêm do CAMINHO (colunas dl_), e
só entram competências a partir de competencia_inicial.
"""
from pyspark import pipelines as dp
from pyspark.sql import functions as F
from pyspark.sql.types import LongType, StringType, StructField, StructType

LANDING_ICB = spark.conf.get("landing_icb")
COMPETENCIA_INICIAL = spark.conf.get("competencia_inicial")   # AAAAMM

# Só os campos usados. competencia, uf e versao também existem no JSON, mas valem
# os do caminho, como na bronze.
MANIFESTO = StructType([
    StructField("arquivo", StringType()),
    StructField("linhas", LongType()),
    StructField("sha256_zip", StringType()),
    StructField("extrator", StringType()),
    StructField("baixado_em", StringType()),            # ISO 8601 UTC
])


@dp.table(
    name="stage.icb_manifestos",
    comment="Manifestos da landing do consolidado de beneficiários: uma linha por competência, UF e versão, com as linhas contadas na extração.",
)
@dp.expect_or_fail("linhas_informadas", "linhas IS NOT NULL AND linhas > 0")
def icb_manifestos():
    return (
        spark.readStream.format("cloudFiles")
        .option("cloudFiles.format", "json")
        .option("multiLine", "true")                 # o manifesto é gravado com indent
        .option("pathGlobFilter", "manifesto.json")
        .schema(MANIFESTO)
        .load(f"{LANDING_ICB}/competencia=*/uf=*/versao=*/")
        .drop("competencia", "uf", "versao")
        .withColumn("baixado_em", F.to_timestamp("baixado_em"))
        .withColumn("dl_arquivo", F.col("_metadata.file_path"))
        .withColumn("dl_competencia", F.regexp_extract("dl_arquivo", r"competencia=(\d{6})", 1))
        .withColumn("dl_uf", F.regexp_extract("dl_arquivo", r"uf=([A-Z]{2})", 1))
        .withColumn("dl_versao", F.regexp_extract("dl_arquivo", r"versao=(\d+)", 1).cast("int"))
        .withColumn("dl_carregado_em", F.current_timestamp())
        .filter(F.col("dl_competencia") >= F.lit(COMPETENCIA_INICIAL))
    )
