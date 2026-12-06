# Disk almost full

Alerts: `DiskAlmostFull` (less than 15% free for 10 minutes),
`DiskFullIn24h` (the trend fills it within a day).

A full disk stops Postgres from writing: the app goes down with it.

## Find what's big

```bash
make ssh HOST=sfs-app        # or sfs-backup
df -h
sudo du -xh --max-depth=2 / 2>/dev/null | sort -h | tail -20
sudo docker system df
```

## Usual suspects

| Where | Why | Fix |
|---|---|---|
| `/var/lib/docker/overlay2`, images | old app images from earlier deploys | `sudo docker image prune -a` (keeps images in use; keep the last one for rollback: `docker image ls invoicing-saas`) |
| `/var/lib/docker/volumes/stack_ollama` | extra models pulled by hand | `sudo docker compose exec ollama ollama rm <model>` |
| `/var/lib/docker/volumes/stack_pgdata` | the data grew | that's real data: bigger disk |
| `/var/log/journal` | logs | `sudo journalctl --vacuum-size=200M` |
| `/var/tmp/restore.*` | a restore that was killed | delete the folder |
| sfs-backup `/var/lib/backup-snapshots` | backups grew | fewer copies (`backup_snapshot_keep_days`) or a bigger disk; never delete the newest |

Container logs can't fill the disk: Docker caps them at 3 × 10 MB.

## Bigger disk

- Lab: change the size in `vm/hosts.conf` (used by new VMs), then grow the
  existing one without losing data:
  `multipass stop sfs-app && multipass set local.sfs-app.disk=30G && multipass start sfs-app`.
  cloud-init grows the root partition at boot.
- VPS: resize the plan or attach a volume in the provider's console.

This happened in the lab right after monitoring went live: `DiskAlmostFull`
fired on the rebuilt `sfs-app` at 10% free. The Ollama image is 8.5 GB (it
ships GPU libraries), and containerd keeps each image twice (compressed
download + unpacked). The disk went from 20 to 30 GB.

## Done when

More than 15% free and the cause is fixed in code (a smaller retention, a
cleanup task, a bigger disk in `vm/hosts.conf` / the VPS plan).
