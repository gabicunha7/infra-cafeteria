"""Orquestra o pipeline bronze -> silver do data lake da cafeteria.

Recebe dois tipos de evento:

1. S3 ObjectCreated no bucket raw (bronze/clima/ ou bronze/feriados/):
   a lambda de extracao acabou de gravar um CSV -> inicia o job do Glue
   correspondente (tratar_openmeteo.py / tratar_feriados.py).

2. EventBridge "Glue Job State Change" (SUCCEEDED) de um desses jobs:
   a silver foi atualizada no bucket trusted -> roda o crawler do trusted
   para o Athena enxergar as tabelas/particoes novas.
"""
from __future__ import annotations

import json
import os
import urllib.parse

import boto3

glue = boto3.client("glue")

# {"bronze/clima/": "cafeteria-tratar-clima", "bronze/feriados/": "cafeteria-tratar-feriados"}
JOBS_POR_PREFIXO: dict = json.loads(os.environ["JOBS_POR_PREFIXO"])
CRAWLER_TRUSTED = os.environ.get("CRAWLER_TRUSTED", "")


def iniciar_job(job: str, chave: str) -> dict:
    try:
        run = glue.start_job_run(JobName=job, Arguments={"--ARQUIVO_ORIGEM": chave})
        print(f"[SUCESSO] Job {job} iniciado (run {run['JobRunId']}) por s3 key {chave}")
        return {"job": job, "run_id": run["JobRunId"]}
    except glue.exceptions.ConcurrentRunsExceededException:
        # O job ja esta rodando; como ele le toda a bronze, o proximo ciclo pega este arquivo.
        print(f"[AVISO] Job {job} ja esta em execucao; arquivo {chave} sera tratado na proxima execucao.")
        return {"job": job, "run_id": None, "motivo": "ja_em_execucao"}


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
    # 2) Job do Glue terminou com sucesso -> atualiza o catalogo da silver
    if event.get("source") == "aws.glue":
        detalhe = event.get("detail", {})
        print(f"[INFO] Glue job {detalhe.get('jobName')} -> {detalhe.get('state')}")
        return iniciar_crawler()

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
