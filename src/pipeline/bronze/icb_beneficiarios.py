"""Bronze do consolidado de beneficiários da ANS (pda-024).

Regras desta camada:
- Lê da landing apenas pastas versao=N; arquivos fora desse padrão são ignorados.
- Append-only: cada competência/UF/versão entra uma vez. Republicação da ANS
  chega como versão nova; a escolha da versão vigente é feita na silver.
- Tudo como STRING, exatamente como veio. Nenhum tipo é inferido aqui: códigos
  como CNPJ (zero à esquerda) e CD_PLANO ('040-0638') quebrariam numa inferência.
- Colunas de metadados de carga com prefixo dl_.
- Só aceita competências a partir de competencia_inicial (variável do bundle):
  dev trabalha com um recorte, prd com o histórico completo. Arquivos anteriores
  são lidos e descartados, e o Auto Loader os marca como processados: baixar a
  variável depois exige full refresh desta tabela.
"""
from pyspark import pipelines as dp
from pyspark.sql import functions as F

LANDING_ICB = spark.conf.get("landing_icb")
COMPETENCIA_INICIAL = spark.conf.get("competencia_inicial")   # AAAAMM


@dp.table(
    name="icb_beneficiarios",
    comment="Consolidado de beneficiários da ANS como veio da origem, uma linha por linha do CSV, todas as versões.",
    table_properties={
        "delta.enableRowTracking": "true",      # recomendado para refresh incremental das MVs a jusante
        "delta.enableDeletionVectors": "true",
    },
)
def icb_beneficiarios():
    return (
        spark.readStream.format("cloudFiles")
        .option("cloudFiles.format", "csv")
        .option("header", "true")
        .option("sep", ";")
        .option("encoding", "UTF-8")              # o arquivo é UTF-8; ver nota sobre o Excel no README
        .option("cloudFiles.inferColumnTypes", "false")
        .option("pathGlobFilter", "*.csv")        # ignora o manifesto.json (e o _manifest.json legado)
        .load(f"{LANDING_ICB}/competencia=*/uf=*/versao=*/")
        # partições inferidas do caminho, se houver, são substituídas pelas colunas dl_ abaixo
        .drop("competencia", "uf", "versao")
        .withColumn("dl_arquivo", F.col("_metadata.file_path"))
        .withColumn("dl_arquivo_modificado_em", F.col("_metadata.file_modification_time"))
        .withColumn("dl_competencia", F.regexp_extract("dl_arquivo", r"competencia=(\d{6})", 1))
        .withColumn("dl_uf", F.regexp_extract("dl_arquivo", r"uf=([A-Z]{2})", 1))
        .withColumn("dl_versao", F.regexp_extract("dl_arquivo", r"versao=(\d+)", 1).cast("int"))
        .withColumn("dl_carregado_em", F.current_timestamp())
        # Recorte do ambiente. Comparação de texto funciona porque AAAAMM tem largura fixa.
        .filter(F.col("dl_competencia") >= F.lit(COMPETENCIA_INICIAL))
    )
