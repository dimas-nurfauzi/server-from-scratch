# server-from-scratch

Build a small production-style server from zero, run a real app on it, back it
up, prove the restore works, and monitor it. Everything is code, so the whole
server can be rebuilt with one command.

The app is [invoicing-saas](https://github.com/dimas-nurfauzi/invoicing-saas),
a Spring Boot + PostgreSQL API.

**Status:** work in progress. Steps 1–5 are done.

The server also runs [n8n](https://n8n.io) for workflow automation and a
local LLM ([Ollama](https://ollama.com), `qwen2.5:3b`), so business data
doesn't have to leave the server.

## Quick start

Needs Multipass, Ansible, Docker, make, jq and openssl on an Ubuntu host, and
the app repos checked out next to this one (`../invoicing-saas`,
`../invoicing-saas-web`).

```bash
make up       # create the VMs and write the Ansible inventory
make harden   # base setup + hardening (creates the lab secrets on first run)
make build    # backend image + frontend bundle from the app repos' HEAD
make deploy   # Docker, Postgres, app, n8n, Ollama, Caddy (HTTPS)
make backup-setup  # daily encrypted backups to the backup VM
make monitoring-setup  # Prometheus, Alertmanager, Grafana on the backup VM
make urls     # where to open it
make ssh HOST=sfs-app
```

Roll back with `make deploy APP_VERSION=<sha> WEB_VERSION=<sha>`.

## Backups and restore

The app server backs up both databases and n8n's data every night with
[restic](https://restic.net): encrypted on the server, sent over SFTP to the
backup VM, kept 7 daily / 4 weekly / 6 monthly. The backup VM can't read the
backups, and keeps 14 days of root-only copies that a hacked app server
can't delete.

```bash
make backup         # back up now
make backup-status  # snapshots, timers, copies
make restore        # restore the latest snapshot (asks first)
make drill          # destroy sfs-app, rebuild it, restore, verify, log the time
```

Drill logs are in [docs/drills](docs/drills). Keep `.vault_pass` and the
restic password (in the vault) in a password manager: without them the
backups can't be opened.

Decisions and their reasons are in [docs/decisions](docs/decisions).

## Monitoring

The backup VM also watches the app server from outside: Prometheus probes
the app through Caddy like a user would, scrapes node_exporter on both VMs,
and reads the backup jobs' results. Alerts (app down, server down, disk,
memory, failed or missing backups) link to a runbook in
[docs/runbooks](docs/runbooks). Nothing listens publicly.

```bash
make monitoring     # tunnel: Grafana :3000, Prometheus :9090, Alertmanager :9093
make alerts         # what's firing now
make alert-test     # stop the app, see AppDown fire, start it, see it clear
```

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
