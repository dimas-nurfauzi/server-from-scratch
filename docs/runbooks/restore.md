# Restore from a backup

When data was deleted or damaged (a bad migration, a mistake, a break-in) and
the server itself is fine. If the server is gone, use
[rebuild-server.md](rebuild-server.md).

A restore **replaces** both databases and n8n's data with the snapshot.
Everything written after that snapshot is lost, so pick the snapshot first.

## 1. Pick the snapshot

```bash
make ssh HOST=sfs-app
sudo restic-stack snapshots          # times are UTC
```

Before the damage, as late as possible. If unsure, look inside one without
touching the live data:

```bash
sudo restic-stack restore <id> --target /var/tmp/look --include /var/backups/stack/invoicing.dump
sudo pg_restore --list /var/tmp/look/var/backups/stack/invoicing.dump | less
sudo rm -r /var/tmp/look
```

## 2. Take a backup of the current state

Even broken data may be needed later (to copy back rows written after the
snapshot):

```bash
make backup
```

## 3. Restore

```bash
make restore SNAPSHOT=<id>           # asks first; stops app and n8n meanwhile
```

## 4. Check

```bash
curl -sk https://app.<ip>.sslip.io/readyz
```

Log in to the app and n8n, and look at the data you expected back.

## Only one tenant's data

There's no per-tenant restore: tenants share tables. Restore the snapshot
into a scratch database and copy the rows by hand:

```bash
cd /opt/stack
sudo restic-stack restore <id> --target /var/tmp/r --include /var/backups/stack/invoicing.dump
sudo docker compose exec -T postgres createdb -U postgres scratch
sudo docker compose exec -T postgres pg_restore -U postgres --no-owner -d scratch < /var/tmp/r/var/backups/stack/invoicing.dump
# ... SELECT from scratch, INSERT into invoicing, in one transaction ...
sudo docker compose exec -T postgres dropdb -U postgres scratch
sudo rm -r /var/tmp/r
```

## What a restore needs

The vault password (`.vault_pass`) and the restic password
(`vault_restic_password` in the vault). If the laptop is gone too, both
come from the password manager. Without them the backups can't be opened.
