terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region = var.region

  # A causa do "TERRAFORM CRASH" (panic ObjectStatus(0) ao salvar o state)
  # foi uma corrida de "eventual consistency" do S3: como aws_vpc, aws_efs_
  # file_system, aws_ebs_volume, os 2 aws_eip, o SNS e os 3 aws_s3_bucket
  # (for_each) nao dependem uns dos outros, o Terraform disparava todos em
  # paralelo (default = 10 operacoes simultaneas). Ao criar varios buckets
  # S3 quase ao mesmo tempo, a leitura de confirmacao pos-create de um deles
  # (HeadBucket) por vezes volta inconsistente - e essa versao do Terraform
  # trata isso com um panic em vez de um erro limpo, em vez de so re-tentar.
  # max_retries mais alto da ao SDK da AWS mais chances de resolver esse tipo
  # de inconsistencia transitoria sozinho, sem nem chegar a expor o problema
  # pro Terraform. O outro lado da correcao e rodar "terraform apply" com
  # "-parallelism" baixo (ex.: -parallelism=3) - reduz o numero de creates
  # simultaneos e elimina a corrida na raiz.
  max_retries = 25
}
