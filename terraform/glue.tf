data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

resource "aws_glue_catalog_database" "cafeteria" {
  name = "${var.project_name}_catalog"
}

resource "aws_glue_crawler" "data_lake" {
  for_each = aws_s3_bucket.data

  name          = "${var.project_name}-crawler-${each.key}"
  database_name = aws_glue_catalog_database.cafeteria.name
  role          = data.aws_iam_role.lab_role.arn

  s3_target {
    path = "s3://${each.value.bucket}/"
    # scripts dos jobs, resultados do Athena e a tabela da dashboard (definida em
    # pipeline.tf) nao sao dados para o crawler catalogar
    exclusions = lookup({
      raw    = ["glue-scripts/**"]
      client = ["athena-results/**", "gold/dashboard_gerencia/**"]
    }, each.key, [])
  }

  tags = {
    Name  = "${var.project_name}-crawler-${each.key}"
    Stage = each.key
  }
}
