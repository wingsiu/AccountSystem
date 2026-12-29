#!/usr/bin/env bash
# Full backup of the active database from .env (DB_HOST, DB_PORT, DB_USER, DB_PASSWORD, DB_NAME).
# Usage: ./scripts/backup-mysql.sh [local|aws]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${1:-local}"
ENV_FILE="$ROOT_DIR/.env"

if [[ "$TARGET" == "local" || "$TARGET" == "aws" ]]; then
  "$ROOT_DIR/scripts/use-env.sh" "$TARGET"
fi

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing $ENV_FILE — run: ./scripts/use-env.sh local"
  exit 1
fi

# shellcheck disable=SC1090
set -a
source "$ENV_FILE"
set +a

for var in DB_HOST DB_PORT DB_USER DB_PASSWORD DB_NAME; do
  if [[ -z "${!var:-}" ]]; then
    echo "Missing $var in $ENV_FILE"
    exit 1
  fi
done

MYSQLDUMP="${MYSQLDUMP:-/usr/local/mysql/bin/mysqldump}"
if [[ ! -x "$MYSQLDUMP" ]]; then
  MYSQLDUMP="$(command -v mysqldump || true)"
fi
if [[ -z "$MYSQLDUMP" || ! -x "$MYSQLDUMP" ]]; then
  echo "mysqldump not found. Set MYSQLDUMP=/path/to/mysqldump"
  exit 1
fi

BACKUP_DIR="$ROOT_DIR/backups"
mkdir -p "$BACKUP_DIR"
STAMP="$(date +%Y-%m-%d_%H%M%S)"
OUT="$BACKUP_DIR/${DB_NAME}_backup_${STAMP}.sql"

echo "Backing up $DB_NAME @ $DB_HOST:$DB_PORT → $OUT"

"$MYSQLDUMP" \
  -h "$DB_HOST" \
  -P "$DB_PORT" \
  -u "$DB_USER" \
  -p"$DB_PASSWORD" \
  --single-transaction \
  --column-statistics=0 \
  --routines \
  --triggers \
  "$DB_NAME" > "$OUT"

echo "Done: $(ls -lh "$OUT" | awk '{print $5, $9}')"
