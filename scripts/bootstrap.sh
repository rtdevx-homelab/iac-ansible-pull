#!/usr/bin/env bash

# INFO:
# Bootstrap Ansible Pull on Ubuntu-based servers.
# Run as root (directly, via sudo, or through Terraform remote-exec).
#
# Responsibilities:
# - Create svc-automation if missing (reuse it otherwise)
# - Install prerequisites and QEMU Guest Agent
# - Configure sudo and Ansible working directories
# - Install the Ansible Pull wrapper, systemd service and timer
# - Execute initial configuration before enabling ongoing runs
#
# SSH keys, hostname and networking are managed separately
# (Cloud-Init in the Terraform/Proxmox deployment).

set -Eeuo pipefail

# INFO: Configuration
REPO_URL="https://github.com/rtdevx-homelab/iac-ansible-pull.git"
AUTOMATION_USER="svc-automation"
ANSIBLE_HOME="/home/${AUTOMATION_USER}"
ANSIBLE_DIR="${ANSIBLE_HOME}/.ansible/pull"
LOG_FILE="/var/log/ansible-pull.log"
PLAYBOOK="main.yml"
APT_LOCK_TIMEOUT=300

# INFO: Validate execution context
echo "Validating bootstrap environment..."
if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Bootstrap must run as root (use sudo)." >&2
    exit 1
fi

# INFO: Wait for Cloud-Init if used by this system.
# Cloud-Init can exit 2 after completing with recoverable warnings.
if command -v cloud-init >/dev/null 2>&1; then
    if cloud-init status --format=json 2>/dev/null | grep -q '"status": "disabled"'; then
        echo "Cloud-Init is disabled; skipping wait."
    else
        echo "Waiting for Cloud-Init..."
        if cloud-init status --wait; then
            echo "Cloud-Init completed successfully."
        else
            rc=$?
            case "${rc}" in
                2)
                    echo "WARNING: Cloud-Init completed with recoverable errors; review output." >&2
                    cloud-init status --long || true
                    ;;
                *)
                    echo "ERROR: Cloud-Init returned exit status ${rc}." >&2
                    cloud-init status --long || true
                    exit "${rc}"
                    ;;
            esac
        fi
    fi
fi

# INFO: Ensure automation account exists; preserve it on repeat runs.
echo "Ensuring ${AUTOMATION_USER} account exists..."
if ! id "${AUTOMATION_USER}" >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash "${AUTOMATION_USER}"
fi

# INFO: Ensure expected home path exists and is accessible.
# Do not recursively change ownership of existing home contents.
install -d \
    -o "${AUTOMATION_USER}" \
    -g "${AUTOMATION_USER}" \
    -m 0755 \
    "${ANSIBLE_HOME}"

# INFO: Install prerequisites; wait for the package manager lock.
echo "Installing dependencies..."
export DEBIAN_FRONTEND=noninteractive
apt-get -o DPkg::Lock::Timeout="${APT_LOCK_TIMEOUT}" update
apt-get -o DPkg::Lock::Timeout="${APT_LOCK_TIMEOUT}" install -y \
    ansible-core \
    git \
    curl \
    qemu-guest-agent

# INFO: Enable QEMU Guest Agent
echo "Enabling QEMU Guest Agent..."
systemctl enable --now qemu-guest-agent

# INFO: Configure and validate passwordless sudo
echo "Configuring sudo access..."
cat >"/etc/sudoers.d/${AUTOMATION_USER}" <<SUDOERS
${AUTOMATION_USER} ALL=(ALL) NOPASSWD:ALL
SUDOERS
chmod 0440 "/etc/sudoers.d/${AUTOMATION_USER}"
visudo -cf "/etc/sudoers.d/${AUTOMATION_USER}"

# INFO: Prepare Ansible directories; explicitly own the parent as well.
echo "Preparing Ansible directories..."
install -d -o "${AUTOMATION_USER}" -g "${AUTOMATION_USER}" -m 0755 \
    "${ANSIBLE_HOME}/.ansible"
install -d -o "${AUTOMATION_USER}" -g "${AUTOMATION_USER}" -m 0755 \
    "${ANSIBLE_DIR}"
install -d -o "${AUTOMATION_USER}" -g "${AUTOMATION_USER}" -m 0700 \
    "${ANSIBLE_HOME}/.ansible/tmp"
if ! runuser -u "${AUTOMATION_USER}" -- test -w "${ANSIBLE_HOME}/.ansible/tmp"; then
    echo "ERROR: Ansible temporary directory is not writable." >&2
    exit 1
fi

# INFO: Prepare logging
echo "Preparing log file..."
touch "${LOG_FILE}"
chown "${AUTOMATION_USER}:${AUTOMATION_USER}" "${LOG_FILE}"
chmod 0640 "${LOG_FILE}"

# INFO: Create stable Ansible Pull execution target.
# Privilege escalation belongs in main.yml (become: true), not in ansible-pull CLI.
echo "Creating Ansible Pull wrapper..."
cat >/usr/local/bin/ansible-pull-wrapper <<WRAPPER
#!/usr/bin/env bash
set -Eeuo pipefail
exec /usr/bin/ansible-pull \\
    --url "${REPO_URL}" \\
    --directory "${ANSIBLE_DIR}" \\
    --clean \\
    --connection local \\
    --inventory localhost, \\
    "${PLAYBOOK}"
WRAPPER
chmod 0755 /usr/local/bin/ansible-pull-wrapper

# INFO: Install systemd service
echo "Installing Ansible Pull service..."
cat >/etc/systemd/system/ansible-pull.service <<SERVICE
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
SERVICE

# INFO: Install systemd timer; enable only after the initial pull succeeds.
echo "Installing Ansible Pull timer..."
cat >/etc/systemd/system/ansible-pull.timer <<TIMER
[Unit]
Description=Run Ansible Pull hourly

[Timer]
OnBootSec=5m
OnUnitActiveSec=1h
RandomizedDelaySec=5m

[Install]
WantedBy=timers.target
TIMER

echo "Reloading and verifying systemd units..."
systemctl daemon-reload
systemd-analyze verify \
    /etc/systemd/system/ansible-pull.service \
    /etc/systemd/system/ansible-pull.timer

# INFO: Attempt configuration before enabling the timer.
echo "Executing initial Ansible Pull..."
if ! systemctl start ansible-pull.service; then
    echo "ERROR: Initial Ansible Pull failed." >&2
    echo "Last 50 lines of Ansible log:" >&2
    tail -n 50 "${LOG_FILE}" >&2
    exit 1
fi

echo "Enabling Ansible Pull timer..."
systemctl enable --now ansible-pull.timer

echo "Bootstrap complete."
systemctl list-timers ansible-pull.timer --no-pager
