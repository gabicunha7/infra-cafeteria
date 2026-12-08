#!/bin/bash
set -e
cd "$(dirname "$0")"
# Em /mnt/c (WSL) a pasta e "world writable" e o Ansible ignora o ansible.cfg
# dela; apontando explicitamente, ele usa.
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible messaging \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  -m ping
