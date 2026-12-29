#!/usr/bin/env bash
# Sync local backend/data (receipt photos + payer fingerprints) → NAS persistent volume.
# Safe to re-run; uses rsync --update (keeps newer NAS files).
#
# Usage:
#   ./scripts/nas-sync-data.sh
#   ./scripts/nas-sync-data.sh /volume1/homes/alpha/accountsystem
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCAL_DATA="${ROOT}/backend/data"
DEPLOY="${1:-/volume1/homes/alpha/accountsystem}"
HOST="${NAS_SSH_HOST:-diskstation}"
REMOTE_DATA="${DEPLOY}/data"

if [[ ! -d "${LOCAL_DATA}/receipt-photos" ]]; then
  echo "No local data at ${LOCAL_DATA}/receipt-photos"
  exit 1
fi

LOCAL_PHOTOS="$(find "${LOCAL_DATA}/receipt-photos" -type f 2>/dev/null | wc -l | tr -d ' ')"
echo "=== Sync data → ${HOST}:${REMOTE_DATA} ==="
echo "Local receipt photos: ${LOCAL_PHOTOS}"
if [[ -f "${LOCAL_DATA}/payer-fingerprints.json" ]]; then
  echo "Local payer-fingerprints.json: $(wc -c < "${LOCAL_DATA}/payer-fingerprints.json" | tr -d ' ') bytes"
else
  echo "No local payer-fingerprints.json (skip)"
fi

ssh "$HOST" "mkdir -p '${REMOTE_DATA}/receipt-photos'"

RSYNC_OPTS=(-avz --update --progress)
if command -v rsync >/dev/null 2>&1; then
  rsync "${RSYNC_OPTS[@]}" \
    "${LOCAL_DATA}/receipt-photos/" \
    "${HOST}:${REMOTE_DATA}/receipt-photos/"
  if [[ -f "${LOCAL_DATA}/payer-fingerprints.json" ]]; then
    rsync "${RSYNC_OPTS[@]}" \
      "${LOCAL_DATA}/payer-fingerprints.json" \
      "${HOST}:${REMOTE_DATA}/payer-fingerprints.json"
  fi
else
  echo "rsync not found; falling back to tar"
  TMP_TGZ="$(mktemp /tmp/accountsystem-data.XXXXXX.tgz)"
  tar czf "$TMP_TGZ" -C "${LOCAL_DATA}" receipt-photos payer-fingerprints.json 2>/dev/null \
    || tar czf "$TMP_TGZ" -C "${LOCAL_DATA}" receipt-photos
  cat "$TMP_TGZ" | ssh "$HOST" "tar xzf - -C '${REMOTE_DATA}'"
  rm -f "$TMP_TGZ"
fi

REMOTE_PHOTOS="$(ssh "$HOST" "find '${REMOTE_DATA}/receipt-photos' -type f 2>/dev/null | wc -l" | tr -d ' ')"
echo
echo "Done. NAS receipt photos: ${REMOTE_PHOTOS}"
ssh "$HOST" "ls -la '${REMOTE_DATA}/payer-fingerprints.json' 2>/dev/null || echo '(no fingerprints file on NAS yet)'"
