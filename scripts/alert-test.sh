#!/usr/bin/env bash
# Prove the main alert works end to end: stop the app container, wait until
# Alertmanager has AppDown firing, start the app again, wait until it clears.
# Prints how long each took. Run with: make alert-test
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

firing() {
  vm/ssh.sh sfs-backup 'amtool --alertmanager.url=http://127.0.0.1:9093 alert query alertname=AppDown -o simple' \
    | grep -c AppDown || true
}
wait_for() { # wait_for <want 0|1> <max seconds>
  local t0 i; t0="$(date +%s)"
  for ((i = 0; i < $2; i += 10)); do
    [[ "$(firing)" == "$1" ]] && { echo $(( $(date +%s) - t0 )); return 0; }
    sleep 10
  done
  return 1
}

[[ "$(firing)" == 0 ]] || { echo "AppDown is already firing; fix that first (make alerts)" >&2; exit 1; }

echo "Stopping the app container"
vm/ssh.sh sfs-app 'cd /opt/stack && sudo docker compose stop app' >/dev/null 2>&1
trap 'vm/ssh.sh sfs-app "cd /opt/stack && sudo docker compose start app" >/dev/null 2>&1' EXIT

echo "Waiting for AppDown (fires after 2 minutes of failed probes)"
if fired="$(wait_for 1 420)"; then
  echo "AppDown firing after ${fired}s"
else
  echo "AppDown did not fire within 7 minutes" >&2
  exit 1
fi
vm/ssh.sh sfs-backup 'amtool --alertmanager.url=http://127.0.0.1:9093 alert query alertname=AppDown'

echo "Starting the app again"
vm/ssh.sh sfs-app 'cd /opt/stack && sudo docker compose start app' >/dev/null 2>&1
trap - EXIT
if cleared="$(wait_for 0 420)"; then
  echo "AppDown resolved after ${cleared}s"
else
  echo "AppDown still firing after 7 minutes" >&2
  exit 1
fi
echo "PASS: down -> alert in ${fired}s, back up -> resolved in ${cleared}s"
