# Backup failed or missing

Alerts: `BackupFailed` (the last run failed), `BackupTooOld` (no success
for 26 hours), `BackupMetricsMissing` (the app server never reported one),
`BackupCopyTooOld` (the backup server's root-only copy didn't run).

Until this is fixed, the data written since the last good backup exists
only on the app server. Fix it the same day.

## 1. Read the log

```bash
make ssh HOST=sfs-app
sudo journalctl -u backup.service -n 50 --no-pager
systemctl list-timers backup.timer
cat /var/lib/prometheus/node-exporter/backup.prom
```

## 2. Common causes

| Log says | Cause | Fix |
|---|---|---|
| `Permission denied (publickey)` | the app server's key isn't on the backup server (rebuilt app server, or backup server rebuilt) | `make backup-setup` |
| `Host key verification failed` | the backup server was rebuilt (new host key) | `make backup-setup` (pins the new key) |
| `unable to open config file` / `Is there a repository at...` | the repository is gone from the backup server | restore it from a root-only copy (below), then `make backup` |
| `repository is already locked` | a run was killed halfway | `sudo restic-stack unlock`, then `make backup` |
| `wrong password or no key found` | the vault's `vault_restic_password` changed | put the old password back; see [rotate-secrets.md](rotate-secrets.md) for how to change it properly |
| `pg_dump: error` | Postgres down | [app-down.md](app-down.md) |
| `No space left on device` | a disk is full | [disk-full.md](disk-full.md) |

Then run one by hand and check it: `make backup`.

## 3. The repository is gone or damaged

On the backup server, the root-only copies are out of the app server's reach:

```bash
make ssh HOST=sfs-backup
sudo ls /var/lib/backup-snapshots            # newest last
sudo rsync -a --delete /var/lib/backup-snapshots/<newest>/ /srv/backup/restic/
```

Then from the app server: `sudo restic-stack check`, `make backup`.

If the repository was deleted on purpose (a break-in), treat the app server
as compromised: [rebuild-server.md](rebuild-server.md), then
[rotate-secrets.md](rotate-secrets.md).

## BackupCopyTooOld

```bash
make ssh HOST=sfs-backup
sudo journalctl -u backup-snapshot.service -n 30 --no-pager
df -h /
```

Usually a full disk ([disk-full.md](disk-full.md)).

## Done when

`make backup-status` shows a snapshot from today, the alert resolved, and
(if the repository was restored) `restic-stack check` reports no errors.
