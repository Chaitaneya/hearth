#!/usr/bin/env bash
# End-to-end API test with no accounts: throwaway Postgres + fake Supabase + the real Worker.
#   web/test/run-api.sh
set -euo pipefail
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8

web="$(cd "$(dirname "$0")/.." && pwd)"
db="$web/../supabase"
tmp="$(mktemp -d)"
export PGHOST="$tmp" PGPORT=54330
trap 'pg_ctl -D "$tmp/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

initdb -D "$tmp/data" -U postgres --auth=trust --encoding=UTF8 >/dev/null
pg_ctl -D "$tmp/data" -o "-p $PGPORT -k $tmp -c listen_addresses=''" -l "$tmp/log" -w start >/dev/null
psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 -f "$db/test/supabase-stub.sql"
for m in "$db"/migrations/*.sql; do psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 -f "$m"; done

mkdir -p "$web/dist"   # wrangler wants the assets folder to exist
cd "$web"
node test/api.test.mjs
