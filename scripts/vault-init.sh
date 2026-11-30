#!/usr/bin/env bash
# Create the lab's Ansible Vault once: a random vault password (.vault_pass)
# and an encrypted file of random secrets (ansible/group_vars/app/vault.yml).
# Both are git-ignored: lab secrets are disposable and generated per machine.
# Does nothing if they already exist.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS_FILE="$ROOT/.vault_pass"
VAULT="$ROOT/ansible/group_vars/app/vault.yml"

if [[ ! -f "$PASS_FILE" ]]; then
  umask 077
  openssl rand -base64 32 > "$PASS_FILE"
  echo "Created vault password: $PASS_FILE (keep it, never commit it)"
fi

if [[ -f "$VAULT" ]]; then
  exit 0
fi

rand() { openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c "$1"; }

plain="$(mktemp)"
trap 'rm -f -- "$plain"' EXIT
cat > "$plain" <<EOF
---
# Secrets for the app host. Edit with: make vault-edit
vault_postgres_password: "$(rand 32)"
vault_app_db_password: "$(rand 32)"
vault_n8n_db_password: "$(rand 32)"
vault_jwt_secret: "$(rand 48)"
vault_n8n_encryption_key: "$(rand 32)"
vault_platform_admin_email: "admin@example.com"
vault_platform_admin_password: "$(rand 24)"
# Optional. Empty = the Claude provider is off.
vault_anthropic_api_key: ""
EOF

mkdir -p "$(dirname "$VAULT")"
ansible-vault encrypt --vault-password-file "$PASS_FILE" --output "$VAULT" "$plain"
echo "Created encrypted secrets: $VAULT"
