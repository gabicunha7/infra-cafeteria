"""Orquestra o pipeline bronze -> silver do data lake da cafeteria.

Recebe dois tipos de evento:

1. S3 ObjectCreated no bucket raw (bronze/clima/ ou bronze/feriados/):
   a lambda de extracao acabou de gravar um CSV -> inicia o job do Glue
   correspondente (tratar_openmeteo.py / tratar_feriados.py).

2. EventBridge "Glue Job State Change" (SUCCEEDED) de um desses jobs:
   a silver foi atualizada no bucket trusted -> roda o crawler do trusted
   para o Athena enxergar as tabelas/particoes novas e o job tratar_gold
   (silver + pedidos do MySQL -> gold no bucket client, lida pelo Grafana).
   O gold so e iniciado quando as duas silvers que ele le (calendario e
   clima_diario) ja existem: na carga inicial os jobs de feriados e clima
   terminam em momentos diferentes, e o gold rodaria sem uma delas.
"""
from __future__ import annotations

import json
import os
import urllib.parse

import boto3

glue = boto3.client("glue")
s3 = boto3.client("s3")

# {"bronze/clima/": "cafeteria-tratar-clima", "bronze/feriados/": "cafeteria-tratar-feriados"}
JOBS_POR_PREFIXO: dict = json.loads(os.environ["JOBS_POR_PREFIXO"])
CRAWLER_TRUSTED = os.environ.get("CRAWLER_TRUSTED", "")
JOB_GOLD = os.environ.get("JOB_GOLD", "")
BUCKET_TRUSTED = os.environ.get("BUCKET_TRUSTED", "")
# ["silver/calendario/calendario_silver.csv", "silver/clima_diario/clima_diario_silver.csv"]
GOLD_ENTRADAS: list = json.loads(os.environ.get("GOLD_ENTRADAS", "[]"))


def iniciar_job(job: str, chave: str | None = None) -> dict:
    origem = f"s3 key {chave}" if chave else "silver atualizada"
    try:
        argumentos = {"--ARQUIVO_ORIGEM": chave} if chave else {}
        run = glue.start_job_run(JobName=job, Arguments=argumentos)
        print(f"[SUCESSO] Job {job} iniciado (run {run['JobRunId']}) por {origem}")
        return {"job": job, "run_id": run["JobRunId"]}
    except glue.exceptions.ConcurrentRunsExceededException:
        # O job ja esta rodando; como ele le tudo de novo, o proximo ciclo pega a mudanca.
        print(f"[AVISO] Job {job} ja esta em execucao; {origem} sera tratado na proxima execucao.")
        return {"job": job, "run_id": None, "motivo": "ja_em_execucao"}


def entradas_gold_faltando() -> list:
    faltando = []
    for chave in GOLD_ENTRADAS:
        try:
            s3.head_object(Bucket=BUCKET_TRUSTED, Key=chave)
        except s3.exceptions.ClientError:
            faltando.append(chave)
    return faltando


def iniciar_gold() -> dict:
    faltando = entradas_gold_faltando()
    if faltando:
        # O outro job da silver ainda nao terminou; quando terminar, chega outro evento aqui.
        print(f"[INFO] Gold aguardando a silver: falta {faltando} em s3://{BUCKET_TRUSTED}/")
        return {"job": JOB_GOLD, "run_id": None, "motivo": "silver_incompleta", "faltando": faltando}
    return iniciar_job(JOB_GOLD)


def iniciar_crawler() -> dict:
    if not CRAWLER_TRUSTED:
        return {"crawler": None}
    try:
        glue.start_crawler(Name=CRAWLER_TRUSTED)
        print(f"[SUCESSO] Crawler {CRAWLER_TRUSTED} iniciado")
        return {"crawler": CRAWLER_TRUSTED, "iniciado": True}
    except glue.exceptions.CrawlerRunningException:
        print(f"[AVISO] Crawler {CRAWLER_TRUSTED} ja esta rodando")
        return {"crawler": CRAWLER_TRUSTED, "iniciado": False}


def lambda_handler(event, context):
    # 2) Job bronze -> silver terminou com sucesso -> atualiza o catalogo da silver
    #    e recalcula a gold (a regra do EventBridge so casa os jobs da silver,
    #    entao o sucesso do proprio tratar_gold nao chega aqui).
    if event.get("source") == "aws.glue":
        detalhe = event.get("detail", {})
        print(f"[INFO] Glue job {detalhe.get('jobName')} -> {detalhe.get('state')}")
        resultado = iniciar_crawler()
        if JOB_GOLD:
            resultado["gold"] = iniciar_gold()
        return resultado

    # 1) Arquivo novo na bronze -> dispara o tratamento
    resultados, ja_disparados = [], set()
    for registro in event.get("Records", []):
        chave = urllib.parse.unquote_plus(registro["s3"]["object"]["key"])
        job = next((j for prefixo, j in JOBS_POR_PREFIXO.items() if chave.startswith(prefixo)), None)
        if job is None:
            print(f"[INFO] Ignorando {chave}: nenhum job mapeado para esse prefixo")
            continue
        if job in ja_disparados:
            continue
        ja_disparados.add(job)
        resultados.append(iniciar_job(job, chave))

    return {"statusCode": 200, "disparos": resultados}
