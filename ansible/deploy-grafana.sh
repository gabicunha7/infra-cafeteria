#!/bin/bash
# Cria os usuarios de leitura no MySQL e sobe o Grafana (com as dashboards) no front-a.
# Antes: terraform apply + gerar o inventario com o gen_inventory.py.
set -e
cd "$(dirname "$0")"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-galaxy collection install -r requirements.yml

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/grafana.yml "$@"
