#!/usr/bin/env bash
# Spins up a throw-away PostgreSQL 16 cluster, applies the Supabase stub,
# every migration, the seed and the test suites. Usage: supabase/tests/run_local.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PGBIN="${PGBIN:-/usr/lib/postgresql/16/bin}"
WORK="$(mktemp -d)"
PORT="${PGPORT_TEST:-54329}"
cleanup() { "$PGBIN/pg_ctl" -D "$WORK/data" stop -m immediate >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
RUNAS=""
if [ "$(id -u)" = "0" ]; then chown -R postgres "$WORK"; RUNAS="runuser -u postgres --"; fi
$RUNAS "$PGBIN/initdb" -D "$WORK/data" -U postgres -A trust >/dev/null
$RUNAS "$PGBIN/pg_ctl" -D "$WORK/data" -o "-p $PORT -k $WORK -c listen_addresses=''" -l "$WORK/log" start >/dev/null
PSQL=(psql -h "$WORK" -p "$PORT" -U postgres -d postgres -v ON_ERROR_STOP=1 -q -X)
"${PSQL[@]}" -f "$ROOT/supabase/tests/00_local_supabase_stub.sql"
for f in "$ROOT"/supabase/migrations/*.sql; do echo "migrate: $(basename "$f")"; "${PSQL[@]}" -f "$f"; done
if [ "${WITH_SEED:-0}" = "1" ]; then
  "${PSQL[@]}" -f "$ROOT/supabase/seed.sql"
  "${PSQL[@]}" -c "select count(*) as seeded_teams from public.teams"
  echo "SEED OK (tests skipped: they create their own data)"; exit 0
fi
for f in "$ROOT"/supabase/tests/[1-9]*.sql; do echo "test:    $(basename "$f")"; (cd "$ROOT" && "${PSQL[@]}" -f "$f"); done
node --experimental-strip-types --test "$ROOT/supabase/tests/youtube.test.ts" >/dev/null && echo "test:    youtube.test.ts"
echo "ALL TESTS PASSED"
