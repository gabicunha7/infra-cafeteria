#!/bin/bash
set -e
cd "$(dirname "$0")"

# RABBITMQ_PASS precisa ser a mesma usada no deploy-rabbitmq.sh / deploy-stack.sh.
: "${RABBITMQ_PASS:?defina RABBITMQ_PASS antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/verify-messaging.yml "$@"
