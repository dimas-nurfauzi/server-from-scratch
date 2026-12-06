#!/usr/bin/env bash
# SSH into a lab VM as deploy, using the IP from the generated inventory.
# Usage: vm/ssh.sh sfs-app [command...]
# Extra ssh options (e.g. port forwards) go in SSH_OPTS.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INVENTORY="$ROOT/ansible/inventory.ini"

host="${1:-}"
[[ -n "$host" ]] || { echo "usage: make ssh HOST=sfs-app" >&2; exit 1; }
shift

ip="$(awk -v h="$host" '$1 == h { for (i = 2; i <= NF; i++) if ($i ~ /^ansible_host=/) { sub(/^ansible_host=/, "", $i); print $i } }' "$INVENTORY" 2>/dev/null || true)"
[[ -n "$ip" ]] || { echo "$host is not in $INVENTORY (run: make inventory)" >&2; exit 1; }

# shellcheck disable=SC2086  # SSH_OPTS is a list of options
exec ssh ${SSH_OPTS:-} -i "$ROOT/.ssh/lab_ed25519" \
  -o UserKnownHostsFile="$ROOT/.ssh/known_hosts" \
  -o StrictHostKeyChecking=accept-new \
  "deploy@$ip" "$@"
