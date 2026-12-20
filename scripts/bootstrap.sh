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


# INFO: Enable QEMU Guest Agent

echo "Enabling QEMU Guest Agent..."

systemctl enable --now qemu-guest-agent


# INFO: Configure passwordless sudo

echo "Configuring sudo access..."

cat >"/etc/sudoers.d/${AUTOMATION_USER}" <<EOF
${AUTOMATION_USER} ALL=(ALL) NOPASSWD:ALL
EOF

chmod 0440 "/etc/sudoers.d/${AUTOMATION_USER}"

visudo -cf "/etc/sudoers.d/${AUTOMATION_USER}"


# INFO: Prepare Ansible directories

echo "Preparing Ansible directories..."

install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0755 \
    "${ANSIBLE_DIR}"


# INFO: Prepare logging

echo "Preparing log file..."

touch "${LOG_FILE}"

chown "${AUTOMATION_USER}:${AUTOMATION_USER}" "${LOG_FILE}"

chmod 0640 "${LOG_FILE}"


