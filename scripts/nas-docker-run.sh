#!/usr/bin/env bash
# Sync AccountSystem → Synology NAS, then docker build & run.
# Prerequisites: ssh diskstation, passwordless sudo docker (see docs/NAS_DEPLOY.md)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEPLOY="${1:-/volume1/homes/alpha/accountsystem}"
HOST="${NAS_SSH_HOST:-diskstation}"
IMAGE="accountsystem:latest"
NAME="accountsystem"
HOST_PORT="${ACCOUNT_SYSTEM_PORT:-8090}"

echo "=== Sync project → ${HOST}:${DEPLOY} ==="
TMP_TGZ="$(mktemp /tmp/accountsystem.XXXXXX.tgz)"
tar czf "$TMP_TGZ" -C "$ROOT" \
  --exclude .git \
  --exclude .env \
  --exclude '**/.env' \
  --exclude backend/.env \
  --exclude '**/node_modules' \
  --exclude '**/.build' \
  --exclude frontend-web/build \
  --exclude frontend-ios \
  --exclude frontend-miniprogram \
  --exclude backups \
  --exclude signage \
  Dockerfile \
  .dockerignore \
  backend \
  frontend-web \
  scripts \
  docs/NAS_DEPLOY.md

ssh "$HOST" "mkdir -p '${DEPLOY}'"
# Keep remote .env if present
cat "$TMP_TGZ" | ssh "$HOST" "tar xzf - -C '${DEPLOY}'"
rm -f "$TMP_TGZ"

echo "=== Ensure remote .env ==="
ssh "$HOST" "
  if [[ ! -f '${DEPLOY}/.env' ]]; then
    echo 'Missing ${DEPLOY}/.env'
    echo 'Create it on the NAS (DB_*, JWT_SECRET, etc). Example from Mac:'
    echo '  scp backend/.env ${HOST}:${DEPLOY}/.env'
    exit 1
  fi
"

echo "=== Docker build & run on ${HOST} ==="
ssh "$HOST" "
  set -euo pipefail
  cd '${DEPLOY}'
  if ! sudo -n /usr/local/bin/docker info >/dev/null 2>&1; then
    echo 'ERROR: sudo docker needs a password. See docs/NAS_DEPLOY.md'
    exit 1
  fi
  sudo -n /usr/local/bin/docker build -t '${IMAGE}' .
  sudo -n /usr/local/bin/docker rm -f '${NAME}' 2>/dev/null || true
  mkdir -p '${DEPLOY}/data/receipt-photos'
  # Migrate legacy layout: receipt-photos/ at deploy root → data/receipt-photos/
  if [[ -d '${DEPLOY}/receipt-photos' ]]; then
    shopt -s dotglob nullglob
    for f in '${DEPLOY}/receipt-photos'/*; do
      [[ -e \"\$f\" ]] || continue
      mv \"\$f\" '${DEPLOY}/data/receipt-photos/' 2>/dev/null || true
    done
    rmdir '${DEPLOY}/receipt-photos' 2>/dev/null || true
  fi
  sudo -n /usr/local/bin/docker run -d \
    --name '${NAME}' \
    --restart always \
    --env-file '${DEPLOY}/.env' \
    -e PORT=8080 \
    -v '${DEPLOY}/data:/app/data' \
    -p ${HOST_PORT}:8080 \
    '${IMAGE}'
  sleep 3
  sudo -n /usr/local/bin/docker ps --filter name='${NAME}'
  echo '--- logs ---'
  sudo -n /usr/local/bin/docker logs '${NAME}' --tail 40
  echo '--- health ---'
  wget -qO- http://127.0.0.1:${HOST_PORT}/health || curl -s http://127.0.0.1:${HOST_PORT}/health || true
  echo
"

echo
echo "Done."
echo "  LAN:     http://192.168.0.109:${HOST_PORT}"
echo "  Remote:  http://ans4u.myds.me:${HOST_PORT}  (needs router port forward ${HOST_PORT}→NAS)"
echo "  API:     http://192.168.0.109:${HOST_PORT}/api/v1"
echo "  Health:  http://192.168.0.109:${HOST_PORT}/health"
