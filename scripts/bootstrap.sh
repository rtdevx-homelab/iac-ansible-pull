#!/usr/bin/env bash

# INFO:
# Bootstrap Ansible Pull on Ubuntu 24.04 LTS.
#
# Executed by Terraform remote-exec as root.
#
# Responsibilities:
#   - Install prerequisites
#   - Install QEMU Guest Agent
#   - Configure Ansible Pull
#   - Install systemd service and timer
#   - Execute initial configuration
#
# Cloud-Init owns:
#   - Hostname
#   - Networking
#   - svc-automation account
#   - SSH authorized keys

set -Eeuo pipefail

# INFO: Configuration

REPO_URL="https://github.com/rtdevx-homelab/iac-ansible-pull.git"

AUTOMATION_USER="svc-automation"

ANSIBLE_HOME="/home/${AUTOMATION_USER}"

ANSIBLE_DIR="${ANSIBLE_HOME}/.ansible/pull"

LOG_FILE="/var/log/ansible-pull.log"

PLAYBOOK="main.yml"


# INFO: Validate execution context

echo "Validating bootstrap environment..."

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Bootstrap must run as root."
    exit 1
fi

if ! id "${AUTOMATION_USER}" >/dev/null 2>&1; then
    echo "ERROR: ${AUTOMATION_USER} does not exist."
    echo "Cloud-Init must create the account before bootstrap."
    exit 1
fi

if [[ ! -d "${ANSIBLE_HOME}" ]]; then
    echo "ERROR: ${ANSIBLE_HOME} does not exist."
    exit 1
fi


# INFO: Install prerequisites

echo "Installing dependencies..."

export DEBIAN_FRONTEND=noninteractive

apt-get update

apt-get install -y \
    ansible-core \
    git \
    curl \
    qemu-guest-agent


