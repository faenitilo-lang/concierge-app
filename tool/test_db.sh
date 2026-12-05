#!/usr/bin/env bash
# Runs every migration on a fresh scratch database in a local Postgres, then every test in supabase/tests.
# Needs a local Postgres 15+ the current user can reach as a superuser (default: `sudo -u postgres`).
# Usage: tool/test_db.sh            (PSQL can be overridden, e.g. PSQL="psql -h localhost -U postgres")
set -euo pipefail
cd "$(dirname "$0")/.."
DB=concierge_test
if [[ -z "${PSQL:-}" ]]; then
  if [[ "$(id -u)" == 0 ]]; then PSQL="runuser -u postgres -- psql"; else PSQL="psql"; fi
fi
run() { $PSQL -X -q -v ON_ERROR_STOP=1 "$@"; }
run -d postgres -c "drop database if exists $DB" -c "create database $DB"
cat tool/supabase_shim.sql | run -d $DB
for f in supabase/migrations/*.sql; do
  echo "migrate  $f"
  cat "$f" | run -d $DB
done
pass=0
for f in supabase/tests/*.sql; do
  echo "test     $f"
  cat "$f" | run -d $DB -o /dev/null
  pass=$((pass+1))
done
echo "All $pass database test files passed."
