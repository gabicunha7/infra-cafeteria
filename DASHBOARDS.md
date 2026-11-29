# Subir as dashboards do Grafana na AWS

O Terraform cria o pipeline de dados e o Ansible sobe o Grafana. O resultado:

- **Glue (5 jobs Python shell)**: `extrair_feriados` e `extrair_openmeteo` gravam no bucket raw,
  `tratar_feriados` e `tratar_openmeteo` gravam no trusted e `tratar_gold` lê o trusted e o MySQL e
  grava `gold/dashboard_gerencia/dashboard_gerencia.csv` no bucket client. Um workflow roda tudo
  todo dia (`pipeline_cron`, 06:17 de Brasília por padrão) na ordem certa.
- **Glue Connection** na subnet do banco, para o `tratar_gold` ler o MySQL (o SG do db libera a 3306 para o SG do Glue).
- **Tabela `dashboard_gerencia`** no Glue Catalog, criada pelo Terraform, que o Athena lê direto. Não precisa
  rodar crawler para ela.
- **Grafana** em Docker no `front-a` (porta 3000), com o plugin do Athena, os data sources (Athena e MySQL)
  e as duas dashboards (gerência e administrador) já provisionados. A autenticação do Athena usa a
  LabRole da instância.

Os scripts são enviados para `s3://<bucket raw>/glue-scripts/` a partir do repositório
`Base-de-dados-Grupo-8`, que precisa estar ao lado deste (variável `dados_repo_path`).

## Passo a passo

Num terminal bash (WSL ou Git Bash) com as credenciais do AWS Academy exportadas:

```bash
cd infra-cafeteria/terraform
terraform init            # baixa o provider random (novo)
terraform fmt
terraform apply -parallelism=3

mkdir -p ../ansible/inventories
terraform output -json | python3 ../ansible/gen_inventory.py > ../ansible/inventories/production.ini

../ansible/deploy-db.sh          # só se o banco for novo
../ansible/deploy-swarm.sh       # como já era feito
../ansible/deploy-stack.sh
../ansible/deploy-grafana.sh     # cria os usuários grafana/pipeline no MySQL e sobe o Grafana

./rodar-pipeline.sh              # primeira carga, sem esperar o agendamento
```

Depois:

```bash
terraform output grafana_url
terraform output -raw grafana_admin_password
```

Entre com o usuário `admin` e essa senha. A dashboard da gerência é a página inicial e as duas ficam na pasta **Kento Café**.

## Quando o laboratório reinicia

O AWS Academy troca as credenciais a cada sessão. Exporte as novas antes de qualquer `terraform`
ou `aws`. Se as instâncias pararam, o IP público do front pode mudar: rode `terraform apply` e
gere o inventário de novo antes do `deploy-grafana.sh`. O Grafana volta sozinho (`restart: unless-stopped`) e as
dashboards ficam em `/opt/grafana` no front-a.

## Se algo falhar

- **Job do Glue falhou**: o `rodar-pipeline.sh` mostra a mensagem. O log completo fica no CloudWatch
  (`/aws-glue/python-jobs/error` e `/output`).
- **Painel da gerência vazio**: confira se existe `s3://<bucket client>/gold/dashboard_gerencia/dashboard_gerencia.csv`
  e rode no Athena `SELECT * FROM cafeteria_catalog.dashboard_gerencia LIMIT 5`.
- **Dashboard do administrador sem dados**: o usuário `grafana` do MySQL é criado pelo
  `deploy-grafana.sh`; rode o script de novo se o banco foi recriado.
- **Grafana não abre**: a porta 3000 é liberada para `grafana_allowed_cidr` (padrão: qualquer IP).
