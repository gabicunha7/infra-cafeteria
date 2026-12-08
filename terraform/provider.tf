terraform {
  required_version = ">= 1.4" # terraform_data (s3.tf) existe a partir da 1.4

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    # data "external" em glue_gold.tf (le a BACK_DB_PASSWORD do ambiente)
    external = {
      source  = "hashicorp/external"
      version = "~> 2.3"
    }
  }
}

provider "aws" {
  region = var.region

  # Obs.: o antigo "TERRAFORM CRASH" (panic ObjectStatus(0)) NAO era corrida
  # de eventual consistency. Era o 403 da SCP do AWS Academy em
  # s3:GetBucketObjectLockConfiguration, lido pelo aws_s3_bucket. Retry nao
  # resolve deny explicito - por isso os buckets agora sao criados via CLI
  # (veja o comentario no topo de s3.tf).
}
