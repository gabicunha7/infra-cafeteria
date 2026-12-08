# infra-cafeteria

Infraestrutura da KentoCafe (PI Grupo 8) na AWS, pensada para o **AWS Academy Learner Lab**.

| Pasta | Para que serve |
|---|---|
| `terraform/` | Cria a rede, as instâncias, os load balancers e o data lake (S3, Lambdas, Glue, Athena) |
| `ansible/` | Configura as instâncias e sobe a aplicação (MySQL, RabbitMQ, Docker Swarm, stack front/back/Redis, Grafana) |
| `localstack/` | Ambiente local de testes com LocalStack (veja `localstack/README.md`) |
| `shell-script/` | Scripts avulsos via AWS CLI (não fazem parte do fluxo abaixo) |

Todos os comandos abaixo partem da **raiz do repositório** (`infra-cafeteria/`).

## Resumo rápido

Para quem já fez antes. Os detalhes de cada passo estão em [Passo a passo](#passo-a-passo).

```bash
# 0. credenciais do Learner Lab em ~/.aws/credentials + terraform/terraform.tfvars criado

# 1. senhas: os exports do passo 3 do Passo a passo

# 2. infraestrutura (inclui os jobs do Glue bronze → silver → gold e a tabela do Athena)
terraform -chdir=terraform init
$env:BACK_DB_PASSWORD = "senhabd"
terraform -chdir=terraform apply

# 3. aplicação (WSL/Linux): MySQL com os pedidos, Swarm, stack e Grafana com a dashboard
python3 ansible/gen_inventory.py -o ansible/inventories/production.ini
./ansible/deploy-db.sh
./ansible/deploy-rabbitmq.sh
./ansible/deploy-swarm.sh
./ansible/deploy-stack.sh        # front + back + Redis + monitoramento
./ansible/verify-messaging.sh
./ansible/deploy-grafana.sh

# 4. carga inicial do data lake: bronze → silver → gold rodam sozinhos em sequência
aws lambda invoke --function-name cafeteria-extrair-feriados  saida-feriados.json
aws lambda invoke --function-name cafeteria-extrair-openmeteo saida-clima.json

# 5. endereços da aplicação e do Grafana
terraform -chdir=terraform output -raw alb_public_dns
terraform -chdir=terraform output -raw grafana_url
```

## O que o Terraform cria

| Arquivo (`terraform/`) | Recursos |
|---|---|
| `vpc.tf`, `security_groups.tf` | VPC `10.0.0.0/20` em 2 AZs, subnets públicas (front, Grafana) e privadas (backend, db, mensageria), security groups (o do Grafana libera a porta 3000 para a internet) |
| `ec2.tf`, `efs.tf`, `alb.tf` | 2 fronts, 2 backends, 1 MySQL (com volume EBS de dados separado), 1 RabbitMQ, 1 Grafana (pública, com a LabRole para ler o Athena), EFS, ALB público e ALB interno |
| `monitoring.tf` | Alarme do CloudWatch para o disco do MySQL + tópico SNS com e-mail |
| `s3.tf` | Buckets `raw` (bronze), `trusted` (silver) e `client` (gold), criados pela AWS CLI (veja abaixo) |
| `lambdas.tf` | Lambdas `extrair-feriados` (BrasilAPI) e `extrair-openmeteo` (clima), com o código baixado do repo [Base-de-dados-Grupo-8](https://github.com/santanalucasrod/Base-de-dados-Grupo-8) |
| `agendamentos.tf` | Crons do EventBridge que disparam as lambdas |
| `glue.tf`, `glue_jobs.tf` | Catálogo do Glue, crawlers e jobs de tratamento bronze → silver |
| `glue_gold.tf` | Job `tratar-gold` (silver + pedidos do MySQL → gold), conexão do Glue com a VPC e a tabela `dashboard_gerencia` do Athena, lida pelo Grafana |
| `athena.tf` | Workgroup do Athena (resultados em `client/athena-results/`, expiram em 7 dias) |

### Pipeline de dados

```
EventBridge (cron) ──► lambda extrair-*  ──► s3://<raw>/bronze/{clima,feriados}/*.csv
                                                   │ (evento S3 ObjectCreated)
                                                   ▼
                                     lambda orquestrar-pipeline
                                                   │ glue:StartJobRun
                                                   ▼
                       job Glue tratar-clima / tratar-feriados  (tratar_*.py do repo de dados)
                                                   │ grava s3://<trusted>/silver/<tabela>/*.csv
                                                   ▼ (EventBridge: Glue Job SUCCEEDED)
                                     lambda orquestrar-pipeline ──► crawler do trusted ──► Athena
                                                   │
                                                   ▼ glue:StartJobRun
                       job Glue tratar-gold  (tratar_gold.py, roda dentro da VPC)
                         lê silver/calendario + silver/clima_diario + pedidos do MySQL
                                                   │ grava s3://<client>/gold/dashboard_gerencia/dashboard_gerencia.csv
                                                   ▼
                       tabela dashboard_gerencia (Athena, sem crawler) ──► Grafana (dashboard da gerência)
```

O job gold roda sozinho sempre que um job da silver termina com sucesso (na prática, todo dia
depois do clima das 06:00), mas só quando as silvers de calendário e de clima diário já existem.
Ele lê o MySQL com o usuário `developer` (veja [Definir as senhas](#3-definir-as-senhas)).

| Fonte | Agenda (padrão) | Expressão (UTC) | Variável |
|---|---|---|---|
| Clima (Open-Meteo) | todo dia, 06:00 de SP | `cron(0 9 * * ? *)` | `cron_extracao_clima` |
| Feriados (BrasilAPI) | 1º de janeiro, 00:05 de SP | `cron(5 3 1 1 ? *)` | `cron_extracao_feriados` |

O cron do EventBridge é sempre em **UTC**. São Paulo é UTC-3, então some 3 horas ao horário desejado.

O tratamento é disparado pelo **arquivo novo na bronze**, não pelo cron. Então ele roda
também quando a lambda é executada na mão (console ou CLI).

## Pré-requisitos

Na máquina que vai rodar o Terraform:

- **Terraform >= 1.4** (`terraform_data` existe a partir da 1.4)
- **AWS CLI v2**: o `s3.tf` cria os buckets com ela
- **Python 3**: usado por `terraform/scripts/s3_bucket.py`. No Windows o comando costuma ser `python`; no Linux/Mac, `python3` (variável `python_cmd`)
- Acesso à internet para `raw.githubusercontent.com`: o Terraform baixa o código das lambdas e dos jobs do Glue de lá

Para o Ansible (passo 5):

- **Linux, Mac ou WSL** (o Ansible não roda nativo no Windows) com `ansible` instalado
- O par de chaves `meupardechaves.pem` em `~/.ssh/` com `chmod 400`

> **Por que os buckets não são `aws_s3_bucket`?** O Academy nega
> `s3:GetBucketObjectLockConfiguration`, que o recurso `aws_s3_bucket` chama em toda
> leitura. Por isso os buckets (inclusive o de scripts do Glue) são criados e apagados
> pela AWS CLI via `terraform_data` + `terraform/scripts/s3_bucket.py`. O resto (CORS, versionamento,
> notificações etc.) continua sendo recurso Terraform normal.

## Passo a passo

### 1. Credenciais do Learner Lab

1. No Learner Lab, clique em **Start Lab** e espere o indicador ficar verde.
2. Em **AWS Details → AWS CLI: Show**, copie o bloco `[default]`.
3. Cole em `~/.aws/credentials` (Windows: `C:\Users\<voce>\.aws\credentials`), substituindo o que houver.
4. Confira:

   ```bash
   aws sts get-caller-identity
   ```

As credenciais expiram quando a sessão do lab acaba (cerca de 4h). Se o Terraform
começar a dar `ExpiredToken`, repita este passo.

### 2. Par de chaves e `terraform.tfvars`

No console EC2, crie (ou use) o par de chaves `meupardechaves` e guarde o `.pem`.

Crie `terraform/terraform.tfvars` (ele está no `.gitignore`):

```hcl
key_name   = "meupardechaves"
python_cmd = "python"   # "python3" no Linux/Mac

# opcionais
# db_alert_email         = "seu-email@exemplo.com"
# cron_extracao_clima    = "cron(0 9 * * ? *)"
# cron_extracao_feriados = "cron(5 3 1 1 ? *)"
# github_token           = "ghp_..."   # só se o repo de dados ficar privado
```

### 3. Definir as senhas

As senhas não ficam no repo. Defina todas de uma vez, no terminal onde vai rodar o Terraform e o
Ansible (os passos seguintes usam estas variáveis):

```bash
export BACK_DB_PASSWORD='...'     # usuário "developer" do banco da app (back e job gold do Glue)
export MONITOR_DB_PASSWORD='...'  # usuário "monitor" do schema de monitoramento
export RABBITMQ_PASS='...'        # RABBITMQ_USER é opcional (padrão: kento)
export GRAFANA_ADMIN_PASS='...'   # admin do Grafana; GRAFANA_ADMIN_USER é opcional (padrão: admin)
export GRAFANA_DB_PASSWORD='...'  # usuário "grafana" do MySQL (só leitura, dashboard de administração)
```

O Terraform lê a `BACK_DB_PASSWORD` direto do ambiente e passa para o job gold; não precisa de
outra variável. Se o Terraform rodar no PowerShell e o Ansible no WSL, defina no PowerShell só
`$env:BACK_DB_PASSWORD = '...'`.

> A senha do `developer` aparece nos argumentos do job gold no console do Glue e no `terraform.tfstate`.

### 4. Subir a infraestrutura

```bash
cd terraform
terraform init
terraform plan -out tfplan
terraform apply tfplan
cd ..
```

Os buckets S3 são criados **automaticamente durante o apply**, sem nenhum comando à parte.
O `terraform_data.s3_bucket` (`terraform/s3.tf`) e o `terraform_data.glue_scripts_bucket`
(`terraform/glue_jobs.tf`) usam um `local-exec` que roda, na sua máquina,
`python terraform/scripts/s3_bucket.py create <bucket> <regiao>`, e esse script chama a AWS CLI.
Por isso a AWS CLI e o Python precisam estar instalados (veja [Pré-requisitos](#pré-requisitos)).
Na saída do apply aparecem linhas como `[s3_bucket] cafeteria-raw-xxxxxxxx criado`.

Leva alguns minutos. No final, confira os outputs:

```bash
terraform -chdir=terraform output
```

Depois do primeiro apply:

- **Confirme o e-mail do SNS** (assunto "AWS Notification - Subscription Confirmation"), senão o alarme do disco não chega.
- O alarme do disco está com `db_alert_threshold_percent = 1` para teste. Depois de testar, mude para `90` e rode `terraform -chdir=terraform apply` de novo.

### 5. Configurar as instâncias e subir a aplicação (Ansible)

Rode a partir do WSL/Linux, na raiz do repositório. O MySQL sobe aqui, já com os pedidos do
`kentocafe_banco_v8.sql`, por isso este passo vem **antes** da carga do data lake: quando a
carga rodar, o job gold já encontra o banco pronto.

1. **Gerar o inventário** a partir dos outputs do Terraform:

   ```bash
   python3 ansible/gen_inventory.py -o ansible/inventories/production.ini
   ```

   O script lê os outputs direto do `terraform/terraform.tfstate`, então não precisa do `terraform` instalado no WSL. No PowerShell também funciona, trocando `python3` por `python`. Use sempre o `-o`: redirecionar com `>` no PowerShell grava o arquivo em UTF-16, e o Ansible não consegue ler (`host range must be begin:end`).

2. **Testar o SSH** (os hosts privados passam pelo front-a como bastion):

   ```bash
   ./ansible/ping-front.sh && ./ansible/ping-back.sh && ./ansible/ping-db.sh && ./ansible/ping-messaging.sh
   ```

3. **Rodar os deploys nesta ordem**, no terminal com as [senhas](#3-definir-as-senhas) definidas
   (cada script entra na própria pasta, então pode ser chamado da raiz):

   ```bash
   ./ansible/deploy-db.sh          # MySQL (volume EBS) + schema com os pedidos + usuário grafana + CloudWatch Agent
   ./ansible/deploy-rabbitmq.sh    # RabbitMQ na instância de mensageria
   ./ansible/deploy-swarm.sh       # Docker + cluster Swarm (fronts e backends)
   ./ansible/deploy-stack.sh       # stack do front, back, Redis e monitoramento no Swarm
   ./ansible/verify-messaging.sh   # confere a conexão dos serviços com o RabbitMQ
   ./ansible/deploy-grafana.sh     # Grafana (Docker) com os datasources Athena e MySQL e as duas dashboards
   ```

   O **Redis** é o cache do backend. Ele sobe como serviço `redis` dentro do próprio stack
   (`deploy-stack.sh`), na mesma rede do back, que conecta via `SPRING_DATA_REDIS_HOST=redis`.
   Ele não é publicado para fora do Swarm. Imagem e limite de memória ficam em
   `ansible/playbooks/roles/stack/defaults/main.yml` (`redis_image`, `redis_maxmemory`).

### 6. Carga inicial do data lake (bronze → silver → gold)

Os crons só disparam no horário agendado (o de feriados, só em janeiro). Para ter
dados logo após subir tudo, invoque as lambdas uma vez:

```bash
aws lambda invoke --function-name cafeteria-extrair-feriados  saida-feriados.json
aws lambda invoke --function-name cafeteria-extrair-openmeteo saida-clima.json
```

Daí em diante tudo roda sozinho:

1. Cada execução grava um CSV na bronze, o que dispara o job do Glue correspondente (bronze → silver).
2. Quando cada job da silver termina, o orquestrador roda o crawler do trusted e tenta iniciar o
   job `cafeteria-tratar-gold`. O gold só sai quando as duas silvers que ele lê (`calendario` e
   `clima_diario`) já existem; então, na prática, ele começa depois que o job de clima termina.
3. O gold lê os pedidos do MySQL e grava `s3://<client>/gold/dashboard_gerencia/dashboard_gerencia.csv`,
   que o Athena lê pela tabela `dashboard_gerencia` e o Grafana mostra na dashboard da gerência.

Leva uns 5 minutos no total. Para acompanhar:

```bash
aws glue get-job-runs --job-name cafeteria-tratar-feriados --max-items 1 --query "JobRuns[0].[JobRunState,ErrorMessage]"
aws glue get-job-runs --job-name cafeteria-tratar-clima    --max-items 1 --query "JobRuns[0].[JobRunState,ErrorMessage]"
aws glue get-job-runs --job-name cafeteria-tratar-gold     --max-items 1 --query "JobRuns[0].[JobRunState,ErrorMessage]"
aws logs tail /aws/lambda/cafeteria-orquestrar-pipeline --since 15m
```

Quando os jobs ficarem `SUCCEEDED`, os arquivos aparecem em `s3://<trusted>/silver/`, uma pasta por
tabela: `clima_horario/`, `clima_diario/`, `feriados/` e `calendario/` (no Athena, cada tabela é uma
pasta), e o gold em `s3://<client>/gold/dashboard_gerencia/`. Tudo fica consultável no Athena
(workgroup `cafeteria-workgroup`, database `cafeteria_catalog`).

Para acompanhar, refazer ou diagnosticar cada etapa, veja [Comandos do pipeline de dados (Glue)](#comandos-do-pipeline-de-dados-glue).

### 7. Acessar a aplicação e o Grafana

Aplicação, pelo DNS do ALB público:

```bash
terraform -chdir=terraform output -raw alb_public_dns
```

Grafana (usuário e senha do admin definidos no [passo 3](#3-definir-as-senhas)):

```bash
terraform -chdir=terraform output -raw grafana_url
```

Os dois datasources e as duas dashboards já vêm configurados, na pasta *Kento Cafe*. O
`deploy-grafana.sh` baixa as dashboards da pasta `grafana/` do repo de dados:

| Dashboard | Arquivo | Datasource |
|---|---|---|
| **Kento Café — Painel da Gerência (AWS)** | `dashboard_cliente_aws.json` | Athena (workgroup e database do data lake, credenciais da LabRole), tabela gold `dashboard_gerencia` preenchida no passo 6 |
| **Kento Café — Monitoramento do Sistema** (administração) | `dashboard_administrador.json` | MySQL da aplicação, usuário `grafana` só leitura (`GRAFANA_DB_PASSWORD`) |

## Comandos do pipeline de dados (Glue)

Rode **um comando por linha**: no Windows é fácil colar dois comandos juntos e o `aws` responder
`Unknown options`.

O nome real dos buckets tem um sufixo aleatório. Para ver os nomes:

```bash
terraform -chdir=terraform output s3_bucket_names
```

Nos comandos abaixo, troque `<raw>` e `<trusted>` pelos nomes que aparecerem (ex.: `cafeteria-trusted-wkfkthtb`).

### Visão geral

| Etapa | Recurso | O que faz |
|---|---|---|
| Extração | lambdas `cafeteria-extrair-feriados` / `cafeteria-extrair-openmeteo` | Grava CSV em `<raw>/bronze/feriados/` ou `<raw>/bronze/clima/` |
| Disparo | lambda `cafeteria-orquestrar-pipeline` | Recebe o evento do S3 e inicia o job do Glue correspondente |
| Tratamento | jobs `cafeteria-tratar-feriados` / `cafeteria-tratar-clima` | Bronze → silver: grava `<trusted>/silver/<tabela>/<tabela>_silver.csv` |
| Catálogo | crawler `cafeteria-crawler-trusted` | Cria/atualiza as tabelas no `cafeteria_catalog` (iniciado pelo orquestrador quando um job termina) |
| Gold | job `cafeteria-tratar-gold` | Silver + pedidos do MySQL → `<client>/gold/dashboard_gerencia/dashboard_gerencia.csv` (iniciado pelo orquestrador junto com o crawler, quando as silvers de calendário e clima diário existem) |
| Dashboard | tabela `dashboard_gerencia` + Grafana | Tabela fixa do Athena (criada pelo Terraform, sem crawler) que a dashboard da gerência consulta |

Tabelas da silver (uma pasta = uma tabela):

| Job | Pasta / tabela | Conteúdo |
|---|---|---|
| `cafeteria-tratar-feriados` | `silver/feriados/` | Um feriado por linha (nacional, estadual, municipal) |
| `cafeteria-tratar-feriados` | `silver/calendario/` | Um dia por linha, com flags de feriado, véspera, ponte e dia útil |
| `cafeteria-tratar-clima` | `silver/clima_horario/` | Uma hora por linha |
| `cafeteria-tratar-clima` | `silver/clima_diario/` | Um dia por linha, resumo do horário comercial |

### 1. Rodar a extração (dispara tudo)

```bash
aws lambda invoke --function-name cafeteria-extrair-feriados  saida-feriados.json
aws lambda invoke --function-name cafeteria-extrair-openmeteo saida-clima.json
```

Conferir o que chegou na bronze:

```bash
aws s3 ls s3://<raw>/bronze/ --recursive
```

### 2. Acompanhar os jobs

```bash
aws glue get-job-runs --job-name cafeteria-tratar-feriados --max-items 1 --query "JobRuns[0].[JobRunState,StartedOn,ErrorMessage]"
aws glue get-job-runs --job-name cafeteria-tratar-clima    --max-items 1 --query "JobRuns[0].[JobRunState,StartedOn,ErrorMessage]"
```

Estados: `STARTING` → `RUNNING` → `SUCCEEDED` (ou `FAILED` / `TIMEOUT`, com o motivo em `ErrorMessage`).
O de feriados leva uns 15 s; o de clima, alguns minutos.

Log do orquestrador (qual arquivo disparou qual job, e quando o crawler foi chamado):

```bash
aws logs tail /aws/lambda/cafeteria-orquestrar-pipeline --since 30m
```

Log do próprio job (prints do `tratar_*.py`; jobs Python Shell gravam neste grupo):

```bash
aws logs tail /aws-glue/python-jobs/output --since 30m
aws logs tail /aws-glue/python-jobs/error  --since 30m
```

### 3. Rodar um job manualmente

Útil para reprocessar a bronze sem chamar a API de novo (ex.: depois de mudar um `tratar_*.py`):

```bash
aws glue start-job-run --job-name cafeteria-tratar-feriados
aws glue start-job-run --job-name cafeteria-tratar-clima
```

Se aparecer `ConcurrentRunsExceededException`, o job já está rodando. Espere terminar.

### 4. Conferir a silver

```bash
aws s3 ls s3://<trusted>/silver/ --recursive
```

O esperado são 4 arquivos, um em cada pasta: `calendario/`, `clima_diario/`, `clima_horario/` e `feriados/`.

### 5. Crawler e tabelas do Athena

Estado do crawler:

```bash
aws glue get-crawler --name cafeteria-crawler-trusted --query "Crawler.[State,LastCrawl.Status,LastCrawl.ErrorMessage]"
```

Estados: `RUNNING` → `STOPPING` → `READY`. `STOPPING` é a fase final normal (gravando no catálogo), não é erro.
Quando estiver `READY`, o último crawl deve estar `SUCCEEDED`.

Rodar o crawler manualmente (precisa estar `READY`; se não, dá `CrawlerRunningException`):

```bash
aws glue start-crawler --name cafeteria-crawler-trusted
```

Listar as tabelas e para onde apontam:

```bash
aws glue get-tables --database-name cafeteria_catalog --query "TableList[].[Name,StorageDescriptor.Location]" --output table
```

Cada `Location` tem que ser uma **pasta** (`s3://<trusted>/silver/feriados/`). Se terminar em `.csv`, o Athena
devolve 0 linhas: veja [Problemas comuns](#problemas-comuns).

Testar no Athena (workgroup `cafeteria-workgroup`, database `cafeteria_catalog`):

```sql
SELECT * FROM cafeteria_catalog.clima_diario LIMIT 10;
SELECT * FROM cafeteria_catalog.calendario WHERE CAST(is_feriado AS varchar) = '1' LIMIT 10;
```

O crawler é chamado quando **cada** job termina. Se os dois jobs terminarem quase juntos, a segunda chamada
encontra o crawler ainda rodando e é ignorada. Então, se faltar alguma tabela, rode o crawler de novo.

### 6. Refazer a silver do zero

Apaga só a camada tratada; a bronze (dados brutos) continua lá e é reprocessada:

```bash
aws s3 rm s3://<trusted>/silver/ --recursive
aws glue start-job-run --job-name cafeteria-tratar-feriados
aws glue start-job-run --job-name cafeteria-tratar-clima
```

Quando os dois jobs estiverem `SUCCEEDED` e o crawler `READY`, rode o crawler mais uma vez para
garantir que as 4 tabelas estejam no catálogo. Tabelas cujos arquivos sumiram são removidas sozinhas do catálogo.

### 7. Camada gold (Grafana)

O gold roda sozinho depois da silver. Para rodar de novo na hora (ex.: antes de uma apresentação,
para pegar os pedidos de ontem):

```bash
aws glue start-job-run --job-name cafeteria-tratar-gold
aws glue get-job-runs --job-name cafeteria-tratar-gold --max-items 1 --query "JobRuns[0].[JobRunState,StartedOn,ErrorMessage]"
```

Leva 1 a 2 minutos (o job sobe dentro da VPC e instala o `pymysql`). Conferir o arquivo e a tabela:

```bash
aws s3 ls s3://<client>/gold/dashboard_gerencia/
```

```sql
SELECT secao, rotulo, diferenca, margem FROM cafeteria_catalog.dashboard_gerencia ORDER BY CAST(ordem AS integer);
```

São cerca de 18 linhas. Todas as colunas são texto; as consultas da dashboard convertem com `TRY_CAST`.
O cartão *Dados atualizados em*, no fim da dashboard, mostra quando o gold rodou.

## Ajustes comuns

- **Mudar os horários das extrações:** altere `cron_extracao_clima` / `cron_extracao_feriados` no `terraform/terraform.tfvars` e rode `terraform -chdir=terraform apply`.
- **Atualizar o código das lambdas ou dos jobs:** faça push no repo de dados e rode `terraform -chdir=terraform apply`. Ele baixa a versão de `dados_ref` (padrão `main`) e só atualiza o que mudou.
- **Rodar um tratamento manualmente:** `aws glue start-job-run --job-name cafeteria-tratar-clima`.
- **Trocar a senha do `developer`:** mude a `BACK_DB_PASSWORD`, rode `./ansible/deploy-db.sh` e `terraform -chdir=terraform apply` (este atualiza o job gold).

## Destruir

```bash
terraform -chdir=terraform destroy
```

Os buckets (inclusive todas as versões dos objetos) são esvaziados e apagados pelo
`terraform/scripts/s3_bucket.py`. Sem isso o destroy falharia com `BucketNotEmpty`.

## Problemas comuns

| Sintoma | Causa / solução |
|---|---|
| `ExpiredToken` / `InvalidClientTokenId` | A sessão do lab expirou. Refaça o passo 1. |
| `Nao foi possivel baixar ... do GitHub (status 404)` | O arquivo não está no `main` do repo de dados, ou `dados_ref` aponta para um branch/commit errado. |
| `[s3_bucket] AWS CLI ('aws') nao encontrada no PATH` | Instale a AWS CLI ou abra um terminal novo depois de instalar. |
| `python: command not found` no apply | Ajuste `python_cmd` no `terraform/terraform.tfvars` (ex.: `python3`). |
| Erro 403 em `aws_s3_object.glue_script` | Se o Academy também bloquear o upload pelo provider, envie os scripts pela CLI (`aws s3 cp tratar_*.py s3://<glue-scripts>/scripts/`) e me avise para trocar o recurso por `terraform_data`. |
| Job do Glue não dispara depois da lambda | Veja os logs de `/aws/lambda/cafeteria-orquestrar-pipeline`. O evento só é gerado para `.csv` em `bronze/clima/` ou `bronze/feriados/` no bucket raw. |
| Preview do Athena vazio (0 linhas) | A tabela aponta para um arquivo, não para uma pasta (ex.: `clima_diario_silver_csv`). Cada pasta da silver só pode ter um tipo de CSV. Apague o layout antigo e refaça a silver ([passo 6](#6-refazer-a-silver-do-zero)). |
| `CrawlerRunningException` | O crawler já está rodando (provavelmente iniciado pelo orquestrador). Espere ficar `READY` e rode de novo se faltar tabela. |
| `BACK_DB_PASSWORD vazia` no `terraform plan`/`apply` | A variável não está definida no terminal do Terraform. Veja [Definir as senhas](#3-definir-as-senhas). |
| Job `tratar-gold` falha com `Can't connect to MySQL` / `Access denied` | A carga do data lake rodou antes do `deploy-db.sh` (siga a ordem do passo a passo) ou a `BACK_DB_PASSWORD` do `terraform apply` era diferente da do `deploy-db.sh`. Corrija, rode o apply se mudou a senha e rode o gold de novo ([Camada gold](#7-camada-gold-grafana)). |
| Job `tratar-gold` falha com `Nenhum pedido encontrado no banco` | Ainda não há pedidos (só contam dias completos, até ontem). Rode de novo depois que a aplicação tiver pedidos. |
| Gold não rodou (`Gold aguardando a silver` no log do orquestrador) | Falta a silver de clima ou de feriados. Rode o tratamento que faltou ([Rodar um job manualmente](#3-rodar-um-job-manualmente)); quando ele terminar, o gold sai sozinho. |
| Dashboard da gerência vazia no Grafana | O gold ainda não terminou (veja o passo 6) ou falhou. Veja [Camada gold](#7-camada-gold-grafana). |
| `Unknown options: ...` no `aws` | Dois comandos colados na mesma linha. Rode um por vez. |
| `ConcurrentRunsExceededException` no log do orquestrador | Já havia um run do job em andamento. Não é erro: o job seguinte lê toda a bronze e pega o arquivo. |
| Ansible: `Permission denied (publickey)` | Confira se `~/.ssh/meupardechaves.pem` existe no WSL/Linux com `chmod 400` e se `key_name` bate com o par usado nas instâncias. |
| `gen_inventory` avisa que falta um output | O `terraform apply` não terminou. Rode `terraform -chdir=terraform apply` de novo e gere o inventário outra vez. |

