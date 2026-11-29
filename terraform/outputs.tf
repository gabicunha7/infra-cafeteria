# Load Balancers 
output "alb_public_dns" {
  description = "DNS do ALB publico roteia entre front a e front b"
  value       = aws_lb.public.dns_name
}

output "alb_backend_dns" {
  description = "DNS do ALB interno do backend - usado no front-end em vez do IP de uma instancia"
  value       = aws_lb.internal.dns_name
}

#  Instâncias de Front 
output "front_a_public_ip" {
  description = "IP publico da instancia front-a"
  value       = aws_instance.front_a.public_ip
}

output "front_b_public_ip" {
  description = "IP publico da instancia front-b"
  value       = aws_instance.front_b.public_ip
}

output "front_a_private_ip" {
  description = "IP privado (dentro da VPC) da instancia front-a - usado como advertise/remote addr do Docker Swarm"
  value       = aws_instance.front_a.private_ip
}

output "front_b_private_ip" {
  description = "IP privado (dentro da VPC) da instancia front-b - usado como advertise/remote addr do Docker Swarm"
  value       = aws_instance.front_b.private_ip
}

#  Instâncias de Backend 
output "backend_a_private_ip" {
  description = "IP privado da instancia backend-a"
  value       = aws_instance.backend_a.private_ip
}

output "backend_b_private_ip" {
  description = "IP privado da instancia backend-b"
  value       = aws_instance.backend_b.private_ip
}

# Banco de Dados 
output "db_private_ip" {
  description = "IP privado da instancia de banco de dados"
  value       = aws_instance.db.private_ip
}

output "db_data_volume_id" {
  description = "ID do volume EBS de dados do MySQL - use este ID para reanexar o volume a uma instancia nova caso a instancia 'db' seja perdida"
  value       = aws_ebs_volume.db_data.id
}


# EFS 
output "efs_id" {
  description = "ID do EFS"
  value       = aws_efs_file_system.app.id
}

output "efs_dns_name" {
  description = "DNS do EFS para montagem nas instancias de front"
  value       = aws_efs_file_system.app.dns_name
}

#  S3 (data lake, medalhão) 
output "s3_bucket_names" {
  description = "Nomes reais dos 3 buckets criados (raw, trusted, client)"
  value       = { for k, b in aws_s3_bucket.data : k => b.bucket }
}

output "s3_bucket_arns" {
  description = "ARNs dos 3 buckets criados"
  value       = { for k, b in aws_s3_bucket.data : k => b.arn }
}

# Glue
output "glue_database_name" {
  description = "Nome do banco de dados do Glue Data Catalog"
  value       = aws_glue_catalog_database.cafeteria.name
}

output "glue_crawler_names" {
  description = "Nomes dos crawlers do Glue (um por bucket: raw, trusted, client)"
  value       = { for k, c in aws_glue_crawler.data_lake : k => c.name }
}

# Athena
output "athena_workgroup_name" {
  description = "Nome do workgroup do Athena"
  value       = aws_athena_workgroup.cafeteria.name
}

output "athena_results_location" {
  description = "Caminho S3 (bucket client + prefixo) onde o Athena grava o resultado das queries"
  value       = "s3://${local.athena_results_bucket}/${local.athena_results_prefix}"
}

# Pipeline de dados e Grafana
output "grafana_url" {
  description = "Endereco do Grafana (dashboards da gerencia e de monitoramento)"
  value       = "http://${aws_instance.front_a.public_ip}:3000"
}

output "bucket_raw" {
  value = local.bucket_raw
}

output "bucket_trusted" {
  value = local.bucket_trusted
}

output "bucket_client" {
  value = local.bucket_client
}

output "glue_database" {
  value = aws_glue_catalog_database.cafeteria.name
}

output "athena_workgroup" {
  value = aws_athena_workgroup.cafeteria.name
}

output "aws_region" {
  value = var.region
}

output "pipeline_jobs" {
  description = "Jobs do Glue na ordem em que rodam (usado pelo rodar-pipeline.sh)"
  value = [for j in ["extrair_feriados", "extrair_openmeteo", "tratar_feriados", "tratar_openmeteo", "tratar_gold"] :
  aws_glue_job.pipeline[j].name]
}

output "grafana_admin_password" {
  description = "Senha do usuario admin do Grafana"
  value       = random_password.grafana_admin.result
  sensitive   = true
}

output "grafana_db_password" {
  description = "Senha do usuario grafana (somente leitura) no MySQL"
  value       = random_password.grafana_db.result
  sensitive   = true
}

output "pipeline_db_password" {
  description = "Senha do usuario pipeline (somente leitura) no MySQL, usado pelo job tratar_gold"
  value       = random_password.pipeline_db.result
  sensitive   = true
}
