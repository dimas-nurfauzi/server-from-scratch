# Rotate secrets

When a secret leaked, someone with access left, or a server was broken into.
All secrets are in the vault: `make vault-edit`.

| Secret | How to change it | Effect |
|---|---|---|
| `vault_jwt_secret` | new value, `make deploy` | everyone is logged out |
| `vault_platform_admin_password` | new value, `make deploy` | the platform admin's next login uses it |
| `vault_app_db_password`, `vault_n8n_db_password` | see below | brief app / n8n restart |
| `vault_postgres_password` | see below | none for users |
| `vault_n8n_encryption_key` | **don't**, unless n8n's credentials are re-entered: it decrypts them | |
| `vault_restic_password` | see below | none |
| `vault_grafana_admin_password` | new value, `make monitoring-setup` | |
| `vault_anthropic_api_key` | revoke at the provider, new value, `make deploy` | |
| `.vault_pass` | `ansible-vault rekey ansible/group_vars/*/vault.yml`, then update the password manager | |
| lab SSH key (`.ssh/lab_ed25519`) | lab only: rebuild the VMs; VPS: add the new key, deploy, remove the old | |

## Database passwords

The init script sets them only when the database is first created, so
changing the vault isn't enough: change the role too, then deploy.

```bash
make vault-edit                       # new vault_app_db_password
make ssh HOST=sfs-app
cd /opt/stack
sudo docker compose exec postgres psql -U postgres -c "ALTER ROLE invoicing PASSWORD '<new>'"
exit
make deploy                           # writes the new .env, recreates app
```

Same for `n8n`, and for `postgres` (`ALTER ROLE postgres ...`).

## Restic password

restic supports several keys, so add the new one before removing the old:

```bash
make ssh HOST=sfs-app
sudo restic-stack key add              # type the new password
sudo restic-stack key list             # note the old key's ID
exit
make vault-edit                        # vault_restic_password = new
make backup-setup                      # writes /etc/restic/password
make backup                            # proves the new one works
make ssh HOST=sfs-app
sudo restic-stack key remove <old id>
```

Update the password manager. Old snapshots stay readable with the new key.
