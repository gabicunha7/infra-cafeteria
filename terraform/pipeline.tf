# ---------------------------------------------------------------------------
# Pipeline de dados do Kento Cafe (Glue) + tabela que a dashboard da gerencia le
#
#   extrair_feriados  -+-> tratar_feriados  -+
#                      |                     +-> tratar_gold -> s3://<client>/gold/dashboard_gerencia/
#   extrair_openmeteo -+-> tratar_openmeteo -+        (le os pedidos do MySQL da instancia db)
#
# Os 5 scripts vem do repositorio Base-de-dados-Grupo-8 (var.dados_repo_path) e
# rodam como jobs Python shell 3.9 com o conjunto "analytics" de bibliotecas, que
# ja traz pandas, PyMySQL, requests e boto3 (nada para instalar).
#
# O workflow roda todo dia (var.pipeline_cron). Para rodar na hora, use
# ./rodar-pipeline.sh nesta pasta.
# ---------------------------------------------------------------------------

locals {
  bucket_raw     = aws_s3_bucket.data["raw"].bucket
  bucket_trusted = aws_s3_bucket.data["trusted"].bucket
  bucket_client  = aws_s3_bucket.data["client"].bucket

  prefixo_scripts = "glue-scripts"

  scripts_pipeline = toset([
    "extrair_feriados.py",
    "extrair_openmeteo.py",
    "tratar_feriados.py",
    "tratar_openmeteo.py",
    "tratar_gold.py",
    "s3_utils.py",
  ])

  # colunas do dados/gold/dashboard_gerencia.csv (mesma ordem do tratar_gold.py)
  colunas_dashboard_gerencia = [
    "secao", "ordem", "rotulo", "dias_com", "dias_sem", "pedidos_com", "pedidos_sem",
    "pedidos_a_mais", "diferenca", "margem", "util_sem_chuva", "util_com_chuva", "feriado",
    "fds_sem_chuva", "fds_com_chuva", "dif_chuva_util", "dif_chuva_fds", "dif_feriado",
    "texto", "detalhe",
  ]
}

# Senhas geradas aqui (sem nada fixo no repositorio). O gen_inventory.py passa
# para o Ansible, que cria os usuarios no MySQL e sobe o Grafana com elas.
resource "random_password" "pipeline_db" {
  length  = 24
  special = false
}

resource "random_password" "grafana_db" {
  length  = 24
  special = false
}

resource "random_password" "grafana_admin" {
  length  = 20
  special = false
}

# --- scripts no S3 ---------------------------------------------------------
resource "aws_s3_object" "scripts_pipeline" {
  for_each = local.scripts_pipeline

  bucket = local.bucket_raw
  key    = "${local.prefixo_scripts}/${each.value}"
  source = "${var.dados_repo_path}/${each.value}"
  etag   = filemd5("${var.dados_repo_path}/${each.value}")
}

# --- rede do job que le o MySQL ---------------------------------------------
# O Glue exige um security group que libere todo TCP para ele mesmo.
resource "aws_security_group" "glue" {
  name        = "${var.project_name}-glue"
  description = "Jobs do Glue dentro da VPC (tratar_gold le o MySQL)"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "Exigencia do Glue: todo TCP entre os proprios workers"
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

# Coloca o job na subnet privada do banco. A saida para o S3 vai pelo NAT
# (route table "private").
resource "aws_glue_connection" "vpc_db" {
  name            = "${var.project_name}-vpc-db"
  connection_type = "NETWORK"

  physical_connection_requirements {
    availability_zone      = aws_subnet.private_db.availability_zone
    subnet_id              = aws_subnet.private_db.id
    security_group_id_list = [aws_security_group.glue.id]
  }
}

# --- jobs ------------------------------------------------------------------
locals {
  jobs_pipeline = {
    extrair_feriados = {
      argumentos = {
        "--BUCKET_RAW"      = local.bucket_raw
        "--extra-py-files"  = "s3://${local.bucket_raw}/${local.prefixo_scripts}/s3_utils.py"
      }
      conexoes = []
    }
    extrair_openmeteo = {
      argumentos = {
        "--BUCKET_RAW"      = local.bucket_raw
        "--extra-py-files"  = "s3://${local.bucket_raw}/${local.prefixo_scripts}/s3_utils.py"
      }
      conexoes = []
    }
    tratar_feriados = {
      argumentos = {
        "--BUCKET_RAW"     = local.bucket_raw
        "--BUCKET_TRUSTED" = local.bucket_trusted
      }
      conexoes = []
    }
    tratar_openmeteo = {
      argumentos = {
        "--BUCKET_RAW"     = local.bucket_raw
        "--BUCKET_TRUSTED" = local.bucket_trusted
      }
      conexoes = []
    }
    tratar_gold = {
      argumentos = {
        "--BUCKET_TRUSTED"  = local.bucket_trusted
        "--BUCKET_REFINED"  = local.bucket_client
        "--MYSQL_HOST"      = aws_instance.db.private_ip
        "--MYSQL_PORT"      = tostring(var.db_port)
        "--MYSQL_USER"      = "pipeline"
        "--MYSQL_PASSWORD"  = random_password.pipeline_db.result
        "--MYSQL_DATABASE"  = "cafeteria"
      }
      conexoes = [aws_glue_connection.vpc_db.name]
    }
  }
}

resource "aws_glue_job" "pipeline" {
  for_each = local.jobs_pipeline

  name         = "${var.project_name}-${replace(each.key, "_", "-")}"
  role_arn     = data.aws_iam_role.lab_role.arn
  max_capacity = 0.0625
  timeout      = 15
  max_retries  = 0
  connections  = each.value.conexoes

  command {
    name            = "pythonshell"
    python_version  = "3.9"
    script_location = "s3://${local.bucket_raw}/${local.prefixo_scripts}/${each.key}.py"
  }

  default_arguments = merge(
    {
      "library-set"  = "analytics"
      "--job-language" = "python"
    },
    each.value.argumentos,
  )

  depends_on = [aws_s3_object.scripts_pipeline]

  tags = { Name = "${var.project_name}-${each.key}" }
}

# --- orquestracao diaria ---------------------------------------------------
resource "aws_glue_workflow" "pipeline" {
  name        = "${var.project_name}-pipeline"
  description = "Extrai feriados e clima, trata (silver) e gera o gold da dashboard da gerencia"
}

resource "aws_glue_trigger" "inicio" {
  name          = "${var.project_name}-pipeline-inicio"
  workflow_name = aws_glue_workflow.pipeline.name
  type          = "SCHEDULED"
  schedule      = var.pipeline_cron

  actions {
    job_name = aws_glue_job.pipeline["extrair_feriados"].name
  }
  actions {
    job_name = aws_glue_job.pipeline["extrair_openmeteo"].name
  }
}

resource "aws_glue_trigger" "tratar_feriados" {
  name          = "${var.project_name}-pipeline-tratar-feriados"
  workflow_name = aws_glue_workflow.pipeline.name
  type          = "CONDITIONAL"

  predicate {
    conditions {
      job_name = aws_glue_job.pipeline["extrair_feriados"].name
      state    = "SUCCEEDED"
    }
  }

  actions {
    job_name = aws_glue_job.pipeline["tratar_feriados"].name
  }
}

resource "aws_glue_trigger" "tratar_openmeteo" {
  name          = "${var.project_name}-pipeline-tratar-openmeteo"
  workflow_name = aws_glue_workflow.pipeline.name
  type          = "CONDITIONAL"

  predicate {
    conditions {
      job_name = aws_glue_job.pipeline["extrair_openmeteo"].name
      state    = "SUCCEEDED"
    }
  }

  actions {
    job_name = aws_glue_job.pipeline["tratar_openmeteo"].name
  }
}

resource "aws_glue_trigger" "tratar_gold" {
  name          = "${var.project_name}-pipeline-tratar-gold"
  workflow_name = aws_glue_workflow.pipeline.name
  type          = "CONDITIONAL"

  predicate {
    logical = "AND"
    conditions {
      job_name = aws_glue_job.pipeline["tratar_feriados"].name
      state    = "SUCCEEDED"
    }
    conditions {
      job_name = aws_glue_job.pipeline["tratar_openmeteo"].name
      state    = "SUCCEEDED"
    }
  }

  actions {
    job_name = aws_glue_job.pipeline["tratar_gold"].name
  }
}

# --- tabela do Athena que a dashboard da gerencia le --------------------------
# Definida aqui (e nao pelo crawler) para o esquema ser sempre o mesmo, com
# cabecalho pulado. Todas as colunas sao string: as consultas da dashboard
# convertem os numeros com TRY_CAST.
resource "aws_glue_catalog_table" "dashboard_gerencia" {
  name          = "dashboard_gerencia"
  database_name = aws_glue_catalog_database.cafeteria.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    EXTERNAL                 = "TRUE"
    classification           = "csv"
    "skip.header.line.count" = "1"
  }

  storage_descriptor {
    location      = "s3://${local.bucket_client}/gold/dashboard_gerencia/"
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
      for_each = local.colunas_dashboard_gerencia
      content {
        name = columns.value
        type = "string"
      }
    }
  }
}
