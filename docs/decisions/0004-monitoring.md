# 0004: How the server is monitored

Status: accepted (PR 5)

## Context

Nobody watches the server all day. It has to say when something is wrong
(the app is down, a disk is filling, a backup failed) and point at what to
do. Backups in particular fail silently: a backup that stopped running three
months ago is found out on the day it's needed.

## Decisions

1. **Monitoring runs on the backup server, not on the app server.** If the
   app server dies, the box that notices is still up. One more VM just for
   monitoring would be cleaner, but two small boxes are what a small company
   runs; it fits in the backup VM's 1 GB (about 300 MB for everything).
2. **Prometheus, Alertmanager, the blackbox exporter and node_exporter from
   Ubuntu's archive**, run by systemd. Security fixes arrive with
   `unattended-upgrades` like everything else.
3. **Grafana from Grafana's own apt repository** (it isn't in Ubuntu's). Its
   key is pinned with `signed-by`, so that repo can only sign Grafana's
   packages. It isn't covered by `unattended-upgrades` (security origins
   only): update it with the server's routine updates.
4. **The app is probed from outside, like a user:** the blackbox exporter
   calls `https://app.<domain>/readyz` through Caddy and requires
   `{"status":"UP"}` in the body. One probe covers DNS, TLS, Caddy, the app
   and its database (readyz checks Postgres). n8n is probed the same way.
5. **node_exporter on every server**, port 9100 open in ufw only to the
   monitoring server. Its textfile collector reads the backup scripts'
   results (`backup.prom`, `backup_snapshot.prom`) and systemd's state of
   the backup units.
6. **Nothing listens on a public port.** Prometheus, Alertmanager, Grafana
   and the blackbox exporter listen on 127.0.0.1; `make monitoring` opens an
   SSH tunnel. No login page on the internet, no TLS to manage for them.
7. **Alerts, each with a runbook link** (`docs/runbooks/`):

   | Alert | Fires when |
   |---|---|
   | `AppDown` | readyz through Caddy fails for 2 min |
   | `N8nDown` | n8n's health check fails for 5 min |
   | `HostDown` | a server's node_exporter is unreachable for 2 min |
   | `DiskAlmostFull` / `DiskFullIn24h` | < 15% free / the 6 h trend fills it within a day |
   | `MemoryLow` | < 10% available for 10 min |
   | `BackupFailed` | the last backup run failed |
   | `BackupTooOld` | no successful backup for 26 h |
   | `BackupMetricsMissing` | the app server never reported a backup |
   | `BackupCopyTooOld` | the backup server's root-only copy is older than 26 h |
   | `CertificateExpiresSoon` | production only (lab certificates live 12 h) |

   `HostDown` holds back the other alerts for the same server: one message
   for a dead server, not ten.
8. **Where alerts go is a variable.** Telegram or email (secrets in the
   vault); in the lab none is set, so alerts show in Alertmanager and
   Grafana only. Alertmanager supports both natively; no extra service.
9. **Proved, not assumed:** `make alert-test` stops the app container,
   waits for `AppDown` to fire, starts the app and waits for it to clear.

## Alternatives we rejected

- **Prometheus + Grafana in Docker on the app server.** Simplest to add to
  the Compose file, but it dies with the thing it watches.
- **A hosted service (Grafana Cloud, UptimeRobot, Better Stack).** Less to
  run and a good production addition for an outside-in check of the whole
  network. Kept out of the lab: accounts and a public endpoint, and the
  point here is to show the moving parts.
- **cAdvisor for per-container metrics.** Memory per container is visible
  with `docker stats` and capped by `mem_limit`; the probe already says
  whether the app works. Worth adding when there's a container to tune.
- **Scraping the app's actuator metrics (JVM, HTTP).** The management port
  (8081) is deliberately not published; reaching it from another server
  means publishing it or running an agent next to the app. Next step if
  request-level metrics are needed.
- **Loki for logs.** `journalctl` and `docker compose logs` are enough for
  one server.

## Lab vs production

| | Lab | Production |
|---|---|---|
| Monitoring host | the backup VM | the backup/ops box, plus a hosted uptime check from outside the provider |
| Alert channel | none (Alertmanager UI) | Telegram or email (`alert_*` vars, secrets in the vault) |
| TLS alert | off (internal CA, 12 h certificates) | `CertificateExpiresSoon` on |
| Probe TLS check | skipped (internal CA) | verified |

## Measured in the lab

- `make alert-test`: app container stopped → `AppDown` firing in Alertmanager
  after **155 s** (2 min `for:` + scrape and evaluation intervals); app
  started → resolved after **21 s**.
- Memory on the 1 GB backup VM with everything running: about 560 MB used,
  390 MB available.
- First install of Grafana took about 40 minutes: `apt.grafana.com` served
  the 400 MB package at 100–300 KB/s, while Docker Hub gave ~15 MB/s on the
  same network. A one-off per VM, but it counts if the backup VM is rebuilt.
