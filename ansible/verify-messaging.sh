#!/bin/bash
set -e
cd "$(dirname "$0")"
# Em /mnt/c (WSL) a pasta e "world writable" e o Ansible ignora o ansible.cfg
# dela; apontando explicitamente, ele usa.
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# RABBITMQ_PASS precisa ser a mesma usada no deploy-rabbitmq.sh / deploy-stack.sh.
: "${RABBITMQ_PASS:?defina RABBITMQ_PASS antes de rodar este script}"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/verify-messaging.yml "$@"
