#!/usr/bin/env bash
# Apply db/migrations/*.sql to a throwaway local Postgres cluster and assert STD-63 behavior (RLS, allowlist, seed coverage).
# Usage: scripts/verify-migrations.sh   (needs Postgres server binaries; looks in /usr/lib/postgresql/*/bin)
# CI: set PGBIN=/usr/lib/postgresql/17/bin. psql comes from PGBIN when present, otherwise from PATH (or set PSQL_BIN).
# Runs as any non-root user; the throwaway cluster lives in a temp dir on a Unix socket only (no TCP).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin /workspace/tools/postgresql-17-local/root/usr/lib/postgresql/*/bin 2>/dev/null | while read -r d; do [ -x "$d/initdb" ] && echo "$d"; done | tail -1)}"
[ -x "$PGBIN/initdb" ] || { echo "verify-migrations: no Postgres server binaries found (set PGBIN)"; exit 2; }
if [ -z "${PSQL_BIN:-}" ]; then
  if [ -x "$PGBIN/psql" ]; then PSQL_BIN="$PGBIN/psql"; else PSQL_BIN="$(command -v psql || true)"; fi
fi
[ -x "$PSQL_BIN" ] || { echo "verify-migrations: psql not found (set PSQL_BIN)"; exit 2; }
echo "verify-migrations: server $("$PGBIN/postgres" --version), client $("$PSQL_BIN" --version)"
TMP="$(mktemp -d)"; PORT="${PGPORT_VERIFY:-55439}"
cleanup() { "$PGBIN/pg_ctl" -D "$TMP/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap cleanup EXIT
"$PGBIN/initdb" -D "$TMP/data" -U owner --auth=trust >/dev/null
"$PGBIN/pg_ctl" -D "$TMP/data" -o "-k $TMP -p $PORT -c listen_addresses=''" -l "$TMP/log" -w start >/dev/null
PSQL=("$PSQL_BIN" -X -q -v ON_ERROR_STOP=1 -h "$TMP" -p "$PORT" -U owner -d postgres)
for f in "$ROOT"/db/migrations/0*.sql; do echo "apply $(basename "$f")"; "${PSQL[@]}" -f "$f"; done
echo "re-apply 0002 (idempotent)"; "${PSQL[@]}" -f "$ROOT/db/migrations/0002_spokane_courses_seed.sql"

CITY=829bfee1-c64a-53c9-89b4-8a7d8513adef
OTHER=00000000-0000-4000-8000-000000000999
GA=00000000-0000-4000-8000-0000000000a1
GB=00000000-0000-4000-8000-0000000000b2
R1=00000000-0000-4000-8000-00000000f001
fails=0; passes=0
check() { # label, expected, sql (runs as the migration owner)
  local got; got="$("${PSQL[@]}" -tA -c "$3" 2>&1 | tail -1)" || true
  if [ "$got" = "$2" ]; then echo "ok:   $1"; passes=$((passes+1)); else echo "FAIL: $1 (expected '$2', got '$got')"; fails=$((fails+1)); fi
}
run_app() { # tenant, golfer, sql (runs as spokane_golf_app inside a transaction with the session context)
  printf '%s\n' "BEGIN;" "SET LOCAL ROLE spokane_golf_app;" "SELECT set_config('app.tenant_id', '$1', true), set_config('app.golfer_id', '$2', true) \\g /dev/null" "$3;" "COMMIT;" \
    | "$PSQL_BIN" -X -q -tA -h "$TMP" -p "$PORT" -U owner -d postgres 2>&1 | grep -v '^COMMIT$\|^ROLLBACK$' | head -1 || true
}
checkapp() { local got; got="$(run_app "$2" "$3" "$4")"; if [ "$got" = "$5" ]; then echo "ok:   $1"; passes=$((passes+1)); else echo "FAIL: $1 (expected '$5', got '$got')"; fails=$((fails+1)); fi; }

check "every table ENABLE+FORCE RLS" "0" "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='spokane_golf' AND c.relkind='r' AND NOT (c.relrowsecurity AND c.relforcerowsecurity)"
check "twelve tables" "12" "SELECT count(*) FROM pg_tables WHERE schemaname='spokane_golf'"
check "no float/real/money columns" "0" "SELECT count(*) FROM information_schema.columns WHERE table_schema='spokane_golf' AND data_type IN ('real','double precision','money')"
check "cents columns are bigint" "0" "SELECT count(*) FROM information_schema.columns WHERE table_schema='spokane_golf' AND column_name LIKE '%cents%' AND data_type <> 'bigint'"
check "app role has no BYPASSRLS" "f" "SELECT rolbypassrls FROM pg_roles WHERE rolname='spokane_golf_app'"
checkapp "app: no context -> 0 courses" "" "" "SELECT count(*) FROM spokane_golf.spokane_courses" "0"
checkapp "app: city tenant -> 4 courses" "$CITY" "" "SELECT count(*) FROM spokane_golf.spokane_courses" "4"
checkapp "app: city tenant -> 72 hole rows" "$CITY" "" "SELECT count(*) FROM spokane_golf.spokane_course_holes" "72"
checkapp "app: 23 City tee ratings" "$CITY" "" "SELECT count(*) FROM spokane_golf.spokane_course_tees" "23"
checkapp "app: slugs" "$CITY" "" "SELECT string_agg(slug, ',' ORDER BY slug) FROM spokane_golf.spokane_courses" "creek-at-qualchan,downriver,esmeralda,indian-canyon"
checkapp "app: city par totals" "$CITY" "" "SELECT string_agg(slug||'='||city_par, ',' ORDER BY slug) FROM spokane_golf.spokane_courses" "creek-at-qualchan=72,downriver=71,esmeralda=70,indian-canyon=71"
checkapp "app: hole pars sum to City par where complete" "$CITY" "" "SELECT string_agg(c.slug||'='||coalesce(h.sum_par::text,'incomplete'), ',' ORDER BY c.slug) FROM spokane_golf.spokane_courses c JOIN (SELECT course_id, CASE WHEN count(par)=18 THEN sum(par) END AS sum_par FROM spokane_golf.spokane_course_holes GROUP BY course_id) h ON h.course_id=c.id" "creek-at-qualchan=72,downriver=71,esmeralda=incomplete,indian-canyon=71"
checkapp "app: holes with USGS elevation" "$CITY" "" "SELECT count(*) FROM spokane_golf.spokane_course_holes WHERE elevation_delta_ft IS NOT NULL" "57"
checkapp "app: no stroke index / scorecard yardage invented" "$CITY" "" "SELECT (SELECT count(*) FROM spokane_golf.spokane_course_holes WHERE handicap IS NOT NULL) + (SELECT count(*) FROM spokane_golf.spokane_course_hole_yardages)" "0"
checkapp "app: other tenant -> 0 courses" "$OTHER" "" "SELECT count(*) FROM spokane_golf.spokane_courses" "0"
checkapp "app: cannot write course data" "$CITY" "" "INSERT INTO spokane_golf.spokane_courses (tenant_id, slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url, osm_element_type, osm_element_id, retrieved_on) VALUES ('$CITY','downriver','x','x',70,6000,'x','x','https://my.spokanecity.org/golf/x/','way',1,'2026-12-12')" "ERROR:  permission denied for table spokane_courses"
check "allowlist CHECK rejects a fifth course" "rejected" "DO \$\$ BEGIN PERFORM set_config('app.tenant_id','$CITY',true); INSERT INTO spokane_golf.spokane_courses (tenant_id, slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url, osm_element_type, osm_element_id, retrieved_on) VALUES ('$CITY','manito','x','x',70,6000,'x','x','https://my.spokanecity.org/golf/x/','way',1,'2026-12-12'); RAISE EXCEPTION 'inserted'; EXCEPTION WHEN check_violation THEN NULL; END \$\$; SELECT 'rejected'"

# Golfer flows.
run_app "$CITY" "$GA" "INSERT INTO spokane_golf.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ('$GA','$CITY','sub-a','Golfer A')" >/dev/null
run_app "$CITY" "$GB" "INSERT INTO spokane_golf.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ('$GB','$CITY','sub-b','Golfer B')" >/dev/null
checkapp "golfer cannot create someone else's profile" "$CITY" "$GA" "INSERT INTO spokane_golf.golfer_profiles (tenant_id, auth_subject, display_name) VALUES ('$CITY','sub-x','X')" 'ERROR:  new row violates row-level security policy for table "golfer_profiles"'
run_app "$CITY" "$GA" "INSERT INTO spokane_golf.golfer_rounds (id, tenant_id, course_id, owner_golfer_id, played_on) SELECT '$R1', '$CITY', id, '$GA', '2026-12-12' FROM spokane_golf.spokane_courses WHERE slug='indian-canyon'" >/dev/null
checkapp "owner sees own round" "$CITY" "$GA" "SELECT count(*) FROM spokane_golf.golfer_rounds" "1"
checkapp "other golfer cannot see it yet" "$CITY" "$GB" "SELECT count(*) FROM spokane_golf.golfer_rounds" "0"
run_app "$CITY" "$GA" "INSERT INTO spokane_golf.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R1','$GA','$GA'), ('$CITY','$R1','$GB','$GA')" >/dev/null
checkapp "added player sees the round" "$CITY" "$GB" "SELECT count(*) FROM spokane_golf.golfer_rounds" "1"
checkapp "player enters own score" "$CITY" "$GB" "INSERT INTO spokane_golf.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GB',1,5,'$GB') RETURNING strokes" "5"
checkapp "tab line in integer cents" "$CITY" "$GB" "INSERT INTO spokane_golf.tab_settlements (tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$CITY','$R1','$GB','$GA',1500,'nassau') RETURNING amount_cents" "1500"
checkapp "golfer in another tenant sees nothing" "$OTHER" "$GA" "SELECT (SELECT count(*) FROM spokane_golf.golfer_rounds)+(SELECT count(*) FROM spokane_golf.tab_settlements)+(SELECT count(*) FROM spokane_golf.golfer_profiles)" "0"

# FORCE ROW LEVEL SECURITY: a non-superuser table owner gets no rows without the tenant context.
"${PSQL[@]}" -c "CREATE ROLE owner_probe NOSUPERUSER NOBYPASSRLS; GRANT USAGE ON SCHEMA spokane_golf TO owner_probe; GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA spokane_golf TO owner_probe; ALTER TABLE spokane_golf.spokane_courses OWNER TO owner_probe;"
check "FORCE: table owner without context sees 0" "0" "BEGIN; SET LOCAL ROLE owner_probe; SELECT count(*) FROM spokane_golf.spokane_courses; COMMIT;"
check "FORCE: table owner with city context sees 4" "4" "BEGIN; SET LOCAL ROLE owner_probe; SELECT set_config('app.tenant_id','$CITY',true) IS NULL; SELECT count(*) FROM spokane_golf.spokane_courses; COMMIT;"
check "FORCE flag set on owned table" "t" "SELECT relforcerowsecurity FROM pg_class WHERE oid='spokane_golf.spokane_courses'::regclass"

if [ "$fails" -gt 0 ]; then echo "verify-migrations: $passes passed, $fails failed"; exit 1; fi
echo "verify-migrations: all checks passed ($passes/$passes)"
