#!/usr/bin/env bash

# INFO: Usage:

###############################################################################################################
# sudo apt update && sudo apt install -y curl
# bash <(curl -fsSL https://raw.githubusercontent.com/rtdevx-homelab/iac-ansible-pull/main/scripts/bootstrap.sh)
#
# ! This config is being pulled by cloudinit image - as configured in:
# ! /mnt/pve/nfs-pve/snippets/user-data.yaml
#
###############################################################################################################

set -Eeuo pipefail

# INFO: Configuration

REPO_URL="https://github.com/rtdevx-homelab/iac-ansible-pull.git"

AUTOMATION_USER="svc-automation"

ANSIBLE_HOME="/home/${AUTOMATION_USER}"

LOG_FILE="/var/log/ansible-pull.log"

SSH_PUBLIC_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILdUfvc58fZMjsRlViSpC8RS7VFHC4bNVy6GAmwjLbnv id_homelab"

# INFO: Ensure svc-automation user exists
# NOTE: Bootstrap owns user creation.

echo "Ensuring ${AUTOMATION_USER} user exists..."

if ! id "${AUTOMATION_USER}" >/dev/null 2>&1; then

    useradd \
        --create-home \
        --shell /bin/bash \
        "${AUTOMATION_USER}"

fi

# INFO: Configure passwordless sudo

echo "Configuring sudo access..."

cat >"/etc/sudoers.d/${AUTOMATION_USER}" <<EOF
${AUTOMATION_USER} ALL=(ALL) NOPASSWD:ALL
EOF

chmod 0440 "/etc/sudoers.d/${AUTOMATION_USER}"

# INFO: Configure SSH access
# NOTE: Bootstrap owns SSH key configuration.

echo "Configuring SSH access..."

install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0700 \
    "${ANSIBLE_HOME}/.ssh"

touch "${ANSIBLE_HOME}/.ssh/authorized_keys"

grep -qxF "${SSH_PUBLIC_KEY}" \
    "${ANSIBLE_HOME}/.ssh/authorized_keys" || \
    echo "${SSH_PUBLIC_KEY}" >> "${ANSIBLE_HOME}/.ssh/authorized_keys"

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
    curl

# INFO: Prepare directories

echo "Preparing directories..."

install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0755 \
    "${ANSIBLE_HOME}/.ansible/pull"

# INFO: Prepare logging

echo "Preparing log file..."

touch "${LOG_FILE}"

chown "${AUTOMATION_USER}:${AUTOMATION_USER}" "${LOG_FILE}"

chmod 0644 "${LOG_FILE}"

# INFO: Create ansible-pull wrapper
# NOTE: Wrapper provides a stable execution target for systemd.

echo "Creating ansible-pull wrapper..."

cat >/usr/local/bin/ansible-pull-wrapper <<EOF
#!/usr/bin/env bash

exec /usr/bin/ansible-pull \
    --url ${REPO_URL} \
    --clean
EOF

chmod 0755 /usr/local/bin/ansible-pull-wrapper

# INFO: Install systemd service

echo "Installing ansible-pull service..."

cat >/etc/systemd/system/ansible-pull.service <<EOF
[Unit]
Description=Ansible Pull

[Service]
Type=oneshot

User=${AUTOMATION_USER}

WorkingDirectory=${ANSIBLE_HOME}

ExecStart=/usr/local/bin/ansible-pull-wrapper

StandardOutput=append:${LOG_FILE}
StandardError=append:${LOG_FILE}
EOF

# INFO: Install systemd timer
# NOTE: Run hourly with a small random delay.

echo "Installing ansible-pull timer..."

cat >/etc/systemd/system/ansible-pull.timer <<EOF
[Unit]
Description=Run ansible-pull every hour

[Timer]
OnBootSec=5m
OnUnitActiveSec=1h
RandomizedDelaySec=5m

[Install]
WantedBy=timers.target
EOF

# INFO: Enable timer

echo "Reloading systemd..."

systemctl daemon-reload

systemctl enable --now ansible-pull.timer

# INFO: Perform initial pull immediately
# NOTE: Avoid waiting for the first timer interval.

echo "Executing initial ansible-pull..."

systemctl start ansible-pull.service

# INFO: Completion

echo "Bootstrap complete."