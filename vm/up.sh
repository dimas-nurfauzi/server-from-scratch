#!/usr/bin/env bash
# Create the lab VMs listed in vm/hosts.conf (skips ones that already exist),
# then write the Ansible inventory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEY="$ROOT/.ssh/lab_ed25519"
RENDERED="$ROOT/vm/.rendered"
IMAGE="${IMAGE:-24.04}"

command -v multipass >/dev/null || { echo "multipass is not installed (sudo snap install multipass)" >&2; exit 1; }

# A lab-only SSH key, kept inside the repo folder and ignored by git.
if [[ ! -f "$KEY" ]]; then
  mkdir -p "$ROOT/.ssh" && chmod 700 "$ROOT/.ssh"
  ssh-keygen -q -t ed25519 -N "" -C "server-from-scratch lab" -f "$KEY"
  echo "Created lab SSH key: $KEY"
fi

mkdir -p "$RENDERED"
SSH_PUBKEY="$(cat "$KEY.pub")" envsubst '${SSH_PUBKEY}' \
  < "$ROOT/vm/cloud-init.yaml.tpl" > "$RENDERED/cloud-init.yaml"

while read -r name cpus memory disk _group; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  if multipass info "$name" >/dev/null 2>&1; then
    echo "$name already exists, skipping"
    multipass start "$name" >/dev/null 2>&1 || true
    continue
  fi
  echo "Launching $name ($cpus vCPU, $memory RAM, $disk disk, Ubuntu $IMAGE)..."
  multipass launch "$IMAGE" --name "$name" --cpus "$cpus" --memory "$memory" \
    --disk "$disk" --cloud-init "$RENDERED/cloud-init.yaml" --timeout 900
done < "$ROOT/vm/hosts.conf"

"$ROOT/vm/inventory.sh"
