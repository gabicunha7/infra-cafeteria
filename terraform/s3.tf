# Buckets de tratamento de dados (raw -> trusted -> client)
#
# POR QUE OS BUCKETS NAO SAO "aws_s3_bucket":
# O AWS Academy (role voclabs) tem uma SCP que nega explicitamente
# s3:GetBucketObjectLockConfiguration. O resource aws_s3_bucket do provider
# AWS 5.x chama essa API toda vez que le o bucket (inclusive logo apos o
# create), entao o apply sempre falha com 403 - e, na recriacao de um bucket
# "tainted", o Terraform ainda entra em panic ("ObjectStatus(0)") e corrompe
# o state. Retry/parallelism nao resolvem: e um deny explicito.
#
# Solucao: o bucket em si e criado/apagado pela AWS CLI (scripts/s3_bucket.py),
# controlado por um terraform_data. Todo o resto (versionamento, criptografia,
# public access block, CORS, policy, lifecycle) continua sendo recurso
# Terraform normal - esses recursos usam outras APIs, que o Academy permite.
#
# Requisitos na maquina que roda o terraform: AWS CLI configurada e Python
# (comando definido em var.python_cmd).

resource "random_string" "bucket_suffix" {
  length  = 8
  lower   = true
  upper   = false
  numeric = true
  special = false
}

locals {
  s3_buckets = {
    for s in var.s3_bucket_names :
    s => "${var.project_name}-${s}-${random_string.bucket_suffix.result}"
  }
}

resource "terraform_data" "s3_bucket" {
  for_each = local.s3_buckets

  # Tudo que o provisioner de destroy precisa tem que estar em self.input
  # (provisioners "when = destroy" so podem referenciar self).
  input = {
    name   = each.value
    region = var.region
    python = var.python_cmd
    script = "${path.module}/scripts/s3_bucket.py"
  }

  # Cria o bucket (se ja existir e for seu, so reaproveita).
  provisioner "local-exec" {
    command = "${self.input.python} ${self.input.script} create ${self.input.name} ${self.input.region}"
  }

  # Esvazia (todas as versoes) e apaga o bucket no terraform destroy.
  provisioner "local-exec" {
    when    = destroy
    command = "${self.input.python} ${self.input.script} delete ${self.input.name}"
  }
}

resource "aws_s3_bucket_versioning" "data" {
  for_each = terraform_data.s3_bucket

  bucket = each.value.output.name
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  for_each = terraform_data.s3_bucket

  bucket = each.value.output.name
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Por padrao os buckets ficam privados, sem acesso externo.
resource "aws_s3_bucket_public_access_block" "data" {
  for_each = terraform_data.s3_bucket

  bucket                  = each.value.output.name
  block_public_acls       = !var.s3_buckets_public
  ignore_public_acls      = !var.s3_buckets_public
  block_public_policy     = !var.s3_buckets_public
  restrict_public_buckets = !var.s3_buckets_public
}

resource "aws_s3_bucket_policy" "public_rw" {
  for_each = var.s3_buckets_public ? terraform_data.s3_bucket : {}

  bucket = each.value.output.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicReadWriteAccess"
      Effect    = "Allow"
      Principal = "*"
      Action    = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      Resource  = "arn:aws:s3:::${each.value.output.name}/*"
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.data]
}

# CORS em todos os buckets (raw, trusted, client). O backend responde
# /api/produtos/{id}/imagem com um redirect para uma URL pre-assinada do S3 e o
# front acessa o bucket direto do navegador (XMLHttpRequest); sem estes headers
# o navegador bloqueia a resposta ("No Access-Control-Allow-Origin").
resource "aws_s3_bucket_cors_configuration" "data" {
  for_each = terraform_data.s3_bucket

  bucket = each.value.output.name

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["GET", "HEAD", "PUT", "POST"]
    allowed_origins = ["*"]
    expose_headers  = []
  }
}
