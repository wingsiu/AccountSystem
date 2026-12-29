#!/usr/bin/env bash
# Build AccountSystem Docker image on Mac (linux/amd64), load + run on Synology NAS.
# Prefer this after finishing new features — much faster than compiling on the NAS.
#
# Prerequisites: Docker Desktop on Mac, ssh diskstation, passwordless sudo docker
# See docs/NAS_DEPLOY.md
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEPLOY="${1:-/volume1/homes/alpha/accountsystem}"
HOST="${NAS_SSH_HOST:-diskstation}"
IMAGE="accountsystem:latest"
NAME="accountsystem"
HOST_PORT="${ACCOUNT_SYSTEM_PORT:-8090}"
PLATFORM="${DOCKER_PLATFORM:-linux/amd64}"

# Docker Desktop CLI may live under the app bundle before /usr/local links exist.
export PATH="/Applications/Docker.app/Contents/Resources/bin:${HOME}/bin:/usr/local/bin:${PATH}"
if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: docker not found. Install/open Docker Desktop, then retry."
  exit 1
fi
if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker engine not running. Open Docker Desktop and wait until it is ready."
  exit 1
fi

cd "$ROOT"

echo "=== Ensure remote deploy dir + .env ==="
ssh "$HOST" "mkdir -p '${DEPLOY}'"
ssh "$HOST" "
  if [[ ! -f '${DEPLOY}/.env' ]]; then
    echo 'Missing ${DEPLOY}/.env — create it once (DB_*, JWT_SECRET, …)'
    exit 1
  fi
  if ! sudo -n /usr/local/bin/docker info >/dev/null 2>&1; then
    echo 'ERROR: sudo docker needs a password. See docs/NAS_DEPLOY.md'
    exit 1
  fi
"

echo "=== Docker build on Mac (${PLATFORM}) ==="
docker buildx build \
  --platform "${PLATFORM}" \
  -t "${IMAGE}" \
  --load \
  .

echo "=== Transfer image → ${HOST} ==="
docker save "${IMAGE}" | ssh "$HOST" 'sudo -n /usr/local/bin/docker load'

echo "=== Sync runtime files (.env kept; scripts optional) ==="
# Keep a thin copy of scripts on NAS for debugging; image already contains app.
TMP_TGZ="$(mktemp /tmp/accountsystem-meta.XXXXXX.tgz)"
tar czf "$TMP_TGZ" -C "$ROOT" Dockerfile scripts/nas-docker-run-macbuild.sh docs/NAS_DEPLOY.md 2>/dev/null || true
cat "$TMP_TGZ" | ssh "$HOST" "tar xzf - -C '${DEPLOY}'" || true
rm -f "$TMP_TGZ"

echo "=== Run container on ${HOST} ==="
ssh "$HOST" "
  set -euo pipefail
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
    -e RECEIPT_PHOTOS_DIR=/app/data/receipt-photos \
    -v '${DEPLOY}/data:/app/data' \
    -p ${HOST_PORT}:8080 \
    '${IMAGE}'
  sleep 2
  sudo -n /usr/local/bin/docker ps --filter name='${NAME}'
  echo '--- logs ---'
  sudo -n /usr/local/bin/docker logs '${NAME}' --tail 30
  echo '--- health ---'
  wget -qO- http://127.0.0.1:${HOST_PORT}/health || curl -s http://127.0.0.1:${HOST_PORT}/health || true
  echo
"

echo
echo "Done (Mac build → NAS run)."
echo "  LAN:    http://192.168.0.109:${HOST_PORT}"
echo "  Health: http://192.168.0.109:${HOST_PORT}/health"
