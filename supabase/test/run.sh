#!/usr/bin/env bash
# Runs every migration and test against a throwaway local Postgres (no Docker, no Supabase account).
#   supabase/test/run.sh
# Needs Postgres 15+ binaries on PATH (brew install postgresql@17).
set -euo pipefail
# macOS Postgres refuses to start without a valid locale ("postmaster became multithreaded").
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
tmp="$(mktemp -d)"
port=54329
trap 'pg_ctl -D "$tmp/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

initdb -D "$tmp/data" -U postgres --auth=trust --encoding=UTF8 >/dev/null
pg_ctl -D "$tmp/data" -o "-p $port -k $tmp -c listen_addresses=''" -l "$tmp/log" -w start >/dev/null

run() { psql -h "$tmp" -p "$port" -U postgres -d postgres -v ON_ERROR_STOP=1 -q "$@"; }

run -f "$here/supabase-stub.sql"
for m in "$root"/migrations/*.sql; do
  echo "migrate  $(basename "$m")"
  run -f "$m"
done
for t in "$here"/*.test.sql; do
  echo "test     $(basename "$t")"
  run -f "$t"
done
for r in "$here"/*.sh; do
  [[ "$(basename "$r")" == run.sh ]] && continue
  echo "race     $(basename "$r")"
  PGHOST="$tmp" PGPORT=$port bash "$r"
done
