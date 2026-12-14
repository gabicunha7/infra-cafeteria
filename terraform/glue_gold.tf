# Tratamento silver -> gold no Glue (dashboard da gerencia no Grafana)
#
# Fluxo:
#   job tratar_* (bronze -> silver) SUCCEEDED -> lambda orquestrar-pipeline
#       -> crawler do trusted + job tratar_gold
#   job tratar_gold: le pedidos do MySQL (instancia db) + silver (trusted/silver/)
#       -> grava client/gold/dashboard_gerencia/dashboard_gerencia.csv
#   Athena: tabela dashboard_gerencia (criada aqui, sem crawler) -> Grafana
#
# O script tratar_gold.py vem do repo de dados (var.dados_repo / var.dados_ref) e
# ja tem o modo Glue (--BUCKET_TRUSTED / --BUCKET_REFINED / --MYSQL_*).

variable "gold_mysql_user" {
  description = "Usuario do MySQL que o job tratar_gold usa para ler os pedidos (precisa de SELECT em pedido e status)"
  type        = string
  default     = "developer"
}

# Senha do "developer": a mesma BACK_DB_PASSWORD que o Ansible usa (exportada uma
# vez no terminal, passo 3 do README). O Terraform nao le variaveis de ambiente
# arbitrarias, entao o data "external" roda um script que so devolve o valor dela.
data "external" "back_db_password" {
  program = [var.python_cmd, "${path.module}/scripts/ler_env.py"]
  query   = { nome = "BACK_DB_PASSWORD" }

  lifecycle {
    postcondition {
      condition     = self.result.valor != ""
      error_message = "BACK_DB_PASSWORD vazia. Exporte a senha do usuario developer do MySQL no mesmo terminal antes do terraform apply (passo 3 do README)."
    }
  }
}

locals {
  gold_tabela  = "dashboard_gerencia"
  gold_prefixo = "gold/${local.gold_tabela}/"
  gold_bucket  = terraform_data.s3_bucket["client"].output.name

  # Silvers que o tratar_gold.py le (SILVER no script). O orquestrador so inicia o
  # gold quando as duas existem no trusted.
  gold_entradas = [
    "silver/calendario/calendario_silver.csv",
    "silver/clima_diario/clima_diario_silver.csv",
  ]

  # Mesma ordem de COLUNAS no tratar_gold.py. Tudo string: o CSV mistura secoes
  # com colunas vazias e as consultas da dashboard convertem com TRY_CAST.
  gold_colunas = [
    "secao", "ordem", "rotulo", "dias_com", "dias_sem", "pedidos_com", "pedidos_sem", "pedidos_a_mais",
    "diferenca", "margem", "util_sem_chuva", "util_com_chuva", "feriado", "fds_sem_chuva", "fds_com_chuva",
    "dif_chuva_util", "dif_chuva_fds", "dif_feriado", "texto", "detalhe",
  ]
}

data "http" "glue_script_gold" {
  url             = "https://raw.githubusercontent.com/${var.dados_repo}/${var.dados_ref}/tratar_gold.py"
  request_headers = var.github_token != "" ? { Authorization = "token ${var.github_token}" } : {}

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Nao foi possivel baixar tratar_gold.py do GitHub (status ${self.status_code}). Confira dados_repo, dados_ref e se o arquivo foi enviado com push."
    }
  }
}

resource "aws_s3_object" "glue_script_gold" {
  bucket       = terraform_data.glue_scripts_bucket.output.name
  key          = "scripts/tratar_gold.py"
  content      = data.http.glue_script_gold.response_body
  content_type = "text/x-python"
  etag         = md5(data.http.glue_script_gold.response_body)
}

# O job precisa alcancar o MySQL (subnet privada), entao roda dentro da VPC por
# uma conexao NETWORK. A subnet private_db sai pela NAT, que da acesso ao S3,
# aos endpoints do Glue e ao PyPI (--additional-python-modules).
resource "aws_security_group" "glue" {
  name        = "${var.project_name}-glue"
  description = "ENIs dos jobs do Glue que rodam dentro da VPC"
  vpc_id      = aws_vpc.this.id

  # Exigido pelo Glue: as ENIs do job conversam entre si.
  ingress {
    description = "Self-reference exigido pelo Glue"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    self        = true
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-glue" }
}

resource "aws_glue_connection" "vpc_db" {
  name            = "${var.project_name}-vpc-db"
  connection_type = "NETWORK"

  physical_connection_requirements {
    availability_zone      = aws_subnet.private_db.availability_zone
    subnet_id              = aws_subnet.private_db.id
    security_group_id_list = [aws_security_group.glue.id]
  }
}

resource "aws_glue_job" "gold" {
  name         = "${var.project_name}-tratar-gold"
  role_arn     = data.aws_iam_role.lab_role.arn
  glue_version = "3.0"
  max_capacity = 0.0625 # ~20 linhas de saida e poucos milhares de pedidos: 1 GB sobra
  timeout      = 15     # minutos
  max_retries  = 1
  connections  = [aws_glue_connection.vpc_db.name]

  command {
    name            = "pythonshell"
    python_version  = "3.9"
    script_location = "s3://${terraform_data.glue_scripts_bucket.output.name}/${aws_s3_object.glue_script_gold.key}"
  }

  default_arguments = {
    "--job-language" = "python"
    # pandas vem no library-set "analytics"; pymysql e instalado do PyPI pela NAT.
    "library-set"                 = "analytics"
    "--additional-python-modules" = "pymysql==1.1.1"
    "--BUCKET_TRUSTED"            = terraform_data.s3_bucket["trusted"].output.name
    "--BUCKET_REFINED"            = local.gold_bucket
    "--MYSQL_HOST"                = aws_instance.db.private_ip
    "--MYSQL_PORT"                = tostring(var.db_port)
    "--MYSQL_USER"                = var.gold_mysql_user
    "--MYSQL_PASSWORD"            = sensitive(data.external.back_db_password.result.valor)
    "--MYSQL_DATABASE"            = "cafeteria"
  }

  # Um run por vez: sobrescreve sempre o mesmo CSV.
  execution_property {
    max_concurrent_runs = 1
  }

  tags = {
    Name  = "${var.project_name}-tratar-gold"
    Stage = "silver-para-gold"
  }
}

# Tabela do Athena criada direto no catalogo (sem crawler): o esquema e fixo e o
# nome precisa ser "dashboard_gerencia", que e o que as consultas do
# dashboard_cliente_aws.json usam.
resource "aws_glue_catalog_table" "gold_dashboard_gerencia" {
  name          = local.gold_tabela
  database_name = aws_glue_catalog_database.cafeteria.name
  table_type    = "EXTERNAL_TABLE"
  description   = "Camada gold: um painel por linha (coluna secao) da dashboard da gerencia. Gerada pelo job ${aws_glue_job.gold.name}."

  parameters = {
    EXTERNAL                 = "TRUE"
    classification           = "csv"
    "skip.header.line.count" = "1"
  }

  storage_descriptor {
    location      = "s3://${local.gold_bucket}/${local.gold_prefixo}"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.lazy.LazySimpleSerDe"
      parameters = {
        "field.delim"          = ","
        "serialization.format" = ","
      }
    }

    dynamic "columns" {
      for_each = local.gold_colunas
      content {
        name = columns.value
        type = "string"
      }
    }
  }
}

output "glue_job_gold" {
  description = "Job do Glue silver -> gold (rode na hora com: aws glue start-job-run --job-name <nome>)"
  value       = aws_glue_job.gold.name
}

output "gold_location" {
  description = "Onde o job grava o CSV gold lido pelo Athena/Grafana"
  value       = "s3://${local.gold_bucket}/${local.gold_prefixo}"
}
