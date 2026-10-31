#!/bin/bash
set -e
cd "$(dirname "$0")"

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
