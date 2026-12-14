#!/usr/bin/env python3
"""
Gera infra-cafeteria/ansible/inventories/production.ini a partir dos outputs do Terraform.

Cada host de [front] e [backend] recebe tambem um host var "swarm_addr":
o IP PRIVADO (dentro da VPC) usado pela role "swarm" como advertise_addr /
remote_addrs do Docker Swarm. Para o front isso e' diferente de
"ansible_host" (que continua sendo o IP publico, usado so' para SSH) -
o swarm nunca deve anunciar/discar o IP publico.

Uso:
  cd infra-cafeteria/terraform
  terraform output -json | python3 ../ansible/gen_inventory.py -o ../ansible/inventories/production.ini
"""

import json
import sys


def carregar_json_stdin():
    raw = sys.stdin.buffer.read()

    if raw.startswith(b"\xff\xfe"):
        texto = raw.decode("utf-16-le")
    elif raw.startswith(b"\xfe\xff"):
        texto = raw.decode("utf-16-be")
    elif raw.startswith(b"\xef\xbb\xbf"):
        texto = raw.decode("utf-8-sig")
    else:
        texto = raw.decode("utf-8")

    texto = texto.lstrip("﻿")

    return json.loads(texto)


def carregar_outputs_do_state():
    """Sem nada no stdin: le os outputs direto do terraform/terraform.tfstate.

    Mesmo formato do "terraform output -json" ({nome: {"value": ...}}), entao
    funciona no WSL mesmo quando o terraform so esta instalado no Windows.
    """
    import os
    state = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "terraform", "terraform.tfstate")
    with open(state, encoding="utf-8") as f:
        outputs = json.load(f).get("outputs", {})
    if not outputs:
        sys.exit(f"[gen_inventory] ERRO: {state} nao tem outputs. Rode o terraform apply primeiro.")
    print(f"[gen_inventory] lendo os outputs de {os.path.normpath(state)}", file=sys.stderr)
    return outputs


# Com o output do terraform no stdin (pipe), usa ele; rodando direto no
# terminal (stdin interativo), le o state em vez de ficar esperando entrada.
data = carregar_outputs_do_state() if sys.stdin.isatty() else carregar_json_stdin()


def val(key, required=True):
    """Le um output do terraform. Se 'required' e o output nao existe, aborta
    com uma mensagem explicando o motivo mais provavel (recurso ainda nao
    criado / apply incompleto) em vez de estourar um KeyError cru."""
    if key not in data:
        if required:
            sys.exit(
                f"[gen_inventory] ERRO: output '{key}' nao foi encontrado no "
                f"'terraform output -json'.\n"
                f"Isso normalmente significa que o recurso correspondente ainda "
                f"nao existe no state (apply incompleto, recurso destruido, ou "
                f"'terraform apply' ainda nao foi rodado depois da ultima mudanca).\n"
                f"Rode 'terraform apply' em infra-cafeteria/terraform/ e gere o "
                f"inventario de novo."
            )
        return None
    return data[key]["value"]


SSH_KEY = "~/.ssh/meupardechaves.pem"

# ProxyJump (-o ProxyJump=...) nao herda a chave privada (-i) passada na
# conexao principal, entao o salto pelo front-a cai nas chaves default
# (id_rsa/id_ed25519), nenhuma existe, e da "Permission denied (publickey)".
# ProxyCommand explicito resolve isso porque embute o -i certo no proprio
# comando do jump.
proxy_command = (
    f'ssh -i {SSH_KEY} -o StrictHostKeyChecking=no -W %h:%p '
    f'ubuntu@{val("front_a_public_ip")}'
)

# alb_backend_dns e efs_dns_name dependem do ALB interno e do EFS existirem de
# fato no state. Sao tratados como opcionais aqui (nao derrubam a geracao do
# inventario inteiro): se estiverem ausentes, avisamos no stderr e deixamos de
# fora do [all:vars] - assim, se a role app/app_back tentar usa-los antes de
# terraform apply recriar esses recursos, o Ansible falha com "variavel
# indefinida" (comportamento correto) em vez de conectar num DNS que nao existe.
backend_alb_dns = val("alb_backend_dns", required=False)
efs_dns = val("efs_dns_name", required=False)

# A instancia de mensageria (RabbitMQ) e' opcional: se o output ainda nao
# existe no state (terraform apply pendente), o grupo [messaging] fica de fora
# e o resto do inventario continua sendo gerado normalmente.
messaging_ip = val("messaging_private_ip", required=False)
if messaging_ip:
    messaging_block = f"[messaging]\nmessaging-b ansible_host={messaging_ip}\n\n"
    private_children = "backend\ndb\nmessaging"
else:
    messaging_block = ""
    private_children = "backend\ndb"
    print(
        "[gen_inventory] AVISO: output 'messaging_private_ip' ausente - rode "
        "'terraform apply' para criar/registrar a instancia de mensageria.",
        file=sys.stderr,
    )

# A instancia do Grafana e' publica (SSH direto, sem ProxyCommand) e tambem
# opcional: sem o output 'grafana_public_ip' o grupo [grafana] fica de fora.
# As variaveis do Athena vao em [grafana:vars] para a role provisionar o
# datasource apontando para o catalogo do Glue e o bucket client.
grafana_ip = val("grafana_public_ip", required=False)
if grafana_ip:
    athena_db = val("glue_database_name", required=False)
    athena_wg = val("athena_workgroup_name", required=False)
    athena_out = val("athena_results_location", required=False)
    region = val("aws_region", required=False)
    grafana_vars = [
        f"aws_region={region}" if region else None,
        f"athena_database={athena_db}" if athena_db else None,
        f"athena_workgroup={athena_wg}" if athena_wg else None,
        f"athena_output_location={athena_out}" if athena_out else None,
    ]
    grafana_vars = [v for v in grafana_vars if v]
    grafana_block = (
        f"[grafana]\ngrafana-a ansible_host={grafana_ip}\n\n"
        "[grafana:vars]\n" + "\n".join(grafana_vars) + "\n\n"
    )
else:
    grafana_block = ""
    print(
        "[gen_inventory] AVISO: output 'grafana_public_ip' ausente - rode "
        "'terraform apply' para criar/registrar a instancia do Grafana.",
        file=sys.stderr,
    )

extra_vars_lines = []
if backend_alb_dns:
    extra_vars_lines.append(f"backend_alb_dns={backend_alb_dns}")
else:
    print(
        "[gen_inventory] AVISO: output 'alb_backend_dns' ausente - o ALB interno "
        "provavelmente nao existe no state atual. A role app_back vai falhar "
        "(variavel indefinida) ate o terraform apply recriar o ALB.",
        file=sys.stderr,
    )

if efs_dns:
    extra_vars_lines.append(f"efs_dns={efs_dns}")
else:
    print(
        "[gen_inventory] AVISO: output 'efs_dns_name' ausente - o EFS "
        "provavelmente nao existe no state atual.",
        file=sys.stderr,
    )

# Bucket "raw" (bronze) usado pelo backend para guardar imagens de produto.
# O nome tem sufixo aleatorio e muda a cada terraform apply em conta nova,
# entao vem do output do terraform em vez de ficar fixo no codigo do backend.
s3_buckets = val("s3_bucket_names", required=False) or {}
s3_bucket_raw = s3_buckets.get("raw")
if s3_bucket_raw:
    extra_vars_lines.append(f"s3_bucket_raw={s3_bucket_raw}")
else:
    print(
        "[gen_inventory] AVISO: output 's3_bucket_names' ausente - o backend "
        "vai falhar no deploy ate o terraform apply criar os buckets "
        "(ou passe -e s3_bucket_raw=<nome>).",
        file=sys.stderr,
    )

extra_vars_block = ("\n".join(extra_vars_lines) + "\n") if extra_vars_lines else ""

# Observacao sobre o grupo/host [db]: o host e chamado "db-a" (nao "db") de
# propósito, para nao colidir com o nome do grupo "db" - o Ansible aceita grupo
# e host com o mesmo nome, mas avisa que isso e ambiguo. As roles devem pegar o
# host via groups['db'][0] em vez de literalmente hostvars['db'].
out = f"""[front]
front-a ansible_host={val("front_a_public_ip")} swarm_addr={val("front_a_private_ip")}
front-b ansible_host={val("front_b_public_ip")} swarm_addr={val("front_b_private_ip")}

[backend]
backend-a ansible_host={val("backend_a_private_ip")} swarm_addr={val("backend_a_private_ip")}
backend-b ansible_host={val("backend_b_private_ip")} swarm_addr={val("backend_b_private_ip")}

[db]
db-a ansible_host={val("db_private_ip")}

{messaging_block}{grafana_block}[private:children]
{private_children}

[all:vars]
ansible_user=ubuntu
ansible_ssh_private_key_file={SSH_KEY}
ansible_ssh_common_args='-o StrictHostKeyChecking=no -o ConnectTimeout=10'
{extra_vars_block}[private:vars]
ansible_ssh_common_args='-o StrictHostKeyChecking=no -o ConnectTimeout=10 -o ProxyCommand="{proxy_command}"'
"""

# Com -o <arquivo> o proprio script grava em UTF-8. Redirecionar com ">" no
# PowerShell grava em UTF-16, que o Ansible nao le ("host range must be begin:end").
if len(sys.argv) == 3 and sys.argv[1] in ("-o", "--output"):
    with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as f:
        f.write(out.strip() + "\n")
    print(f"[gen_inventory] inventario gravado em {sys.argv[2]}", file=sys.stderr)
else:
    print(out.strip())
