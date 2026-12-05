# Runbooks

What to do when something breaks. Each alert links to one of these.

| Runbook | When |
|---|---|
| [app-down.md](app-down.md) | `AppDown`, `N8nDown`: the app or n8n doesn't answer |
| [host-down.md](host-down.md) | `HostDown`, `MemoryLow`: a server is unreachable or out of memory |
| [disk-full.md](disk-full.md) | `DiskAlmostFull`, `DiskFullIn24h` |
| [backup-failed.md](backup-failed.md) | `BackupFailed`, `BackupTooOld`, `BackupMetricsMissing`, `BackupCopyTooOld` |
| [restore.md](restore.md) | Data is lost or wrong: restore from a backup |
| [rebuild-server.md](rebuild-server.md) | The app server is gone: build a new one and restore |
| [deploy-and-rollback.md](deploy-and-rollback.md) | Ship a new version, or go back to the last one |
| [rotate-secrets.md](rotate-secrets.md) | A password or key leaked, or it's time to change them |

Rules for every incident:

1. **Look before you change.** Read the alert, the logs and the dashboard
   first (`make monitoring`, then http://localhost:3000).
2. **Write down what you do**, with times. It becomes the incident note and
   the next runbook fix.
3. **Fix in code.** A manual change on a server is allowed to stop the
   bleeding; then put it into Ansible, or the next deploy undoes it.
