# Intancias front 2 regiões
resource "aws_instance" "front_a" {
  ami                         = var.ami_id
  instance_type               = var.front_instance_type
  subnet_id                   = aws_subnet.public_front_a.id
  vpc_security_group_ids      = [aws_security_group.front.id, aws_security_group.swarm.id]
  key_name                    = var.key_name
  associate_public_ip_address = true

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }

  tags = { Name = "${var.project_name}-front-a" }
}

resource "aws_instance" "front_b" {
  ami                         = var.ami_id
  instance_type               = var.front_instance_type
  subnet_id                   = aws_subnet.public_front_b.id
  vpc_security_group_ids      = [aws_security_group.front.id, aws_security_group.swarm.id]
  key_name                    = var.key_name
  associate_public_ip_address = true

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }

  tags = { Name = "${var.project_name}-front-b" }
}

# instâncias privadas em 2 regiões diferentes 
resource "aws_instance" "backend_a" {
  ami                    = var.ami_id
  instance_type          = var.backend_instance_type
  subnet_id              = aws_subnet.private_backend_a.id
  vpc_security_group_ids = [aws_security_group.backend.id, aws_security_group.swarm.id]
  key_name               = var.key_name
  # Perfil do Learner Lab: da ao backend credenciais para acessar o S3
  # (upload de imagens de produto) via cadeia padrao de credenciais da AWS.
  iam_instance_profile   = data.aws_iam_instance_profile.lab.name

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }

  tags = { Name = "${var.project_name}-backend-a" }
}

resource "aws_instance" "backend_b" {
  ami                    = var.ami_id
  instance_type          = var.backend_instance_type
  subnet_id              = aws_subnet.private_backend_b.id
  vpc_security_group_ids = [aws_security_group.backend.id, aws_security_group.swarm.id]
  key_name               = var.key_name
  # Perfil do Learner Lab: da ao backend credenciais para acessar o S3
  # (upload de imagens de produto) via cadeia padrao de credenciais da AWS.
  iam_instance_profile   = data.aws_iam_instance_profile.lab.name

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }

  tags = { Name = "${var.project_name}-backend-b" }
}

# Instância privada BD
resource "aws_instance" "db" {
  ami                    = var.ami_id
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.private_db.id
  vpc_security_group_ids = [aws_security_group.db.id]
  key_name               = var.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab.name

  user_data = <<-EOF
    #!/bin/bash
    exec > /var/log/userdata.log 2>&1
    set -x
    apt update -y
  EOF

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  tags = { Name = "${var.project_name}-db" }
}
resource "aws_ebs_volume" "db_data" {
  availability_zone = var.availability_zones[0]
  size               = var.db_data_volume_size
  type               = "gp3"

  tags = { Name = "${var.project_name}-db-data" }

  lifecycle {
    # previnir que apague o ebs do banco apagando td
    # prevent_destroy = true
  }
}

resource "aws_volume_attachment" "db_data" {
  device_name = var.db_data_device_name
  volume_id   = aws_ebs_volume.db_data.id
  instance_id = aws_instance.db.id
}


# Instância privada de mensageria
resource "aws_instance" "messaging_b" {
  ami                    = var.ami_id
  instance_type          = var.messaging_instance_type
  subnet_id              = aws_subnet.private_messaging_b.id
  vpc_security_group_ids = [aws_security_group.messaging.id]
  key_name               = var.key_name
  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }
  tags = { Name = "${var.project_name}-messaging-b" }
}


# Instancia publica do Grafana: dashboards dos dados do data lake (bucket
# client) consultados via Athena/Glue.
resource "aws_instance" "grafana" {
  ami                         = var.ami_id
  instance_type               = var.grafana_instance_type
  subnet_id                   = aws_subnet.public_front_a.id
  vpc_security_group_ids      = [aws_security_group.grafana.id]
  key_name                    = var.key_name
  associate_public_ip_address = true
  # Perfil do Learner Lab (LabRole): da ao Grafana credenciais para Athena,
  # Glue e S3 pela cadeia padrao da AWS, sem chave fixa.
  iam_instance_profile        = data.aws_iam_instance_profile.lab.name

  # Hop limit 2: o Grafana roda em container Docker e precisa de um salto a
  # mais para alcancar o IMDSv2 e pegar as credenciais da LabRole.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
  }

  tags = { Name = "${var.project_name}-grafana" }
}
