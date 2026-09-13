# Relatório de verificação — Terraform e Ansible (infra-cafeteria)

**Data da verificação:** 13/09/2026
**Projeto:** `infra-cafeteria` (pasta `Faculdade/infra-cafeteria`)
**Ambiente identificado:** AWS Academy Learner Lab (uso da role `LabRole` e workaround de `-refresh=false` para a SCP que bloqueia `s3:GetBucketObjectLockConfiguration`)

> **Atualização:** depois da primeira versão deste relatório, os itens de Ansible que dava para corrigir só editando arquivo já foram corrigidos e gravados na sua pasta. Os detalhes de cada correção estão nas seções abaixo, e a tabela final mostra o que ainda depende de você (rodar `terraform apply`, trocar a senha real do banco).

## Como a verificação foi feita

Não havia `terraform` nem `ansible` instalados na máquina, e o download do binário do Terraform (`releases.hashicorp.com`) foi bloqueado pela rede deste ambiente, então não foi possível rodar `terraform validate`/`plan` diretamente. Para compensar: (1) revisei manualmente todos os `.tf`, conferindo cada referência de recurso/variável; (2) instalei `ansible-core` via pip para rodar de fato `ansible-playbook --syntax-check` e `ansible-inventory` sobre os playbooks reais; (3) li o `terraform.tfstate` e o `terraform.tfstate.backup` diretamente como JSON para descobrir o que existe *de verdade* no state, já que não dava pra rodar `terraform output`.

## Descoberta importante: o state atual não tem ALB, EFS, S3, Glue nem Athena

Essa foi a parte mais relevante da checagem. Comparando `terraform.tfstate` (serial 604, o mais recente) com `terraform.tfstate.backup` (serial 590, ~2,5 segundos mais antigo):

- O **state atual (604)** só tem 19 recursos: a VPC, as 6 subnets, os 6 security groups originais (falta o `efs`) e as 6 instâncias EC2. **Não existe nenhum `aws_lb`, `aws_efs_file_system`, `aws_nat_gateway`, `aws_internet_gateway`, `aws_eip`, `aws_s3_bucket`, `aws_glue_*` ou `aws_athena_*`** — nem tabela de rota nenhuma.
- O **backup (590)**, levemente mais antigo, ainda tinha o EFS, o NAT Gateway, o Internet Gateway e o EIP — mas **também nunca teve** ALB, S3, Glue ou Athena.

Ou seja: pelo que o state mostra, hoje a infraestrutura real na AWS provavelmente não tem load balancer, nem EFS, nem NAT/Internet Gateway, nem os buckets de dados — mesmo esses recursos estando descritos em `alb.tf`, `efs.tf`, `s3.tf`, `glue.tf` e `athena.tf`. Isso é coerente com o `outputs` do próprio state estar **vazio (`{}`)** — como as saídas declaradas em `outputs.tf` dependem desses recursos, o Terraform não tem como calculá-las.

Isso explica, na prática, por que `terraform/outputs.json` e `ansible/tf_outputs.json` (que têm DNS de ALB e ID de EFS "bonitinhos") estão tão diferentes entre si e do state atual: eles foram capturados em aplicações anteriores, bem-sucedidas, que desde então foram destruídas/perdidas (comum em Lab do AWS Academy, cuja sessão expira e derruba a infra) e **não foram totalmente recriadas** na aplicação mais recente.

**O que isso significa na prática:** rodar só `terraform apply` de novo deve resolver — a config já descreve tudo certinho — mas vale rodar `terraform plan` primeiro pra ver exatamente o que ele pretende criar antes de aplicar, e não presumir que só faltam ajustes pequenos.

## Terraform

### O que está sendo criado (segundo o código)

- **Rede**: 1 VPC (`10.0.0.0/20`), 2 subnets públicas (front-a/front-b, uma por AZ), 3 subnets privadas (backend-a, backend-b, db) e 1 subnet privada de mensageria, com Internet Gateway, NAT Gateway e tabelas de rota públicas/privadas.
- **Computação (EC2)**: 2 instâncias de frontend (públicas), 2 de backend (privadas), 1 de banco de dados (privada, com `user_data` instalando `mysql-server`) e 1 de mensageria (RabbitMQ, privada). Todas Ubuntu, discos `gp3`.
- **Load Balancers**: um ALB público na frente do front-a/front-b e um ALB interno roteando entre backend-a/backend-b.
- **Segurança**: 7 security groups bem segmentados (ALB público, front, ALB interno, backend, db, EFS, mensageria), cada um liberando só o necessário do vizinho anterior na cadeia, mais SSH e node-exporter restritos à VPC (exceto SSH nas instâncias de front, que aceita `ssh_allowed_cidr`, hoje `0.0.0.0/0` — já sinalizado no próprio `.tfvars` como "só para dev").
- **Armazenamento**: EFS criptografado com mount targets nas subnets de front; 3 buckets S3 (`raw`, `trusted`, `client`) com sufixo aleatório, versionamento, criptografia AES256 e bloqueio de acesso público por padrão (`s3_buckets_public = false`).
- **Dados**: Glue Data Catalog com 1 crawler por bucket (usando a role `LabRole` do Academy) e um workgroup do Athena que grava resultados no bucket `client`, com expiração automática em 7 dias.

Como visto acima, **hoje só a rede básica (parcial), os security groups e as 6 instâncias EC2 existem de fato** — o resto está descrito no código mas não aplicado no momento.

### Consistência do código

Todas as referências entre arquivos batem: variáveis declaradas em `variables.tf` são todas usadas, os valores em `terraform.tfvars` respeitam os tipos e validações (CIDRs válidos, 2 AZs, 3 nomes de bucket), e todo `aws_security_group.X.id` / `aws_subnet.X.id` referenciado existe. As versões dos providers estão travadas dentro da constraint (`aws` em `~> 5.0` → lock em `5.100.0`; `random` em `~> 3.6` → lock em `3.9.0`). Não há sinais de erro de sintaxe HCL.

### Pontos de atenção

1. **`terraform/outputs.json` não pode ser confiavelmente regenerado agora.** Não é só uma questão de rodar o comando de novo: como o `outputs` do state atual está vazio (recursos ausentes, ver seção acima), `terraform output` hoje devolveria pouco ou nada. Isso só se resolve depois de um `terraform apply` que recrie ALB/EFS/S3/Glue/Athena.
2. ~~`.terraform.lock.hcl` estava no `.gitignore`~~ — **corrigido**: já não está mais ignorado (ver seção "O que já foi corrigido").
3. **State apenas local**, sem backend remoto — aceitável para um projeto individual de faculdade, mas sem locking nem histórico compartilhado caso mais de uma pessoa rode `apply`.
4. Os wrappers `apply.ps1`/`destroy.ps1` com `-refresh=false` estão bem documentados e fazem sentido no contexto do Academy (contornam a SCP que bloqueia refresh de bucket S3); só funcionam porque essa infraestrutura é sempre recriada do zero, como o próprio comentário no arquivo explica.

## Ansible

### O que existe

- **Inventário dinâmico via Terraform**: `gen_inventory.py` lê `terraform output -json` e gera `inventories/production.ini` com os grupos `front`, `backend`, `db` e as configurações de SSH (incluindo `ProxyCommand` para alcançar os hosts privados através do front-a, já que eles não têm IP público).
- **Playbooks**: `front.yml` (roles `docker` + `app`) e `back.yml` (roles `docker` + `app_back`), ambos com `become: true`.
- **Roles**: `docker` instala Docker Engine + `docker-compose-plugin` + SDK Python de forma idempotente; `app` e `app_back` sobem os containers do frontend e backend via `community.docker`, injetando variáveis de ambiente (DNS do ALB interno no front; host/porta/usuário/senha do banco no back).
- **Scripts utilitários**: `ping-front.sh`/`ping-back.sh` (módulo `ping`) e `deploy-front.sh`/`deploy-back.sh` (rodam os playbooks), todos apontando para `inventories/production.ini`.

### O que já foi corrigido

Editei os arquivos diretamente na sua pasta (não dava pra rodar comandos no seu computador nesta sessão por causa do bug de montagem do Windows, então cada mudança foi feita como edição de texto e regravada no lugar certo):

1. **Inventário regenerado com os IPs reais atuais.** Como não dava pra rodar `terraform output`, extraí os IPs diretamente dos atributos das 6 instâncias no `terraform.tfstate` (que existem de verdade) e regravei `ansible/inventories/production.ini`:
   - front-a: `34.201.137.245` · front-b: `3.237.177.28`
   - backend-a: `10.0.4.14` · backend-b: `10.0.5.154`
   - db: `10.0.6.33`

   **Atenção:** como o ALB interno e o EFS não existem no state atual, as variáveis `backend_alb_dns` e `efs_dns` ficaram de fora do inventário — de propósito. A role `app_back` vai falhar com "variável indefinida" se você tentar rodar `deploy-back.sh` agora, e isso é o comportamento correto: ela está te avisando que falta recriar o ALB antes de fazer deploy do backend.

2. **`gen_inventory.py` mais robusto**: agora, se um output esperado não existir (recurso ainda não criado), o script para com uma mensagem clara em vez de um `KeyError` cru; e `backend_alb_dns`/`efs_dns` viraram opcionais — se ausentes, o script avisa no terminal e simplesmente não escreve essas variáveis no inventário, em vez de quebrar a geração toda.

3. **Corrigido o aviso "Found both group and host with same name: db"**: o host all agora se chama `db-a` (grupo continua `[db]`), seguindo o mesmo padrão de `backend-a`/`backend-b`. E, para não depender do nome literal do host, `ansible/playbooks/roles/app_back/tasks/main.yml` agora busca o IP do banco via `hostvars[groups['db'][0]]['ansible_host']` em vez de `hostvars['db']['ansible_host']` — funciona não importa como o host se chame.

4. **Senha do banco tirada do texto puro.** `ansible/playbooks/roles/app_back/defaults/main.yml` agora lê `back_db_password` da variável de ambiente `BACK_DB_PASSWORD` (`lookup('env', 'BACK_DB_PASSWORD')`), com um `assert` no início da role que falha com uma mensagem clara se ela estiver vazia. Para rodar o deploy do backend agora você precisa exportar a senha antes:
   ```bash
   export BACK_DB_PASSWORD='sua-senha-aqui'
   ./deploy-back.sh
   ```
   **Isso não substitui trocar a senha real do banco** — só tira o valor fixo do código. Como `sptech@2026` já esteve em texto puro no repositório, meu conselho é trocar essa senha na instância de banco assim que possível.

5. **`ansible-galaxy collection install -r requirements.yml` adicionado** no início de `deploy-front.sh` e `deploy-back.sh` — agora os dois scripts garantem que a collection `community.docker` está instalada antes de chamar `ansible-playbook`, então uma máquina de controle nova não quebra mais com "couldn't resolve module/action".

6. **`.terraform.lock.hcl` não está mais no `.gitignore`** — vai passar a ser versionado, garantindo que todo mundo (e o CI) use as mesmas versões de provider. (Percebi que esse arquivo já tinha sido editado por fora entre minhas duas tentativas de gravação — a remoção da linha já estava lá; só completei com o comentário explicando o porquê.)

Rodei `ansible-playbook --syntax-check` de novo nos dois playbooks depois dessas mudanças: o aviso de nome duplicado sumiu do `ansible-inventory --graph`, e os playbooks continuam com sintaxe válida (o único erro que resta, "couldn't resolve module 'community.docker...'", é só porque essa collection não está instalada *neste ambiente de verificação* — o Ansible Galaxy estava bloqueado na rede daqui — e não é um problema do projeto).

### O que ainda depende de você

- **Rodar `terraform plan`/`apply`** para recriar ALB, EFS, NAT Gateway, S3, Glue e Athena, e só depois regenerar o inventário de verdade com `terraform output -json | python3 ansible/gen_inventory.py > ansible/inventories/production.ini` (assim `backend_alb_dns`/`efs_dns` voltam a aparecer).
- **Trocar a senha real do banco** — não consigo alcançar a instância do MySQL a partir daqui.
- **Decidir sobre o EFS**: hoje ele não existe no state, e mesmo quando existir, nenhuma role do Ansible monta o filesystem nas instâncias de front (falta instalar `amazon-efs-utils` e montar via `fstab`/`mount`). Se ainda for necessário para a aplicação, posso escrever essa automação — me avise se quer isso feito agora ou só depois que o `apply` recriar o EFS.
- Um arquivo solto, `ansible/tf_outputs.json`, é uma cópia manual antiga de outputs que nenhum script lê — ele ficou desatualizado e pode ser apagado com segurança; não mexi nele porque apagar exigiria uma permissão separada sua.

## Resumo do que precisa de ação

| Prioridade | Item | Onde | Status |
|---|---|---|---|
| Alta | Rodar `terraform plan`/`apply` para recriar ALB, EFS, NAT/IGW, S3, Glue, Athena | `terraform/` | **Pendente — só você pode rodar** |
| Alta | Regenerar `inventories/production.ini` com os outputs reais | `ansible/` | **Feito parcialmente** (IPs das instâncias atualizados; ALB/EFS voltam depois do apply) |
| Alta | Trocar a senha real do banco (não só o código) | banco MySQL na instância `db` | **Pendente — só você pode rodar** |
| Alta | Tirar a senha do texto puro no código | `ansible/playbooks/roles/app_back/defaults/main.yml` | **Feito** |
| Média | Instalar a collection automaticamente no deploy | `ansible/deploy-front.sh`, `deploy-back.sh` | **Feito** |
| Média | Resolver o aviso "group and host with same name: db" | `ansible/gen_inventory.py`, `roles/app_back` | **Feito** |
| Baixa | Versionar `.terraform.lock.hcl` | `terraform/.gitignore` | **Feito** |
| Baixa | Montar o EFS de fato nas instâncias de front via Ansible | `ansible/playbooks/roles/app` | **Pendente — aguardando decisão sua** |
| Baixa | Apagar `ansible/tf_outputs.json` (arquivo solto e desatualizado) | `ansible/` | **Pendente — aguardando sua confirmação** |

Fora isso, o desenho geral do Terraform (rede segmentada, security groups em cadeia, buckets privados por padrão, versões de provider travadas) está sólido e segue boas práticas — o problema real não é o código, é que a última aplicação não recriou tudo que o código descreve.
