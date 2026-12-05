#!/usr/bin/env bash
# Create the lab's Ansible Vault: a random vault password (.vault_pass) and
# encrypted files of random secrets (ansible/group_vars/<group>/vault.yml).
# All git-ignored: lab secrets are disposable and generated per machine.
# Safe to re-run: existing secrets are kept, and secrets added by a newer
# version of this repo are generated and added to the existing file.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS_FILE="$ROOT/.vault_pass"

if [[ ! -f "$PASS_FILE" ]]; then
  umask 077
  openssl rand -base64 32 > "$PASS_FILE"
  echo "Created vault password: $PASS_FILE (keep it, never commit it)"
fi

rand() {
  local s
  s="$(openssl rand -base64 96 | tr -dc 'A-Za-z0-9')"
  printf '%s' "${s:0:$1}"
}

plain="$(mktemp)"
trap 'rm -f -- "$plain"' EXIT

# ensure_secrets <vault file> <name>=<value | RANDOM:<length>> ...
# Adds every name that isn't in the file yet; never changes existing values.
ensure_secrets() {
  local vault="$1" spec name value added=0
  shift
  if [[ -f "$vault" ]]; then
    ansible-vault view --vault-password-file "$PASS_FILE" "$vault" > "$plain"
  else
    printf -- '---\n# Lab secrets. Edit with: make vault-edit\n' > "$plain"
  fi
  for spec in "$@"; do
    name="${spec%%=*}"
    value="${spec#*=}"
    grep -q "^$name:" "$plain" && continue
    [[ "$value" == RANDOM:* ]] && value="$(rand "${value#RANDOM:}")"
    printf '%s: "%s"\n' "$name" "$value" >> "$plain"
    echo "Added $name to ${vault#"$ROOT"/}"
    added=1
  done
  [[ $added == 1 ]] || return 0
  mkdir -p "$(dirname "$vault")"
  ansible-vault encrypt --vault-password-file "$PASS_FILE" --output "$vault" "$plain"
}

ensure_secrets "$ROOT/ansible/group_vars/app/vault.yml" \
  vault_postgres_password=RANDOM:32 \
  vault_app_db_password=RANDOM:32 \
  vault_n8n_db_password=RANDOM:32 \
  vault_jwt_secret=RANDOM:48 \
  vault_n8n_encryption_key=RANDOM:32 \
  vault_platform_admin_email=admin@example.com \
  vault_platform_admin_password=RANDOM:24 \
  vault_anthropic_api_key= \
  vault_restic_password=RANDOM:48

ensure_secrets "$ROOT/ansible/group_vars/backup/vault.yml" \
  vault_grafana_admin_password=RANDOM:24
