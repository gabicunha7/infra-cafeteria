#!/bin/bash
set -e
cd "$(dirname "$0")"

# GRAFANA_ADMIN_PASS precisa estar no ambiente (a role "grafana" falha se estiver vazia).
# GRAFANA_ADMIN_USER e' opcional (padrao: admin).
: "${GRAFANA_ADMIN_PASS:?defina GRAFANA_ADMIN_PASS antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-galaxy collection install -r requirements.yml

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/grafana.yml "$@"
