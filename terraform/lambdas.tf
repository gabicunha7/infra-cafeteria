variable "dados_repo" {
  description = "Repositorio GitHub com o codigo Python das lambdas"
  type        = string
  default     = "santanalucasrod/Base-de-dados-Grupo-8"
}

variable "dados_ref" {
  description = "Branch, tag ou commit do repo de dados a baixar. 'main' = sempre o ultimo commit."
  type        = string
  default     = "main"
}

variable "github_token" {
  description = "Token do GitHub, se repo privado"
  type        = string
  default     = ""
  sensitive   = true
}

locals {
  lambda_arquivos = ["extrair_feriados.py", "extrair_openmeteo.py", "s3_utils.py"]

  lambdas = {
    extrair_feriados  = "extrair_feriados"
    extrair_openmeteo = "extrair_openmeteo"
  }

  # .terraform/ ja esta no .gitignore
  lambda_build_dir = "${path.module}/.terraform/lambda-build"
}

# Baixa os .py do GitHub
data "http" "codigo" {
  for_each = toset(local.lambda_arquivos)

  url             = "https://raw.githubusercontent.com/${var.dados_repo}/${var.dados_ref}/${each.value}"
  request_headers = var.github_token != "" ? { Authorization = "token ${var.github_token}" } : {}

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Nao foi possivel baixar ${each.value} do GitHub (status ${self.status_code}). Confira dados_repo, dados_ref e se o arquivo foi enviado com push."
    }
  }
}

# Layer com as dependencias (requests e afins)
data "archive_file" "lambda_layer" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_layer"
  output_path = "${local.lambda_build_dir}/layer.zip"
  excludes    = ["**/__pycache__/**", "**/*.pyc"]
}

resource "aws_lambda_layer_version" "extracao_deps" {
  layer_name               = "${var.project_name}-extracao-deps"
  filename                 = data.archive_file.lambda_layer.output_path
  source_code_hash         = data.archive_file.lambda_layer.output_base64sha256
  compatible_runtimes      = ["python3.12"]
  compatible_architectures = ["x86_64"]
}

# Um zip por lambda: o script dela + s3_utils.py
data "archive_file" "lambda" {
  for_each    = local.lambdas
  type        = "zip"
  output_path = "${local.lambda_build_dir}/${each.key}.zip"

  source {
    content  = data.http.codigo["${each.value}.py"].response_body
    filename = "${each.value}.py"
  }
  source {
    content  = data.http.codigo["s3_utils.py"].response_body
    filename = "s3_utils.py"
  }
}

resource "aws_lambda_function" "extracao" {
  for_each = local.lambdas

  function_name    = "${var.project_name}-${replace(each.key, "_", "-")}"
  role             = data.aws_iam_role.lab_role.arn
  runtime          = "python3.12"
  architectures    = ["x86_64"]
  handler          = "${each.value}.lambda_handler"
  filename         = data.archive_file.lambda[each.key].output_path
  source_code_hash = data.archive_file.lambda[each.key].output_base64sha256
  layers           = [aws_lambda_layer_version.extracao_deps.arn]
  timeout          = 120
  memory_size      = 256

  # s3_utils.encontrar_bucket_raw() usa BUCKET_RAW antes de procurar por nome,
  # assim a lambda grava sempre no raw deste stack (e dispara o Glue via S3).
  environment {
    variables = {
      BUCKET_RAW = terraform_data.s3_bucket["raw"].output.name
    }
  }

  tags = {
    Name = "${var.project_name}-${replace(each.key, "_", "-")}"
  }
}

output "lambda_extracao_nomes" {
  description = "Nomes das lambdas de extracao (feriados e clima)"
  value       = { for k, f in aws_lambda_function.extracao : k => f.function_name }
}
