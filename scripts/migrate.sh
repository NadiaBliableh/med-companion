#!/usr/bin/env bash
# Apply backend/sql/*.sql in filename order inside the db container.
#
# Idempotent: each file is recorded in public.schema_migrations and applied once.
# Safe on both a brand-new database and one that already has the schema.
#
# Usage (from anywhere):  bash scripts/migrate.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# psql inside the db container, using the container's own POSTGRES_* variables,
# so this script never needs to read .env.
psqlc() {
  docker compose exec -T db sh -c \
    'psql -v ON_ERROR_STOP=1 -qAt -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"' sh "$@"
}

exists() {  # exists <schema.table>  ->  prints t / f
  psqlc -c "SELECT to_regclass('$1') IS NOT NULL;"
}

mark() {
  psqlc -c "INSERT INTO public.schema_migrations (filename) VALUES ('$1') ON CONFLICT DO NOTHING;"
}

psqlc -c "CREATE TABLE IF NOT EXISTS public.schema_migrations (
            filename   text PRIMARY KEY,
            applied_at timestamptz NOT NULL DEFAULT now());"

shopt -s nullglob
files=(backend/sql/*.sql)
if [ ${#files[@]} -eq 0 ]; then echo "no SQL files found in backend/sql" >&2; exit 1; fi

for f in "${files[@]}"; do
  name="$(basename "$f")"

  if [ "$(psqlc -c "SELECT 1 FROM public.schema_migrations WHERE filename = '$name';")" = "1" ]; then
    echo "skip     $name (already applied)"
    continue
  fi

  case "$name" in
    000_*)
      # Full initial schema: for an EMPTY database only (plain CREATE TABLE).
      if [ "$(exists public.users)" = "t" ]; then
        echo "baseline $name (schema already present, not re-run)"
        mark "$name"; continue
      fi
      ;;
    001_*)
      # 000 already creates auth_sessions; its header says not to run 001 after it.
      if [ "$(exists public.auth_sessions)" = "t" ]; then
        echo "baseline $name (auth_sessions already present, not re-run)"
        mark "$name"; continue
      fi
      ;;
  esac

  echo "apply    $name"
  psqlc -f - < "$f"
  mark "$name"
done

echo "migrations up to date."
