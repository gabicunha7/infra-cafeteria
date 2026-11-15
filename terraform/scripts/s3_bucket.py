#!/usr/bin/env python3
"""Cria ou apaga um bucket S3 usando a AWS CLI.

Usado pelo terraform_data.s3_bucket (s3.tf). Existe porque o AWS Academy nega
s3:GetBucketObjectLockConfiguration, chamada que o resource aws_s3_bucket do
provider AWS faz em toda leitura.

Uso:
    python s3_bucket.py create <nome-do-bucket> <regiao>
    python s3_bucket.py delete <nome-do-bucket>
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

AWS = shutil.which("aws")


def aws(*args, check=True):
    result = subprocess.run([AWS, *args, "--output", "json"], capture_output=True, text=True)
    if check and result.returncode != 0:
        sys.stderr.write(f"[s3_bucket] falhou: aws {' '.join(args)}\n{result.stderr}")
        sys.exit(result.returncode or 1)
    return result


def bucket_exists(bucket):
    return aws("s3api", "head-bucket", "--bucket", bucket, check=False).returncode == 0


def create(bucket, region):
    if bucket_exists(bucket):
        print(f"[s3_bucket] {bucket} ja existe - reaproveitando")
        return
    args = ["s3api", "create-bucket", "--bucket", bucket, "--region", region]
    if region != "us-east-1":
        args += ["--create-bucket-configuration", f"LocationConstraint={region}"]
    aws(*args)
    aws("s3api", "wait", "bucket-exists", "--bucket", bucket)
    print(f"[s3_bucket] {bucket} criado")


def delete(bucket):
    if not bucket_exists(bucket):
        print(f"[s3_bucket] {bucket} nao existe - nada a apagar")
        return

    # Versionamento esta ligado: e preciso apagar todas as versoes e delete
    # markers, senao o delete-bucket falha com BucketNotEmpty.
    while True:
        listing = aws("s3api", "list-object-versions", "--bucket", bucket, "--max-items", "500")
        data = json.loads(listing.stdout or "{}")
        objects = [
            {"Key": o["Key"], "VersionId": o["VersionId"]}
            for o in (data.get("Versions") or []) + (data.get("DeleteMarkers") or [])
        ]
        if not objects:
            break
        for i in range(0, len(objects), 500):
            chunk = {"Objects": objects[i:i + 500], "Quiet": True}
            fd, path = tempfile.mkstemp(suffix=".json")
            try:
                with os.fdopen(fd, "w") as f:
                    json.dump(chunk, f)
                aws("s3api", "delete-objects", "--bucket", bucket, "--delete", f"file://{path}")
            finally:
                os.remove(path)

    aws("s3api", "delete-bucket", "--bucket", bucket)
    print(f"[s3_bucket] {bucket} apagado")


def main():
    if AWS is None:
        sys.exit("[s3_bucket] AWS CLI ('aws') nao encontrada no PATH")
    if len(sys.argv) < 3 or sys.argv[1] not in ("create", "delete"):
        sys.exit(__doc__)
    action, bucket = sys.argv[1], sys.argv[2]
    if action == "create":
        if len(sys.argv) < 4:
            sys.exit("[s3_bucket] uso: create <bucket> <regiao>")
        create(bucket, sys.argv[3])
    else:
        delete(bucket)


if __name__ == "__main__":
    main()
