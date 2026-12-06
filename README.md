# iac-ansible-pull
Ansible pull repository for Ubuntu-based Servers and Desktops.

# Usage

```SHELL
sudo apt update && sudo apt install -y curl
bash <(curl -s https://raw.githubusercontent.com/rtdevx-homelab/iac-ansible-pull/main/scripts/bootstrap.sh)
```

`scripts/bootstrap.sh` is creating `/usr/local/bin/ansible-wrapper` ececutable as well as `systemd`
