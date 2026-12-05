#!/usr/bin/env bash
# Restore drill: prove the backups can rebuild the app server from nothing.
#
#  1. Seed known data (a tenant with an invoice, an n8n workflow).
#  2. Stop app and n8n, fingerprint every table, back up, start them again.
#  3. Destroy sfs-app (asks first), then rebuild it from code: VM, hardening,
#     deploy, backup setup.
#  4. Restore the backup, fingerprint again, compare, start, and check the
#     seeded invoice through the API like a user would.
#  5. Write the timings to docs/drills/<date>.md.
#
# The clock (RTO) starts when the server is destroyed and stops when the
# restored app answers. Run with: make drill   (DRILL_YES=1 skips the prompt)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
APP=sfs-app
WORK="$ROOT/build/drill"
mkdir -p "$WORK"
DATE="$(date -u +%F)"
LOG="$ROOT/docs/drills/$DATE.md"

say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
app_ssh() { vm/ssh.sh "$APP" "$@"; }
playbook() { (cd ansible && ansible-playbook "$@"); }
app_url() {
  local ip
  ip="$(awk -v h="$APP" '$1 == h { for (i = 2; i <= NF; i++) if ($i ~ /^ansible_host=/) { sub(/^ansible_host=/, "", $i); print $i } }' ansible/inventory.ini)"
  echo "https://app.${ip//./-}.sslip.io"
}
# Lab TLS comes from Caddy's internal CA, hence -k.
api() { curl -sSfk --max-time 30 -H 'Content-Type: application/json' "$@"; }

phases=()
phase_start() { PHASE="$1"; PHASE_T0="$(date +%s)"; say "$1"; }
phase_end() { phases+=("$PHASE|$(( $(date +%s) - PHASE_T0 ))"); }

# --- Preflight ----------------------------------------------------------------
[[ -f build/latest.env ]] || { echo "No build yet: run make build first" >&2; exit 1; }
# shellcheck disable=SC1091
source build/latest.env
[[ -f "build/invoicing-saas-$APP_VERSION.tar.gz" && -d "build/web-$WEB_VERSION" ]] \
  || { echo "Build artifacts for $APP_VERSION/$WEB_VERSION missing: run make build" >&2; exit 1; }
DEPLOY_VARS=(-e "app_version=$APP_VERSION" -e "web_version=$WEB_VERSION")

# --- 1. Seed known data ---------------------------------------------------------
say "Seeding data"
URL="$(app_url)"
slug="drill-$(date +%s)"
email="owner@$slug.example.com"
password="$(openssl rand -hex 16)"
api -X POST "$URL/api/tenants" -d "$(jq -n --arg s "$slug" --arg e "$email" --arg p "$password" \
  '{tenantName: "Restore drill", tenantSlug: $s, adminEmail: $e, adminPassword: $p}')" > /dev/null
token="$(api -X POST "$URL/api/auth/login" -d "$(jq -n --arg s "$slug" --arg e "$email" --arg p "$password" \
  '{tenantSlug: $s, email: $e, password: $p}')" | jq -r .accessToken)"
customer="$(api -X POST "$URL/api/customers" -H "Authorization: Bearer $token" \
  -d '{"name": "PT Drill Restore", "email": "billing@drill.example.com"}' | jq -r .id)"
invoice_json="$(api -X POST "$URL/api/invoices" -H "Authorization: Bearer $token" -d "$(jq -n --arg c "$customer" --arg d "$DATE" \
  '{customerId: $c, currency: "IDR", issueDate: $d, dueDate: $d, lines: [
     {description: "Restore drill", quantity: "3", unitPrice: "1250000.00", taxRatePercent: "11"}]}')")"
invoice="$(jq -r .id <<< "$invoice_json")"
total="$(jq -r .total <<< "$invoice_json")"
echo "tenant $slug, invoice $invoice, total $total"
# Kept outside git (build/ is ignored) so a failed drill can still be checked.
printf 'slug=%s\nemail=%s\npassword=%s\ninvoice=%s\ntotal=%s\n' "$slug" "$email" "$password" "$invoice" "$total" > "$WORK/seed.env"
chmod 600 "$WORK/seed.env"

app_ssh 'cat > /tmp/drill-workflow.json && cd /opt/stack &&
  sudo docker compose cp /tmp/drill-workflow.json n8n:/tmp/drill-workflow.json &&
  sudo docker compose exec -T n8n n8n import:workflow --input=/tmp/drill-workflow.json' <<'JSON'
{"id": "restoreDrill0001", "name": "Restore drill marker", "active": false,
 "nodes": [{"id": "6f1f1c0e-0000-4000-8000-000000000001", "name": "Start", "type": "n8n-nodes-base.manualTrigger",
            "typeVersion": 1, "position": [0, 0], "parameters": {}}],
 "connections": {}, "settings": {}}
JSON

# --- 2. Fingerprint and back up -------------------------------------------------
say "Backing up"
app_ssh 'cd /opt/stack && sudo docker compose stop app n8n >/dev/null && sudo stack-fingerprint' > "$WORK/before.txt"
backup_t0="$(date +%s)"
app_ssh 'sudo systemctl start backup.service'
backup_secs=$(( $(date +%s) - backup_t0 ))
snapshot="$(app_ssh 'sudo restic-stack snapshots --host stack --latest 1 --json' | jq -r '.[0].short_id')"
backup_at="$(date +%s)"
app_ssh 'cd /opt/stack && sudo docker compose start app n8n >/dev/null'
echo "snapshot $snapshot in ${backup_secs}s, $(wc -l < "$WORK/before.txt") fingerprint lines"

# --- 3. Destroy and rebuild -----------------------------------------------------
if [[ "${DRILL_YES:-}" != 1 ]]; then
  read -r -p "Destroy $APP and rebuild it from the backup? [y/N] " a
  [[ "$a" == y ]] || { echo "Stopped before destroying anything."; exit 1; }
fi

T0="$(date +%s)"
phase_start "Destroy $APP";      vm/destroy.sh "$APP";                 phase_end
phase_start "Create VM";         vm/up.sh;                             phase_end
phase_start "Harden";            playbook site.yml --limit "$APP";     phase_end
phase_start "Deploy";            playbook deploy.yml "${DEPLOY_VARS[@]}"; phase_end
phase_start "Backup setup";      playbook backup.yml;                  phase_end
phase_start "Restore"
app_ssh "sudo backup-restore $snapshot --no-start"
app_ssh 'sudo stack-fingerprint' > "$WORK/after.txt"
app_ssh 'cd /opt/stack && sudo docker compose start app n8n >/dev/null'
phase_end

phase_start "Verify"
URL="$(app_url)"
fingerprint=match
diff -u "$WORK/before.txt" "$WORK/after.txt" > "$WORK/fingerprint.diff" || fingerprint=DIFFERENT
for _ in $(seq 60); do
  [[ "$(api "$URL/readyz" 2>/dev/null | jq -r .status 2>/dev/null)" == UP ]] && break
  sleep 5
done
token="$(api -X POST "$URL/api/auth/login" -d "$(jq -n --arg s "$slug" --arg e "$email" --arg p "$password" \
  '{tenantSlug: $s, email: $e, password: $p}')" | jq -r .accessToken)"
restored_total="$(api "$URL/api/invoices/$invoice" -H "Authorization: Bearer $token" | jq -r .total)"
workflow="$(app_ssh 'cd /opt/stack && sudo docker compose exec -T n8n n8n list:workflow' | grep -c restoreDrill0001 || true)"
phase_end
T1="$(date +%s)"

rto=$(( T1 - T0 ))
lost=$(( T0 - backup_at ))
result=PASS
[[ "$fingerprint" == match && "$restored_total" == "$total" && "$workflow" == 1 ]] || result=FAIL

# --- 4. Log -------------------------------------------------------------------------
mkdir -p "$(dirname "$LOG")"
{
  echo "# Restore drill $DATE"
  echo
  echo "Result: **$result**. Run by \`make drill\` (scripts/drill.sh)."
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| Snapshot | \`$snapshot\` (backup took ${backup_secs}s) |"
  echo "| App / web version | \`$APP_VERSION\` / \`$WEB_VERSION\` |"
  echo "| Data written after the backup, lost | ${lost}s (drill backs up right before destroying; with the daily timer the worst case is 24h) |"
  echo "| **Time to recover (RTO)** | **$((rto / 60))m $((rto % 60))s**, from destroy to the restored app answering |"
  echo
  echo "## Time per phase"
  echo
  echo "| Phase | Seconds |"
  echo "|---|---|"
  for p in "${phases[@]}"; do echo "| ${p%%|*} | ${p##*|} |"; done
  echo
  echo "## Checks"
  echo
  echo "| Check | Result |"
  echo "|---|---|"
  echo "| Every table (row count + content hash) and every n8n data file, before vs after | $fingerprint ($(wc -l < "$WORK/before.txt") lines) |"
  echo "| Seeded tenant logs in and reads its invoice through the API | total $restored_total, expected $total |"
  echo "| Seeded n8n workflow is back | $([[ $workflow == 1 ]] && echo yes || echo no) |"
} > "$LOG"

say "Drill $result: RTO $((rto / 60))m $((rto % 60))s, log in ${LOG#"$ROOT"/}"
[[ $result == PASS ]]
