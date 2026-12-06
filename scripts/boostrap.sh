#!/usr/bin/env bash
set -e

# INFO: Configuration
REPO_URL="https://github.com/rtdevx-homelab/iac-ansible-pull"
RAW_URL="https://raw.githubusercontent.com/rtdevx-homelab/iac-ansible-pull/main"

# INFO: Ensure ansible user exists
echo "Ensuring svc-automation user exists..."

if ! id svc-automation >/dev/null 2>&1; then

  useradd \
      --create-home \
      --shell /bin/bash \
      svc-automation

fi


# INFO: Configure passwordless sudo for ansible user
echo "Configuring sudo privileges..."
echo "svc-automation ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/svc-automation >/dev/null
sudo chmod 440 /etc/sudoers.d/svc-automation

# INFO: Prepare SSH directory for ansible user
echo "Preparing SSH directory for svc-automation user..."

sudo -u svc-automation mkdir -p /home/svc-automation/.ssh
sudo chmod 700 /home/svc-automation/.ssh
sudo chown svc-automation:svc-automation /home/svc-automation/.ssh

# INFO: Install dependencies
echo "Installing dependencies..."
sudo apt update -y
sudo apt install -y ansible git curl

# INFO: Prepare logfile
echo "Preparing logfile..."
sudo touch /var/log/ansible.log
sudo chown svc-automation:svc-automation /var/log/ansible.log
sudo chmod 0644 /var/log/ansible.log

# INFO: Prepare ansible working directory
echo "Preparing ansible working directory..."
sudo -u svc-automation mkdir -p /home/svc-automation/.ansible/pull
sudo chown -R svc-automation:svc-automation /home/svc-automation/.ansible

# INFO: Create ansible-pull wrapper
echo "Creating ansible-pull wrapper..."
sudo tee /usr/local/bin/ansible-pull-wrapper >/dev/null <<EOF
#!/usr/bin/env bash
/usr/bin/ansible-pull -U "$REPO_URL" --clean
EOF

sudo chmod +x /usr/local/bin/ansible-pull-wrapper

# INFO: Install systemd service and timer
echo "Installing systemd service and timer..."

sudo curl -s -o /etc/systemd/system/ansible-pull.service \
  "$RAW_URL/roles/base/files/ansible_setup/ansible-pull.service"

sudo curl -s -o /etc/systemd/system/ansible-pull.timer \
  "$RAW_URL/roles/base/files/ansible_setup/ansible-pull.timer"

# INFO: Reload systemd and enable timer
echo "Reloading systemd and enabling timer..."
sudo systemctl daemon-reload
sudo systemctl enable --now ansible-pull.service
sudo systemctl enable --now ansible-pull.timer

# INFO: Bootstrap complete
echo "Bootstrap complete."