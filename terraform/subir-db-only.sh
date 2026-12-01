#!/bin/bash
# ---------------------------------------------------------------------------
# Sobe SO o necessario para o banco + bucket raw (para fazer backup/dump):
#
#   - instancia db (+ volume EBS de dados, SG, subnet privada, NAT da AZ-a)
#   - bucket raw (+ versionamento, criptografia, bloqueio de acesso publico)
#   - front-a, APENAS como bastion/jump host para o SSH chegar na db
#     (a db fica em subnet privada e o SG dela so aceita SSH de dentro da VPC)
#
# NAO sobe: front-b, backends, ALBs, EFS, mensageria, buckets trusted/client,
# Glue, Athena, Lambdas, agendamentos.
#
# Depois do terraform, gera inventories/db-only.ini e roda playbooks/db.yml
# (MySQL no EBS, bind-address, schema da app, usuario do monitoramento e
# CloudWatch Agent).
#
# Uso:
#   export BACK_DB_PASSWORD='...'
#   export MONITOR_DB_PASSWORD='...'
#   ./subir-db-only.sh                 # argumentos extras vao pro terraform apply
#   ./subir-db-only.sh -auto-approve
# ---------------------------------------------------------------------------
set -euo pipefail
cd "$(dirname "$0")"
ANSIBLE_DIR="$(pwd)"
TF_DIR="$ANSIBLE_DIR/../terraform"

: "${BACK_DB_PASSWORD:?defina BACK_DB_PASSWORD antes de rodar este script}"
: "${MONITOR_DB_PASSWORD:?defina MONITOR_DB_PASSWORD antes de rodar este script}"

TARGETS=(
  # bastion (so SSH)
  -target=aws_instance.front_a
  -target=aws_route_table_association.public_front_a
  # banco
  -target=aws_instance.db
  -target=aws_volume_attachment.db_data
  -target=aws_route_table_association.private_db
  # bucket raw
  '-target=aws_s3_bucket.data["raw"]'
  '-target=aws_s3_bucket_versioning.data["raw"]'
  '-target=aws_s3_bucket_server_side_encryption_configuration.data["raw"]'
  '-target=aws_s3_bucket_public_access_block.data["raw"]'
)

echo ">> [1/3] terraform apply (somente db + bucket raw + bastion)"
cd "$TF_DIR"
terraform init -input=false
terraform apply -parallelism=3 "${TARGETS[@]}" "$@"

echo ">> [2/3] gerando inventories/db-only.ini"
mkdir -p "$ANSIBLE_DIR/inventories"
terraform output -json | python3 "$ANSIBLE_DIR/gen_inventory_db.py" > "$ANSIBLE_DIR/inventories/db-only.ini"
cat "$ANSIBLE_DIR/inventories/db-only.ini"

echo ">> [3/3] configurando o MySQL (playbooks/db.yml)"
cd "$ANSIBLE_DIR"
export ANSIBLE_HOST_KEY_CHECKING=False

# Instancia recem-criada: espera o SSH (via bastion) responder antes do playbook
ansible -i inventories/db-only.ini db -m ansible.builtin.wait_for_connection -a "timeout=300"

ansible-playbook -i inventories/db-only.ini playbooks/db.yml

echo
echo "Pronto. Para fazer o dump e mandar para o bucket raw:  ./backup-db.sh"
