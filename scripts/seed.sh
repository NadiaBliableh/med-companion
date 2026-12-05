#!/usr/bin/env bash
# Seed every OSCE case JSON in backend/seeds/ through the api container.
#
# Idempotent: seed_case.py upserts on natural keys, so re-running updates the
# existing rows instead of duplicating them.
#
# Usage:
#   bash scripts/seed.sh            # all OSCE cases
#   bash scripts/seed.sh --learn    # also the Learn content (subject, lessons, Heart Chambers)
#
# The seed files are the ones baked into the api image. After adding or editing
# a JSON file, rebuild first:  docker compose up -d --build api
set -euo pipefail
cd "$(dirname "$0")/.."

with_learn=0
for arg in "$@"; do
  case "$arg" in
    --learn) with_learn=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

shopt -s nullglob
cases=(backend/seeds/*.json)
if [ ${#cases[@]} -eq 0 ]; then echo "no case JSON files in backend/seeds" >&2; exit 1; fi

for f in "${cases[@]}"; do
  name="$(basename "$f")"
  echo "seed case  $name"
  docker compose exec -T api python seeds/seed_case.py "seeds/$name"
done

if [ "$with_learn" -eq 1 ]; then
  for s in seed_learn_content seed_lesson_overview seed_lesson_core_anatomy; do
    echo "seed learn $s"
    docker compose exec -T api python "scripts/$s.py"
  done
fi

echo "seeding done."
