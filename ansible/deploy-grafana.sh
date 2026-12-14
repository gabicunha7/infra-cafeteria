#!/bin/bash
set -e
cd "$(dirname "$0")"
# Em /mnt/c (WSL) a pasta e "world writable" e o Ansible ignora o ansible.cfg
# dela; apontando explicitamente, ele usa.
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# GRAFANA_ADMIN_PASS precisa estar no ambiente (a role "grafana" falha se estiver vazia).
# GRAFANA_ADMIN_USER e' opcional (padrao: admin).
: "${GRAFANA_ADMIN_PASS:?defina GRAFANA_ADMIN_PASS antes de rodar este script}"
# GRAFANA_DB_PASSWORD: usuario "grafana" do MySQL (criado pelo deploy-db.sh), usado
# pelo datasource da dashboard de administracao.
: "${GRAFANA_DB_PASSWORD:?defina GRAFANA_DB_PASSWORD antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-galaxy collection install -r requirements.yml

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/grafana.yml "$@"
