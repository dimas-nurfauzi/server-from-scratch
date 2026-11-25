# server-from-scratch

Build a small production-style server from zero, run a real app on it, back it
up, prove the restore works, and monitor it. Everything is code, so the whole
server can be rebuilt with one command.

The app is [invoicing-saas](https://github.com/dimas-nurfauzi/invoicing-saas),
a Spring Boot + PostgreSQL API.

**Status:** work in progress. Steps 1 and 2 are done.

## Quick start

Needs Multipass, Ansible, make and jq on an Ubuntu host.

```bash
make up       # create the VMs and write the Ansible inventory
make ping     # check Ansible can reach them
make harden   # base setup + hardening (safe to re-run)
make ssh HOST=sfs-app
```

Decisions and their reasons are in [docs/decisions](docs/decisions).

## Plan

| Step | What | Done when |
|---|---|---|
| 1 | Two local VMs (Multipass) and an Ansible inventory | `make ping` reaches both VMs |
| 2 | Hardening: SSH keys only, firewall, fail2ban, automatic security updates | Password login is refused; a second run changes nothing |
| 3 | Deploy: Docker, Compose, Caddy (HTTPS), secrets in Ansible Vault | The app answers over HTTPS; PostgreSQL is not reachable from outside |
| 4 | Backups: encrypted, off the server, with retention, and a timed restore drill | The server is destroyed, rebuilt and restored, with the time recorded |
| 5 | Monitoring and alerts: Prometheus, Grafana, alert rules | An alert fires when the app goes down |
| 6 | Runbooks and docs | Someone else can repeat everything from this README |

## Layout

```
vm/          VM definitions (cloud-init) and scripts to create and destroy them
ansible/     playbooks, roles, inventory (generated)
docs/        decisions, runbooks, restore drill logs
```
