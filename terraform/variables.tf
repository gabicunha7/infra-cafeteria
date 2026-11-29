variable "region" {
  description = "Região AWS onde os recursos serão criados"
  type        = string
  default     = "us-east-1"

  validation {
    condition     = can(regex("^[a-z]{2}-[a-z]+-[0-9]$", var.region))
    error_message = "Informe uma região AWS válida, ex: us-east-1."
  }
}

variable "project_name" {
  description = "Prefixo usado no nome de todos os recursos"
  type        = string
  default     = "cafeteria"
}

variable "availability_zones" {
  description = "As 2 zonas de disponibilidade usadas por toda a infraestrutura (posição 0 = AZ-a, posição 1 = AZ-b)"
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]

  validation {
    condition     = length(var.availability_zones) == 2
    error_message = "Esta infraestrutura foi desenhada para usar exatamente 2 AZs."
  }
}

# VPC 
variable "vpc_cidr" {
  description = "Bloco CIDR da VPC"
  type        = string
  default     = "10.0.0.0/20"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr precisa ser um bloco CIDR válido."
  }
}

# Subnets públicas
variable "public_front_a_cidr" {
  description = "Subnet pública da instância front-a (AZ-a)"
  type        = string
  default     = "10.0.1.0/24"

  validation {
    condition     = can(cidrhost(var.public_front_a_cidr, 0))
    error_message = "public_front_a_cidr precisa ser um bloco CIDR válido."
  }
}

variable "public_front_b_cidr" {
  description = "Subnet pública da instância front-b (AZ-b)"
  type        = string
  default     = "10.0.2.0/24"

  validation {
    condition     = can(cidrhost(var.public_front_b_cidr, 0))
    error_message = "public_front_b_cidr precisa ser um bloco CIDR válido."
  }
}


# Subnets privadas
variable "private_backend_a_cidr" {
  description = "Subnet privada da instância backend-a (AZ-a)"
  type        = string
  default     = "10.0.4.0/24"

  validation {
    condition     = can(cidrhost(var.private_backend_a_cidr, 0))
    error_message = "private_backend_a_cidr precisa ser um bloco CIDR válido."
  }
}

variable "private_backend_b_cidr" {
  description = "Subnet privada da instância backend-b (AZ-b)"
  type        = string
  default     = "10.0.5.0/24"

  validation {
    condition     = can(cidrhost(var.private_backend_b_cidr, 0))
    error_message = "private_backend_b_cidr precisa ser um bloco CIDR válido."
  }
}

variable "private_db_cidr" {
  description = "Subnet privada da instância de banco de dados"
  type        = string
  default     = "10.0.6.0/24"

  validation {
    condition     = can(cidrhost(var.private_db_cidr, 0))
    error_message = "private_db_cidr precisa ser um bloco CIDR válido."
  }
}

# EC2
variable "ami_id" {
  description = "AMI usada em todas as instâncias (Ubuntu)"
  type        = string
  default     = "ami-0360c520857e3138f"
}

variable "front_instance_type" {
  description = "Tipo das instâncias de frontend"
  type        = string
  default     = "t3.small"
}

variable "backend_instance_type" {
  description = "Tipo das instâncias de backend"
  type        = string
  default     = "t3.small"
}

variable "db_instance_type" {
  description = "Tipo da instância de banco de dados"
  type        = string
  default     = "t3.medium"
}


variable "key_name" {
  description = "Nome do par de chaves EC2 para ssh"
  type        = string
}

variable "ssh_allowed_cidr" {
  description = "CIDR autorizado a acessar as instâncias via SSH (porta 22). só para dev."
  type        = string
  default     = "0.0.0.0/0"

  validation {
    condition     = can(cidrhost(var.ssh_allowed_cidr, 0))
    error_message = "ssh_allowed_cidr precisa ser um bloco CIDR válido."
  }
}

variable "backend_port" {
  description = "Porta em que a aplicação de backend escuta"
  type        = number
  default     = 8080

  validation {
    condition     = var.backend_port > 0 && var.backend_port <= 65535
    error_message = "backend_port precisa estar entre 1 e 65535."
  }
}

variable "db_data_volume_size" {
  description = "Tamanho (GB) do volume EBS de dados do MySQL - separado do disco raiz para poder ser reanexado a outra instancia sem perder o banco"
  type        = number
  default     = 20
}

variable "lab_instance_profile_name" {
  description = "Nome do instance profile ja existente no AWS Academy Learner Lab (normalmente 'LabInstanceProfile', associado ao 'LabRole') - usado pela instancia db para o CloudWatch Agent poder publicar metricas, ja que o Lab nao permite criar roles/policies IAM proprios."
  type        = string
  default     = "LabInstanceProfile"
}

variable "db_alert_threshold_percent" {
  description = "Percentual de uso do volume de dados do MySQL que dispara o alarme. ATENCAO: esta em 1 (bem baixo) so para TESTAR o alarme de ponta a ponta - depois do teste, mude para 90 (o valor real) e rode 'terraform apply' de novo."
  type        = number
  default     = 1
}

variable "db_alert_email" {
  description = "Email que recebe o alarme do CloudWatch quando o armazenamento do volume de dados do MySQL atinge o limite"
  type        = string
  default     = "testesgabi16@gmail.com"
}

variable "db_data_device_name" {
  description = "Device name usado para anexar o volume EBS de dados na instancia de banco"
  type        = string
  default     = "/dev/xvdf"
}

variable "db_port" {
  description = "Porta do serviço de banco de dados rodando na instância privada"
  type        = number
  default     = 3306

  validation {
    condition     = var.db_port > 0 && var.db_port <= 65535
    error_message = "db_port precisa estar entre 1 e 65535."
  }
}



# S3
variable "s3_bucket_names" {
  description = "Nomes lógicos dos 3 buckets do pipeline de dados (ex: raw -> trusted -> client)"
  type        = list(string)
  default     = ["raw", "trusted", "client"]

  validation {
    condition     = length(var.s3_bucket_names) == 3
    error_message = "Defina exatamente 3 nomes de bucket."
  }
}

variable "s3_buckets_public" {
  description = "ATENÇÃO: se true, torna os 3 buckets de leitura/escrita públicas (replica o script original). Mantenha false em qualquer ambiente real — dados ficariam abertos para qualquer pessoa na internet."
  type        = bool
  default     = false
}

# Mensageria
variable "private_messaging_b_cidr" {
  description = "Subnet privada da instância de mensageria (AZ-b)"
  type        = string
  default     = "10.0.7.0/24"
  validation {
    condition     = can(cidrhost(var.private_messaging_b_cidr, 0))
    error_message = "private_messaging_b_cidr precisa ser um bloco CIDR válido."
  }
}
variable "messaging_instance_type" {
  description = "Tipo da instância de mensageria (RabbitMQ)"
  type        = string
  default     = "t3.small"
}
variable "rabbitmq_amqp_port" {
  description = "Porta AMQP do RabbitMQ"
  type        = number
  default     = 5672
}
variable "rabbitmq_management_port" {
  description = "Porta do painel de management do RabbitMQ"
  type        = number
  default     = 15672
}

# Pipeline de dados e dashboards
variable "dados_repo_path" {
  description = "Caminho do repositorio Base-de-dados-Grupo-8 (scripts do pipeline enviados ao S3 para os jobs do Glue)"
  type        = string
  default     = "../../Base-de-dados-Grupo-8"
}

variable "pipeline_cron" {
  description = "Quando o workflow do Glue roda todo dia (UTC). Padrao: 06h17 em Brasilia."
  type        = string
  default     = "cron(17 9 * * ? *)"
}

variable "grafana_allowed_cidr" {
  description = "CIDR autorizado a abrir o Grafana (porta 3000 do front-a). Restrinja ao seu IP fora da apresentacao."
  type        = string
  default     = "0.0.0.0/0"

  validation {
    condition     = can(cidrhost(var.grafana_allowed_cidr, 0))
    error_message = "grafana_allowed_cidr precisa ser um bloco CIDR valido."
  }
}
