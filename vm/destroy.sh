#!/usr/bin/env bash
# Delete the lab VMs (all of them, or the names given) and forget their SSH host
# keys, so a rebuilt VM with the same IP doesn't trip host key checking.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KNOWN_HOSTS="$ROOT/.ssh/known_hosts"

if [[ $# -gt 0 ]]; then
  names=("$@")
else
  mapfile -t names < <(awk '!/^#/ && NF {print $1}' "$ROOT/vm/hosts.conf")
fi

for name in "${names[@]}"; do
  if ! multipass info "$name" >/dev/null 2>&1; then
    echo "$name does not exist, skipping"
    continue
  fi
  ip="$(multipass info "$name" --format json | jq -r --arg n "$name" '.info[$n].ipv4[0] // empty')"
  echo "Deleting $name..."
  multipass delete --purge "$name"
  if [[ -n "$ip" && -f "$KNOWN_HOSTS" ]]; then
    ssh-keygen -q -R "$ip" -f "$KNOWN_HOSTS" >/dev/null 2>&1 || true
  fi
done
