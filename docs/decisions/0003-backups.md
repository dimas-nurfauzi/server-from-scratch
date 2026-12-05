# 0003: How the server is backed up and restored

Status: accepted (PR 4)

## Context

Everything on the app server can be rebuilt from this repo except the data:
the two Postgres databases (`invoicing`, `n8n`) and n8n's data folder, whose
`config` file holds the key that decrypts the credentials stored in n8n. A
backup is only worth something if a restore has been done with it, so the
step is done when the server has been destroyed, rebuilt and restored, with
the time written down.

Threats, in order of likelihood: a mistake (deleted rows, a bad migration),
the server or its disk dying, and someone getting root on the app server and
deleting the data and the backups with it (ransomware).

## Decisions

1. **What is backed up:** a `pg_dump` per database (custom format) plus
   `pg_dumpall --globals-only`, and the n8n data folder. Not backed up:
   Ollama models, Caddy certificates, images and config, because a deploy
   re-creates them. Dumps, not the raw `pgdata` volume: a copy of a running
   database's files isn't consistent, and a dump restores into any Postgres
   of the same or a newer major version.
2. **restic** (Ubuntu package) on the app server. Encrypted on the server
   before anything leaves it, deduplicated (a daily backup of unchanged data
   costs almost nothing), with retention (`forget --prune`) and integrity
   checks (`check`) built in.
3. **Off the server, over SFTP** to a second machine: in the lab the
   `sfs-backup` VM. The backup user is locked into SFTP inside a chroot (no
   shell, no forwarding) and its key is marked `restrict`. The app server
   pins the backup server's host key from Ansible, not on first use.
4. **The backup server never has the restic password.** It stores encrypted
   files it can't read; the password lives in the app server's vault. Losing
   the backup server leaks nothing.
5. **Root-only copies on the backup server against a hacked app server.**
   SFTP lets the app server delete its backups (it has to, for retention),
   so a root on the app server could wipe them. Every day at 04:00 the backup
   server copies the repository with `rsync --link-dest` into a root-only
   folder the SFTP user can't see, and keeps 14 days of copies. Unchanged
   files are hardlinked to the previous copy, never to the live repository,
   so overwriting a live file can't change a copy. restic never edits files
   in place, so each copy costs only the new data.
6. **Retention:** 7 daily, 4 weekly, 6 monthly snapshots. Daily backup at
   02:00 UTC (+ up to 30 min), from a systemd timer with `Persistent=true`
   (a run missed while the server was off happens at the next boot).
7. **The restore is code too:** `backup-restore` fetches a snapshot, stops
   the app and n8n, re-creates both databases, `pg_restore`s them, puts the
   n8n folder back and starts them again. Roles and passwords come from the
   init script and the vault, so a restore is the same on the old server, a
   rebuilt one or a new VPS.
8. **Backups report their own health.** Each run writes its result and time
   to node_exporter's textfile folder, so step 5 can alert on a failed or
   missing backup instead of someone noticing months later.
9. **The drill is a script** (`make drill`): seed known data, fingerprint
   every table (row count and content hash) and every n8n file, back up,
   destroy the app VM, rebuild it with the normal commands, restore, compare
   the fingerprints and log in as the seeded user. The timings go into
   `docs/drills/`.

## Recovery kit

Two secrets must survive the server and the laptop, or the backups are
useless: `.vault_pass` (decrypts the vault, which holds the restic password)
and the restic password itself. Both go into a password manager. With them
and this repo, anyone can rebuild and restore.

## Alternatives we rejected

- **restic rest-server in append-only mode.** The app server could only add
  backups, never delete them: strong against ransomware. But it isn't in
  Ubuntu's archive (manual updates), it's one more service, pruning then has
  to run on the backup server with the repository password there, and
  storage boxes don't run it. The root-only copies give the same protection
  for 14 days with packages we already have.
- **BorgBackup.** Similar to restic, but needs Borg installed on the backup
  side too; restic only needs SFTP, which every storage box offers.
- **Copying the `pgdata` volume or a VM snapshot.** Not consistent while
  Postgres runs, and tied to one machine and Postgres version.
- **Hardlink copies with `cp -al`.** Cheaper, but the copies would share
  inodes with the live repository: an attacker overwriting a live file in
  place would change the copies too.
- **Postgres WAL archiving (point-in-time recovery).** Loses minutes instead
  of up to a day, but much more to run and test. That's what a managed
  database gives you in production (see below).

## Lab vs production

| | Lab | Production |
|---|---|---|
| Target | `sfs-backup` VM, same laptop | Hetzner Storage Box (SFTP on port 23, its own snapshots), plus a copy at a second provider (3-2-1) |
| Host key | read from the VM by Ansible | `backup_sftp_host_key` set in group vars |
| Ransomware protection | root-only copies on the backup VM | the storage box's snapshots, which the server can't delete |
| Secrets | vault and restic password generated per machine | in a password manager (recovery kit) |
| RPO | 24 h | 24 h for files; minutes for Postgres with a managed database's point-in-time recovery |
| Drill | `make drill` on demand | every quarter, logged in `docs/drills/` |

## Measured in the lab

First drill ([2026-12-05](../drills/2026-12-05.md)): **PASS, RTO 11 min 16 s**
from destroying `sfs-app` to the restored app answering. Every table and
n8n file matched its fingerprint; the seeded tenant logged in and read its
invoice.

- Deploy took 8 of the 11 minutes, almost all of it downloading images
  (n8n 2.2 GB, Ollama) and the Ollama model at ~15 MB/s. The restore itself
  took 8 s. A local registry mirror or a VPS in the provider's network would
  cut most of it.
- Backup of the lab data: about 4 s (the data is small; restic only sends
  what changed).
