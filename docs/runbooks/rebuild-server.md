# Rebuild the app server

When the app server is gone (dead disk, deleted, or broken into and not to
be trusted). This is what `make drill` rehearses; its logs in
[docs/drills](../drills) show how long it takes.

Needs: this repo, `.vault_pass` (from the password manager if the laptop is
new), the build artifacts or the app repos (`make build`), and a running
backup server.

```bash
make destroy HOST=sfs-app   # lab: only if the old VM still exists (asks first)
make up                 # new VM (VPS: create it, put its IP in the inventory)
make harden
make deploy             # needs build/ (else: make build first)
make backup-setup       # trusts the new server's backup key
make restore            # latest snapshot (asks first)
make monitoring-setup   # lets the monitoring server scrape the new IP
```

Check: `make urls`, log in, Grafana shows the app UP.

## After a break-in

Rebuild, don't clean: anything on the old server may be changed. After the
rebuild:

1. Restore from a snapshot taken **before** the break-in (check
   `restic-stack snapshots` against the time you think it started).
2. Rotate every secret ([rotate-secrets.md](rotate-secrets.md)): the old
   server had all of them.
3. If the repository on the backup server was deleted, restore it from a
   root-only copy first ([backup-failed.md](backup-failed.md)).

## Measured

See the latest log in [docs/drills](../drills). Most of the time goes into
downloading images and the Ollama model; the restore itself takes seconds.
