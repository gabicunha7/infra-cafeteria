data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

resource "aws_glue_catalog_database" "cafeteria" {
  name = "${var.project_name}_catalog"
}

resource "aws_glue_crawler" "data_lake" {
  for_each = terraform_data.s3_bucket

  name          = "${var.project_name}-crawler-${each.key}"
  database_name = aws_glue_catalog_database.cafeteria.name
  role          = data.aws_iam_role.lab_role.arn

  s3_target {
    path = "s3://${each.value.output.name}/"
    # No client, a gold tem tabela fixa (glue_gold.tf) e athena-results/ sao
    # resultados de query: se o crawler catalogasse, brigaria com a tabela
    # dashboard_gerencia do Terraform.
    exclusions = each.key == "client" ? ["gold/**", "athena-results/**"] : []
  }

  # Trusted (silver): cada pasta em s3://<trusted>/silver/<tabela>/ vira UMA tabela
  # (nivel 1 = bucket, 2 = silver, 3 = <tabela>). Sem isso, quando ha arquivos com
  # esquemas diferentes na mesma pasta, o crawler cria uma tabela por ARQUIVO e o
  # Athena devolve 0 linhas (ele nao le tabela cuja location e um arquivo).
  configuration = each.key == "trusted" ? jsonencode({
    Version  = 1.0
    Grouping = { TableLevelConfiguration = 3 }
  }) : null

  # Remove do catalogo as tabelas cujos arquivos sumiram (ex.: layout antigo da silver).
  dynamic "schema_change_policy" {
    for_each = each.key == "trusted" ? [1] : []
    content {
      update_behavior = "UPDATE_IN_DATABASE"
      delete_behavior = "DELETE_FROM_DATABASE"
    }
  }

  tags = {
    Name  = "${var.project_name}-crawler-${each.key}"
    Stage = each.key
  }
}
