#!/bin/bash
set -e
cd "$(dirname "$0")"
# Em /mnt/c (WSL) a pasta e "world writable" e o Ansible ignora o ansible.cfg
# dela; apontando explicitamente, ele usa.
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# BACK_DB_PASSWORD: senha do usuario "developer" (schema cafeteria, usado pelo back).
# Tem que ser a mesma usada depois no deploy-stack.sh.
: "${BACK_DB_PASSWORD:?defina BACK_DB_PASSWORD antes de rodar este script}"
# MONITOR_DB_PASSWORD: senha do usuario "monitor" (schema do monitoramento).
: "${MONITOR_DB_PASSWORD:?defina MONITOR_DB_PASSWORD antes de rodar este script}"
# GRAFANA_DB_PASSWORD: senha do usuario "grafana" (so leitura, dashboard de administracao).
: "${GRAFANA_DB_PASSWORD:?defina GRAFANA_DB_PASSWORD antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/db.yml "$@"
