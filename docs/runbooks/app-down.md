# App down

Alerts: `AppDown` (invoicing-saas through Caddy hasn't answered
`{"status":"UP"}` for 2 minutes), `N8nDown`.

If `HostDown` fires for the same server, go to [host-down.md](host-down.md)
instead: Alertmanager holds back the other alerts for a dead server.

## 1. See what the user sees

```bash
make urls
curl -sk https://app.<ip>.sslip.io/readyz    # {"status":"UP"} is healthy
```

| Answer | Likely cause | Go to |
|---|---|---|
| Timeout / connection refused | Caddy down, firewall, server down | 2 |
| 502 | Caddy is up, the app container isn't | 2 |
| 503, `{"status":"DOWN"}` | The app is up, its database isn't | 3 |
| 200 with HTML | Wrong Caddy route (serves index.html) | 4 |

## 2. Containers

```bash
make ssh HOST=sfs-app
cd /opt/stack
sudo docker compose ps                  # which one isn't "Up"/"healthy"?
sudo docker compose logs --tail 100 app # or caddy, postgres, n8n
```

- **Restarting in a loop with `OOMKilled`** (`docker inspect stack-app-1 |
  grep OOM`): the container hit its `mem_limit`. Short term
  `sudo docker compose up -d app`; then raise the limit in
  `compose.yml.j2` or find the leak.
- **Exited after a deploy**: roll back
  ([deploy-and-rollback.md](deploy-and-rollback.md)).
- **Only stopped** (someone ran `stop`, or a restore failed halfway):
  `sudo docker compose up -d`.

## 3. Database

```bash
sudo docker compose exec postgres pg_isready -U postgres
sudo docker compose logs --tail 100 postgres
df -h /                                  # a full disk stops Postgres
```

Full disk: [disk-full.md](disk-full.md). Corrupted or wrong data:
[restore.md](restore.md).

## 4. Caddy

```bash
sudo docker compose exec caddy caddy validate --config /etc/caddy/Caddyfile
sudo docker compose logs --tail 50 caddy
```

The Caddyfile comes from `ansible/roles/app/templates/Caddyfile.j2`; fix it
there and `make deploy`.

## Done when

The alert resolves (Alertmanager shows it resolved) and
`make deploy` reports `changed=0` (nothing left that only exists by hand).
