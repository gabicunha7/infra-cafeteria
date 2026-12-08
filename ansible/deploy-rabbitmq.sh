#!/bin/bash
set -e
cd "$(dirname "$0")"
# Em /mnt/c (WSL) a pasta e "world writable" e o Ansible ignora o ansible.cfg
# dela; apontando explicitamente, ele usa.
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# RABBITMQ_PASS precisa estar no ambiente (a role "rabbitmq" falha se estiver vazia).
# RABBITMQ_USER e' opcional (padrao: kento).
: "${RABBITMQ_PASS:?defina RABBITMQ_PASS antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-galaxy collection install -r requirements.yml

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/rabbitmq.yml "$@"
