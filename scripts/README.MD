# Ansible Pull Bootstrap

This directory contains `bootstrap.sh`, a repeatable bootstrap for initialising Ansible Pull on supported Ubuntu-based servers. It can run manually or as part of automated provisioning.

## Quick start

On a server with the `svc-automation` account already provisioned, run the **reviewed, trusted** bootstrap directly from GitHub:

```bash
curl -fsSL https://raw.githubusercontent.com/rtdevx-homelab/iac-ansible-pull/main/scripts/bootstrap.sh | sudo bash
```

This one command installs the prerequisites, configures the Ansible Pull service and timer, and executes the initial `main.yml` configuration. **Review scripts before executing them as root**, and use a pinned commit when reproducibility matters. The script assumes that `svc-automation` and its home directory already exist; it does not create them.

The script is intentionally small in scope: it prepares the host for self-management, then hands ongoing configuration to Ansible. This README records the reasons behind a few less-obvious safeguards introduced while troubleshooting first-boot provisioning.

## Responsibilities

| Component | Responsibility |
|---|---|
| Terraform | Provision VMs, configure static IPv4 addresses and invoke bootstrap over SSH (`remote-exec`). |
| Cloud-Init | Configure hostname, networking, `svc-automation` and its authorised SSH keys. |
| `bootstrap.sh` | Install prerequisites, prepare Ansible files and permissions, install systemd units and run the initial pull. |
| Ansible Pull | Apply `main.yml` from Git and handle ongoing host configuration on a systemd timer. |

Bootstrap runs as **root**. On the Terraform path, Terraform first connects using `svc-automation`; for manual execution, an operator invokes the script on the server. The automation account must already exist. Bootstrap does **not** create users or manage SSH public keys. Later timer-triggered runs perform ongoing configuration.

## Execution

Terraform can retrieve and execute the published bootstrap using `remote-exec`, or the script can be executed manually using the command above. It requires root privileges and connectivity to package repositories and the Ansible Pull Git repository.

### Bootstrap sequence

1. Validate root execution and the existing `svc-automation` account/home directory.
2. Wait for Cloud-Init to complete, reporting recoverable warnings separately from fatal failures.
3. Install `ansible-core`, `git`, `curl` and `qemu-guest-agent` using bounded APT lock waiting.
4. Enable the QEMU Guest Agent service.
5. Configure and validate the required `svc-automation` sudo access.
6. Create the Ansible working and temporary directories with explicit ownership.
7. Install the Ansible Pull wrapper, systemd service and hourly timer; configure logging.
8. Validate systemd units, run `main.yml` once and enable the timer **only after initial success**.

> The published `bootstrap.sh` is the source of truth. Keep the implementation consistent with these documented behaviours.

## Design decisions and lessons learned

### Cloud-Init owns initial access

In the homelab Terraform workflow, Cloud-Init creates `svc-automation`, supplies its SSH public key and configures the static IP address. Bootstrap deliberately avoids duplicating those tasks. For manual execution on another server, arrange the user and SSH access beforehand as appropriate. Bootstrap cannot repair missing initial SSH access.

### Wait for Cloud-Init, but inspect degraded completion

`cloud-init status --wait` prevents bootstrap from racing Cloud-Init's first-boot work. A completed run can return status **2** for recoverable issues, which would otherwise terminate a script using `set -e`.

In this environment, `cloud-init status --long` reported `degraded done` with no fatal errors and a Proxmox-generated deprecated `user` directive warning. The bootstrap can report and tolerate this **known warning**; new or different recoverable errors should be reviewed rather than silently ignored.

### Don't compete with another APT process

Fresh VMs sometimes have another package operation running, leading to:

```text
Could not get lock /var/lib/dpkg/lock-frontend
```

For package installation, use a bounded APT lock wait, for example:

```bash
apt-get -o DPkg::Lock::Timeout=300 install -y \
    ansible-core git curl qemu-guest-agent
```

APT index updates have separate lock behaviour, so the timeout is not a universal solution to every APT lock. Inspect errors if an update still fails. **Never remove lock files or kill package processes as a normal bootstrap workaround.**

### Set ownership on *every* Ansible directory

The systemd service executes as `svc-automation`. Creating only the nested checkout directory can leave `.ansible` owned by root, making Ansible unable to create `.ansible/tmp`.

Bootstrap explicitly provisions these paths for `svc-automation`:

```text
/home/svc-automation/.ansible
/home/svc-automation/.ansible/pull
/home/svc-automation/.ansible/tmp
```

It also verifies the temporary directory is writable by the service account before launching Ansible.

### Keep privilege escalation inside the playbook

`ansible-pull` does not accept the `--become` argument used by `ansible-playbook`. Including it caused the CLI to print its help and exit unsuccessfully.

The wrapper uses an explicit local inventory and the repository's `main.yml` entry point. Where elevated privileges are needed, the playbook declares:

```yaml
- name: Configure host
  hosts: localhost
  connection: local
  become: true
```

Bootstrap currently configures passwordless sudo for `svc-automation`. This is a deliberate, privileged trust decision, appropriate for review and later tighter scoping.

### Run once before enabling the timer

Bootstrap starts `ansible-pull.service` immediately and checks its outcome before enabling `ansible-pull.timer`.

A failed initial pull must fail bootstrap rather than silently leaving a host waiting for its first scheduled run. The timer then invokes Ansible Pull hourly with a small random delay to spread load.

### QEMU Guest Agent is installed *inside* the VM

Enabling the agent in a Proxmox VM configuration does not install its Ubuntu package. Bootstrap installs and starts `qemu-guest-agent`.

Because VM IP addresses are managed statically through Terraform, bootstrap connectivity does not require agent-based IP discovery.

## Validation and troubleshooting

On a provisioned VM:

```bash
# Initialisation state and any warnings
cloud-init status --long

# QEMU agent
systemctl status qemu-guest-agent --no-pager

# Ansible service, timer and schedule
systemctl status ansible-pull.service --no-pager -l
systemctl status ansible-pull.timer --no-pager
systemctl list-timers ansible-pull.timer --no-pager

# Service logs (the unit appends stdout/stderr to this file)
sudo tail -n 100 /var/log/ansible-pull.log
sudo journalctl -u ansible-pull.service -n 50 --no-pager

# Permissions, if Ansible reports failures writing ~/.ansible/tmp
namei -l /home/svc-automation/.ansible/tmp
sudo -u svc-automation test -w /home/svc-automation/.ansible/tmp \
  && echo 'Ansible temp directory writable'
```

Common failure clues:

| Symptom | Check |
|---|---|
| Terraform cannot SSH | Cloud-Init account and public key, static IP, network reachability and the `id_homelab` private key on the management server. |
| Cloud-Init exits `2` | Review `cloud-init status --long`; distinguish known deprecation warnings from configuration failures. |
| APT returns `100` / lock message | Identify the active package process and review APT output; do not delete lock files. |
| `.ansible/tmp` permission denied | Ownership and write permissions on the *parent* `.ansible` directory as well as `tmp`. |
| Ansible Pull prints command-line help | Inspect the generated wrapper for unsupported options such as `--become`. |
| Systemd service fails | Inspect `/var/log/ansible-pull.log`, journal entries, playbook name and privilege escalation configuration. |

## Related ADRs

- **ADR-006:** `svc-automation` standard automation account
- **ADR-007:** Terraform-managed static IPv4 addressing
- **ADR-008:** Terraform `remote-exec` bootstrap
- **ADR-009:** Ansible Pull configuration model
- **ADR-011:** Cloud-Init limited to initial VM configuration

## Scope

Bootstrap is **not** the long-term configuration-management layer. Host hardening, patch policy, additional packages and workload roles belong in `iac-ansible-pull`. Keep bootstrap changes limited to reliable first-boot handover and document any new failure-handling behaviour here.