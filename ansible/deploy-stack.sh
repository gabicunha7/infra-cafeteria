#!/bin/bash
set -e
cd "$(dirname "$0")"
# Em /mnt/c (WSL) a pasta e "world writable" e o Ansible ignora o ansible.cfg
# dela; apontando explicitamente, ele usa.
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# BACK_DB_PASSWORD precisa estar no ambiente (a role "stack" falha se estiver vazia).
: "${BACK_DB_PASSWORD:?defina BACK_DB_PASSWORD antes de rodar este script}"
: "${MONITOR_DB_PASSWORD:?defina MONITOR_DB_PASSWORD antes de rodar este script}"
: "${RABBITMQ_PASS:?defina RABBITMQ_PASS antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-galaxy collection install -r requirements.yml

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/stack.yml "$@"
