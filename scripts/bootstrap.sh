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

