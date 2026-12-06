#!/usr/bin/env bash
# Try the whole site locally with no accounts: throwaway Postgres + fake Supabase + the real Worker
# and pages on http://localhost:8790. Sign-in is faked: test/local.mjs prints sessions to paste in.
#   web/test/run-local.sh
set -euo pipefail
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8

web="$(cd "$(dirname "$0")/.." && pwd)"
db="$web/../supabase"
tmp="$(mktemp -d)"
export PGHOST="$tmp" PGPORT=54331
cleanup() { [[ -n "${node_pid:-}" ]] && kill "$node_pid" 2>/dev/null; pg_ctl -D "$tmp/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT
trap 'exit 0' INT TERM

initdb -D "$tmp/data" -U postgres --auth=trust --encoding=UTF8 >/dev/null
pg_ctl -D "$tmp/data" -o "-p $PGPORT -k $tmp -c listen_addresses=''" -l "$tmp/log" -w start >/dev/null
psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 -f "$db/test/supabase-stub.sql"
for m in "$db"/migrations/*.sql; do psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 -f "$m"; done

cd "$web"
npx vite build --logLevel warn
node test/local.mjs &
node_pid=$!
wait "$node_pid"
