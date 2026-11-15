locals {
  athena_results_bucket = terraform_data.s3_bucket["client"].output.name
  athena_results_prefix = "athena-results/"
}

# limpa resultados query apos 7 dias, dentro do prefixo do athena
resource "aws_s3_bucket_lifecycle_configuration" "athena_results" {
  bucket = local.athena_results_bucket

  rule {
    id     = "expire-athena-query-results"
    status = "Enabled"

    filter {
      prefix = local.athena_results_prefix
    }

    expiration {
      days = 7
    }
  }
}

resource "aws_athena_workgroup" "cafeteria" {
  name = "${var.project_name}-workgroup"

  # Sem isso o destroy falha com "WorkGroup ... is not empty" assim que alguem
  # roda uma query (o historico/named queries ficam no workgroup).
  force_destroy = true

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true

    result_configuration {
      output_location = "s3://${local.athena_results_bucket}/${local.athena_results_prefix}"
    }
  }

  tags = {
    Name = "${var.project_name}-workgroup"
  }
}
