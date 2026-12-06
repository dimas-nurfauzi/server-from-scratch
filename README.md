# server-from-scratch

Build a small production-style server from zero, run a real app on it, back it
up, prove the restore works, and monitor it. Everything is code, so the whole
server can be rebuilt with a handful of commands, and has been: the
[restore drill](docs/drills) destroys the app server and brings it back in
about 11 minutes.

The app is [invoicing-saas](https://github.com/dimas-nurfauzi/invoicing-saas),
a Spring Boot + PostgreSQL API with a React frontend
([invoicing-saas-web](https://github.com/dimas-nurfauzi/invoicing-saas-web)).
The server also runs [n8n](https://n8n.io) for workflow automation and a
local LLM ([Ollama](https://ollama.com), `qwen2.5:3b`), so business data
doesn't have to leave the server.

**Status:** all six steps are done (see [Plan](#plan)).

```
laptop ── make / Ansible over SSH ──►  sfs-app (4 vCPU, 5 GB)          sfs-backup (1 vCPU, 1 GB)
                                       ufw: 22, 80, 443                 ufw: 22
                                       Caddy (HTTPS) ─► app, n8n        SFTP target for restic (chroot)
                                       Postgres, Ollama (internal)      root-only copies, 14 days
                                       restic ── encrypted, SFTP ─────► Prometheus, Alertmanager,
                                       node_exporter ◄── scrape ──────  blackbox, Grafana (localhost)
                                       Caddy ◄────── probe /readyz ───
```

## Repeat it

### 1. What you need

An Ubuntu machine (22.04 or newer) with about 8 GB of free RAM and 40 GB of
disk for the two VMs.

```bash
sudo snap install multipass
sudo apt install ansible docker.io make jq openssl git
sudo usermod -aG docker "$USER"     # log out and in once
```

Ubuntu's `ansible` package includes the collections this repo uses
(`community.general`, `community.docker`, `community.crypto`,
`ansible.posix`).

Check out the app repos next to this one:

```
~/somewhere/
├── invoicing-saas/
├── invoicing-saas-web/
└── server-from-scratch/   ← run every command from here
```

### 2. Build the server

```bash
make up                # two VMs + the Ansible inventory (~2–5 min)
make harden            # base setup + hardening; creates the lab secrets on first run
make build             # backend image + frontend from the app repos' HEAD (~8 min the first time)
make deploy            # Docker, Postgres, app, n8n, Ollama, Caddy (~8 min the first time: downloads)
make backup-setup      # restic on the app server, SFTP target on the backup server
make monitoring-setup  # node_exporter everywhere; Prometheus, Alertmanager, Grafana on sfs-backup
```

Every command is safe to run again: a second run reports `changed=0`.

### 3. Check it works

```bash
make urls              # open the app and n8n (the lab's TLS comes from Caddy's own CA: accept the warning)
make backup            # a backup now; lists the snapshots
make alert-test        # stops the app, waits for the AppDown alert, starts it, waits for it to clear (~3 min)
make drill             # destroys sfs-app, rebuilds it, restores, verifies, logs the time (~11 min, asks first)
make monitoring        # tunnel; then Grafana at http://localhost:3000 (admin / `make grafana-password`)
```

`make` alone lists every command.

### 4. Keep the recovery kit

Two secrets must survive the laptop and both servers, or the backups can't be
opened: `.vault_pass` and the restic password inside the vault
(`make vault-edit`, `vault_restic_password`). Put both in a password manager.

## When something breaks

[docs/runbooks](docs/runbooks) has one page per problem: app down, server
down, disk full, backup failed, restore, rebuild the server, deploy and roll
back, rotate secrets. Every alert links to its page.

Quick ones:

```bash
make deploy APP_VERSION=<sha> WEB_VERSION=<sha>   # roll back (ls build/ for SHAs)
make restore SNAPSHOT=<id>                        # restore an older backup (asks first)
make alerts                                       # what's firing
make ssh HOST=sfs-app                             # get in
```

## How it works

| Part | What | Why (decision record) |
|---|---|---|
| VMs | Multipass, cloud-init creates only the `deploy` user; Ansible does the rest, so the same code runs on a VPS | [0001](docs/decisions/0001-hardening-baseline.md) |
| Hardening | SSH keys only, no root login, ufw default-deny, fail2ban, automatic security updates | [0001](docs/decisions/0001-hardening-baseline.md) |
| Deploy | Docker Compose; images built on the laptop from `git archive HEAD`, tagged by SHA; only Caddy publishes ports; secrets in Ansible Vault | [0002](docs/decisions/0002-deploy.md) |
| Backups | restic, encrypted on the app server, over SFTP to the backup VM, 7/4/6 retention; the backup VM can't read them and keeps root-only copies; scripted restore drill | [0003](docs/decisions/0003-backups.md) |
| Monitoring | Prometheus + blackbox probe from the backup VM, node_exporter, Alertmanager, Grafana; alerts link to runbooks | [0004](docs/decisions/0004-monitoring.md) |

[docs/belajar](docs/belajar) walks through each step file by file, in
Indonesian, with the errors met on the way.

## Lab vs production

The same roles run on a VPS; only inventory and group variables change.

| | Lab | Production |
|---|---|---|
| Servers | Multipass VMs on a laptop | a VPS for the app, a small box or storage box for backups |
| Domain and TLS | `<ip>.sslip.io`, Caddy's internal CA | real domain, Let's Encrypt (`tls_internal: false`) |
| Backup target | `sfs-backup` over SFTP | Hetzner Storage Box (`backup_sftp_*` vars) + a second provider |
| Alerts | Alertmanager UI only | Telegram or email (`alert_*` vars) |
| Secrets | generated per machine, git-ignored | encrypted vault committed, password in a password manager |
| Images | `docker save` from the laptop | CI → registry → `docker pull` |

## Plan

| Step | What | Done when | Proof |
|---|---|---|---|
| 1 | Two local VMs (Multipass) and an Ansible inventory | `make ping` reaches both VMs | `make ping` |
| 2 | Hardening: SSH keys only, firewall, fail2ban, automatic security updates | Password login is refused; a second run changes nothing | [belajar 02](docs/belajar/02-hardening.md) |
| 3 | Deploy: Docker, Compose, Caddy (HTTPS), secrets in Ansible Vault | The app answers over HTTPS; PostgreSQL is not reachable from outside | [0002](docs/decisions/0002-deploy.md#measured-in-the-lab) |
| 4 | Backups: encrypted, off the server, with retention, and a timed restore drill | The server is destroyed, rebuilt and restored, with the time recorded | [drill 2026-12-05](docs/drills/2026-12-05.md): PASS, 11m 16s |
| 5 | Monitoring and alerts: Prometheus, Grafana, alert rules | An alert fires when the app goes down | [0004](docs/decisions/0004-monitoring.md#measured-in-the-lab): AppDown in 155 s |
| 6 | Runbooks and docs | Someone else can repeat everything from this README | this README, [runbooks](docs/runbooks) |

## Layout

```
Makefile        every command (make = list them)
vm/             VM list (hosts.conf), cloud-init, create/destroy scripts
ansible/        playbooks (site, deploy, backup, monitoring), roles, group vars
scripts/        build, vault setup, restore drill, alert test
docs/
  decisions/    why things are the way they are
  runbooks/     what to do when something breaks
  drills/       restore drill logs
  belajar/      step-by-step notes (Indonesian)
build/          build output and drill scratch files (git-ignored)
```
