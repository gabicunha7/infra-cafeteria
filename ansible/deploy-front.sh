#!/bin/bash
set -e
cd "$(dirname "$0")"

export ANSIBLE_HOST_KEY_CHECKING=False

ansible-galaxy collection install -r requirements.yml

ansible-playbook \
  -i inventories/production.ini \
  --private-key ~/.ssh/meupardechaves.pem \
  -u ubuntu \
  playbooks/front.yml "$@"
