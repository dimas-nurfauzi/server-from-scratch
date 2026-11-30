#!/usr/bin/env bash
# Build the backend image and the frontend bundle from the committed HEAD of
# the sibling repos (uncommitted changes are never shipped). Results go to
# build/ and are named by git SHA, so an older build can be deployed again.
#
#   scripts/build.sh                 # uses ../invoicing-saas and ../invoicing-saas-web
#   BACKEND_REPO=... WEB_REPO=... scripts/build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND_REPO="${BACKEND_REPO:-$ROOT/../invoicing-saas}"
WEB_REPO="${WEB_REPO:-$ROOT/../invoicing-saas-web}"
OUT="$ROOT/build"
NODE_IMAGE="node:24-alpine"

command -v docker >/dev/null || { echo "docker is not installed" >&2; exit 1; }
mkdir -p "$OUT"

warn_dirty() {
  if [[ -n "$(git -C "$1" status --porcelain)" ]]; then
    echo "note: $1 has uncommitted changes; building HEAD only" >&2
  fi
}

# --- backend: Docker image, built from `git archive HEAD` (context via stdin)
warn_dirty "$BACKEND_REPO"
app_version="$(git -C "$BACKEND_REPO" rev-parse --short=12 HEAD)"
app_tar="$OUT/invoicing-saas-$app_version.tar.gz"
if [[ -f "$app_tar" ]]; then
  echo "backend $app_version already built"
else
  echo "Building backend $app_version..."
  git -C "$BACKEND_REPO" archive --format=tar HEAD \
    | docker build -t "invoicing-saas:$app_version" -
  docker save "invoicing-saas:$app_version" | gzip -1 > "$app_tar.tmp"
  mv "$app_tar.tmp" "$app_tar"
fi

# --- frontend: static files, built in a throwaway Node container
warn_dirty "$WEB_REPO"
web_version="$(git -C "$WEB_REPO" rev-parse --short=12 HEAD)"
web_dir="$OUT/web-$web_version"
if [[ -d "$web_dir" ]]; then
  echo "frontend $web_version already built"
else
  echo "Building frontend $web_version..."
  src="$(mktemp -d)"
  trap 'docker run --rm -v "$src:/src" "$NODE_IMAGE" rm -rf /src/node_modules /src/dist >/dev/null 2>&1 || true; rm -rf -- "$src"' EXIT
  git -C "$WEB_REPO" archive --format=tar HEAD | tar -x -C "$src"
  # Empty VITE_API_BASE_URL: the browser calls /api on the same origin and
  # Caddy forwards it to the backend, so no CORS is needed.
  docker run --rm -v "$src:/src" -w /src -e VITE_API_BASE_URL= "$NODE_IMAGE" \
    sh -c 'npm ci --no-audit --no-fund && npm run build'
  cp -r "$src/dist" "$web_dir.tmp"
  mv "$web_dir.tmp" "$web_dir"
fi

cat > "$OUT/latest.env" <<EOF
APP_VERSION=$app_version
WEB_VERSION=$web_version
EOF
echo "Built: APP_VERSION=$app_version WEB_VERSION=$web_version"
