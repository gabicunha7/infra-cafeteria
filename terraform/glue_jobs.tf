# Tratamento bronze -> silver no Glue
#
# Fluxo:
#   EventBridge (cron) -> lambda extrair_* -> grava CSV em raw/bronze/<fonte>/
#   S3 ObjectCreated   -> lambda orquestrar-pipeline -> glue:StartJobRun
#   job tratar_*       -> grava CSVs em trusted/silver/<fonte>/
#   Glue SUCCEEDED     -> lambda orquestrar-pipeline -> crawler do trusted (Athena)
#                                                     + job tratar_gold (glue_gold.tf)
#
# Os scripts de tratamento (tratar_*.py) vem do mesmo repo de dados das lambdas
# (var.dados_repo / var.dados_ref) e ja tem o modo Glue (--BUCKET_RAW / --BUCKET_TRUSTED).

locals {
  glue_jobs = {
    tratar_clima = {
      script  = "tratar_openmeteo.py"
      prefixo = "bronze/clima/"
      # O tratamento do clima le TODOS os CSVs da bronze (um por dia, ~8.7k linhas cada)
      # e guarda em memoria; com 0.0625 DPU (1 GB) estoura em poucos meses. 1 DPU = 16 GB.
      max_capacity = 1
    }
    tratar_feriados = {
      script       = "tratar_feriados.py"
      prefixo      = "bronze/feriados/"
      max_capacity = 0.0625
    }
  }
}

# Bucket separado para os scripts: se ficassem no raw/trusted/client, os
# crawlers (que varrem o bucket inteiro) tentariam catalogar os .py.
# Criado pela AWS CLI como os outros (aws_s3_bucket falha no AWS Academy,
# veja o comentario no topo de s3.tf).
resource "terraform_data" "glue_scripts_bucket" {
  input = {
    name   = "${var.project_name}-glue-scripts-${random_string.bucket_suffix.result}"
    region = var.region
    python = var.python_cmd
    script = "${path.module}/scripts/s3_bucket.py"
  }

  provisioner "local-exec" {
    command = "${self.input.python} ${self.input.script} create ${self.input.name} ${self.input.region}"
  }

  provisioner "local-exec" {
    when    = destroy
    command = "${self.input.python} ${self.input.script} delete ${self.input.name}"
  }
}

resource "aws_s3_bucket_public_access_block" "glue_scripts" {
  bucket                  = terraform_data.glue_scripts_bucket.output.name
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

data "http" "glue_script" {
  for_each = local.glue_jobs

  url             = "https://raw.githubusercontent.com/${var.dados_repo}/${var.dados_ref}/${each.value.script}"
  request_headers = var.github_token != "" ? { Authorization = "token ${var.github_token}" } : {}

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Nao foi possivel baixar ${each.value.script} do GitHub (status ${self.status_code}). Confira dados_repo, dados_ref e se o arquivo foi enviado com push."
    }
  }
}

resource "aws_s3_object" "glue_script" {
  for_each = local.glue_jobs

  bucket       = terraform_data.glue_scripts_bucket.output.name
  key          = "scripts/${each.value.script}"
  content      = data.http.glue_script[each.key].response_body
  content_type = "text/x-python"
  etag         = md5(data.http.glue_script[each.key].response_body)
}

# Jobs Python Shell: os scripts sao Python puro + boto3 (sem Spark).
resource "aws_glue_job" "tratamento" {
  for_each = local.glue_jobs

  name         = "${var.project_name}-${replace(each.key, "_", "-")}"
  role_arn     = data.aws_iam_role.lab_role.arn
  glue_version = "3.0"
  max_capacity = each.value.max_capacity
  timeout      = 30 # minutos
  max_retries  = 1

  command {
    name            = "pythonshell"
    python_version  = "3.9"
    script_location = "s3://${terraform_data.glue_scripts_bucket.output.name}/${aws_s3_object.glue_script[each.key].key}"
  }

  default_arguments = {
    "--job-language"   = "python"
    "--BUCKET_RAW"     = terraform_data.s3_bucket["raw"].output.name
    "--BUCKET_TRUSTED" = terraform_data.s3_bucket["trusted"].output.name
  }

  # Um run por vez: os dois scripts sobrescrevem os mesmos arquivos da silver.
  execution_property {
    max_concurrent_runs = 1
  }

  tags = {
    Name  = "${var.project_name}-${replace(each.key, "_", "-")}"
    Stage = "bronze-para-silver"
  }
}

# Lambda que liga extracao -> Glue -> crawler

data "archive_file" "orquestrar_pipeline" {
  type        = "zip"
  source_file = "${path.module}/lambda_src/orquestrar_pipeline.py"
  output_path = "${local.lambda_build_dir}/orquestrar_pipeline.zip"
}

resource "aws_lambda_function" "orquestrar_pipeline" {
  function_name    = "${var.project_name}-orquestrar-pipeline"
  role             = data.aws_iam_role.lab_role.arn
  runtime          = "python3.12"
  architectures    = ["x86_64"]
  handler          = "orquestrar_pipeline.lambda_handler"
  filename         = data.archive_file.orquestrar_pipeline.output_path
  source_code_hash = data.archive_file.orquestrar_pipeline.output_base64sha256
  timeout          = 30
  memory_size      = 128

  environment {
    variables = {
      JOBS_POR_PREFIXO = jsonencode({ for k, j in local.glue_jobs : j.prefixo => aws_glue_job.tratamento[k].name })
      CRAWLER_TRUSTED  = aws_glue_crawler.data_lake["trusted"].name
      JOB_GOLD         = aws_glue_job.gold.name
      BUCKET_TRUSTED   = terraform_data.s3_bucket["trusted"].output.name
      GOLD_ENTRADAS    = jsonencode(local.gold_entradas)
    }
  }

  tags = {
    Name = "${var.project_name}-orquestrar-pipeline"
  }
}

# Gatilho 1: CSV novo na bronze (raw) -> orquestrador -> job do Glue
resource "aws_lambda_permission" "s3_raw_orquestrar" {
  statement_id   = "AllowS3RawInvoke"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.orquestrar_pipeline.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = "arn:aws:s3:::${terraform_data.s3_bucket["raw"].output.name}"
  source_account = data.aws_caller_identity.current.account_id
}

data "aws_caller_identity" "current" {}

# ATENCAO: o S3 aceita uma unica configuracao de notificacao por bucket.
# Qualquer outra notificacao do bucket raw precisa entrar neste mesmo recurso.
resource "aws_s3_bucket_notification" "raw_bronze" {
  bucket = terraform_data.s3_bucket["raw"].output.name

  dynamic "lambda_function" {
    for_each = local.glue_jobs
    content {
      id                  = "bronze-${lambda_function.key}"
      lambda_function_arn = aws_lambda_function.orquestrar_pipeline.arn
      events              = ["s3:ObjectCreated:*"]
      filter_prefix       = lambda_function.value.prefixo
      filter_suffix       = ".csv"
    }
  }

  depends_on = [aws_lambda_permission.s3_raw_orquestrar]
}

# Gatilho 2: job do Glue terminou com sucesso -> orquestrador -> crawler do trusted
resource "aws_cloudwatch_event_rule" "glue_job_sucesso" {
  name        = "${var.project_name}-glue-tratamento-sucesso"
  description = "Job bronze->silver concluido: atualiza o catalogo da camada silver"

  event_pattern = jsonencode({
    source      = ["aws.glue"]
    detail-type = ["Glue Job State Change"]
    detail = {
      jobName = [for j in aws_glue_job.tratamento : j.name]
      state   = ["SUCCEEDED"]
    }
  })
}

resource "aws_cloudwatch_event_target" "glue_job_sucesso" {
  rule = aws_cloudwatch_event_rule.glue_job_sucesso.name
  arn  = aws_lambda_function.orquestrar_pipeline.arn
}

resource "aws_lambda_permission" "eventbridge_glue_orquestrar" {
  statement_id  = "AllowEventBridgeGlueInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.orquestrar_pipeline.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.glue_job_sucesso.arn
}

output "glue_job_nomes" {
  description = "Jobs do Glue de tratamento bronze -> silver"
  value       = { for k, j in aws_glue_job.tratamento : k => j.name }
}

output "glue_scripts_bucket" {
  description = "Bucket com os scripts tratar_*.py usados pelos jobs do Glue"
  value       = terraform_data.glue_scripts_bucket.output.name
}
