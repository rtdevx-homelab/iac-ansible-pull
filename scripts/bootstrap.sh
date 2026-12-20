#!/usr/bin/env bash

# INFO:
# Bootstrap Ansible Pull on Ubuntu 24.04 LTS.
#
# Executed by Terraform remote-exec as root.
#
# Responsibilities:
# - Install prerequisites
# - Configure svc-automation SSH access
# - Install QEMU Guest Agent
# - Configure Ansible Pull
# - Install systemd service and timer
# - Execute initial configuration
#
# Cloud-Init owns:
# - Hostname
# - Networking
# - svc-automation account

set -Eeuo pipefail

# INFO: Configuration

REPO_URL="https://github.com/rtdevx-homelab/iac-ansible-pull.git"

AUTOMATION_USER="svc-automation"

ANSIBLE_HOME="/home/${AUTOMATION_USER}"

ANSIBLE_DIR="${ANSIBLE_HOME}/.ansible/pull"

LOG_FILE="/var/log/ansible-pull.log"

PLAYBOOK="main.yml"

SSH_PUBLIC_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILdUfvc58fZMjsRlViSpC8RS7VFHC4bNVy6GAmwjLbnv id_homelab"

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

# INFO: Configure SSH access

echo "Configuring SSH access..."

install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0700 \
    "${ANSIBLE_HOME}/.ssh"

touch "${ANSIBLE_HOME}/.ssh/authorized_keys"

if ! grep -qxF "${SSH_PUBLIC_KEY}" \
    "${ANSIBLE_HOME}/.ssh/authorized_keys"; then

    echo "${SSH_PUBLIC_KEY}" \
        >> "${ANSIBLE_HOME}/.ssh/authorized_keys"

fi

chown -R \
    "${AUTOMATION_USER}:${AUTOMATION_USER}" \
    "${ANSIBLE_HOME}/.ssh"

chmod 0700 "${ANSIBLE_HOME}/.ssh"

chmod 0600 "${ANSIBLE_HOME}/.ssh/authorized_keys"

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
    "${ANSIBLE_HOME}/.ansible"

install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0755 \
    "${ANSIBLE_DIR}"

install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0700 \
    "${ANSIBLE_HOME}/.ansible/tmp"

# INFO: Validate permissions

if ! runuser -u "${AUTOMATION_USER}" -- \
    test -w "${ANSIBLE_HOME}/.ansible/tmp"; then

    echo "ERROR: Ansible temporary directory is not writable."
    exit 1

fi

# INFO: Prepare logging

echo "Preparing log file..."

touch "${LOG_FILE}"

chown "${AUTOMATION_USER}:${AUTOMATION_USER}" "${LOG_FILE}"

chmod 0640 "${LOG_FILE}"

# INFO: Create Ansible Pull wrapper

echo "Creating Ansible Pull wrapper..."

cat >/usr/local/bin/ansible-pull-wrapper <<EOF
#!/usr/bin/env bash

set -Eeuo pipefail

exec /usr/bin/ansible-pull \\
    --url "${REPO_URL}" \\
    --directory "${ANSIBLE_DIR}" \\
    --clean \\
    --connection local \\
    --inventory localhost, \\
    "${PLAYBOOK}"
EOF

chmod 0755 /usr/local/bin/ansible-pull-wrapper

# INFO: Install systemd service

echo "Installing Ansible Pull service..."

cat >/etc/systemd/system/ansible-pull.service <<EOF
[Unit]
Description=Ansible Pull Configuration Management
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot

User=${AUTOMATION_USER}

WorkingDirectory=${ANSIBLE_HOME}

ExecStart=/usr/local/bin/ansible-pull-wrapper

StandardOutput=append:${LOG_FILE}
StandardError=append:${LOG_FILE}

[Install]
WantedBy=multi-user.target
EOF

# INFO: Install systemd timer

echo "Installing Ansible Pull timer..."

cat >/etc/systemd/system/ansible-pull.timer <<EOF
[Unit]
Description=Run Ansible Pull hourly

[Timer]
OnBootSec=5m
OnUnitActiveSec=1h
RandomizedDelaySec=5m

[Install]
WantedBy=timers.target
EOF

# INFO: Reload systemd

echo "Reloading systemd..."

systemctl daemon-reload

# INFO: Validate service configuration

echo "Validating systemd units..."

systemd-analyze verify \
    /etc/systemd/system/ansible-pull.service \
    /etc/systemd/system/ansible-pull.timer

# INFO: Execute initial configuration

echo "Executing initial Ansible Pull..."

if ! systemctl start ansible-pull.service; then

    echo "ERROR: Initial Ansible Pull failed."

    echo "Last 50 lines of Ansible log:"

    tail -n 50 "${LOG_FILE}"

    exit 1

fi

# INFO: Enable timer after successful configuration

echo "Enabling Ansible Pull timer..."

systemctl enable --now ansible-pull.timer

# INFO: Completion

echo "Bootstrap complete."

systemctl list-timers ansible-pull.timer --no-pager