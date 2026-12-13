#!/usr/bin/env bash
# Apply db/migrations/*.sql to a throwaway local Postgres cluster and assert STD-63 behavior: RLS, allowlist, seed
# coverage, and adversarial authorization attacks (self-enrollment, cross-golfer score tampering, finalized/settled
# immutability, participant constraints, session-context isolation, app-role privilege guard).
# Usage: scripts/verify-migrations.sh   (needs Postgres server binaries; looks in /usr/lib/postgresql/*/bin)
# CI: set PGBIN=/usr/lib/postgresql/17/bin. psql comes from PGBIN when present, otherwise from PATH (or set PSQL_BIN).
# Runs as any non-root user; the throwaway cluster lives in a temp dir on a Unix socket only (no TCP).
#
# Strictness: every statement runs with ON_ERROR_STOP=1 and VERBOSITY verbose. A check passes only on the exact
# expected result with exit 0, or (for attacks) on a non-zero exit whose error carries the exact expected SQLSTATE and
# message. Setup steps abort the script on any error. Nothing is piped through "|| true" or truncated with head.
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
for f in "$ROOT"/db/migrations/0*.sql; do echo "apply $(basename "$f")"; "${PSQL[@]}" -f "$f" >/dev/null; done
echo "re-apply 0002 (idempotent)"; "${PSQL[@]}" -f "$ROOT/db/migrations/0002_spokane_courses_seed.sql" >/dev/null

CITY=829bfee1-c64a-53c9-89b4-8a7d8513adef
OTHER=00000000-0000-4000-8000-000000000999
GA=00000000-0000-4000-8000-0000000000a1   # round owner
GB=00000000-0000-4000-8000-0000000000b2   # invited player
GC=00000000-0000-4000-8000-0000000000c3   # same tenant, never invited (knows the round UUID)
GHOST=00000000-0000-4000-8000-0000000000d4 # no profile at all
R1=00000000-0000-4000-8000-00000000f001
R2=00000000-0000-4000-8000-00000000f002
N1=00000000-0000-4000-8000-00000000e001
S1=00000000-0000-4000-8000-00000000e101
T1=00000000-0000-4000-8000-00000000e201
T2=00000000-0000-4000-8000-00000000e202
S=spokane_golf
fails=0; passes=0
OUT=""; RC=0

# run_sql DB ROLE TENANT GOLFER SQL: ROLE is "owner" (the migration superuser, bypasses RLS but not triggers) or a role
# to SET LOCAL ROLE to. TENANT / GOLFER: UNSET leaves app.tenant_id / app.golfer_id never set in the session; any other
# value (including the empty string) is set with set_config(..., true). Sets OUT (stdout+stderr) and RC.
run_sql() {
  local db="$1" role="$2" t="$3" g="$4" sql="$5" script
  script="\set VERBOSITY verbose"$'\n'"BEGIN;"$'\n'
  if [ "$role" != owner ]; then script+="SET LOCAL ROLE $role;"$'\n'; fi
  if [ "$t" != UNSET ]; then script+="SELECT set_config('app.tenant_id', '$t', true) \g /dev/null"$'\n'; fi
  if [ "$g" != UNSET ]; then script+="SELECT set_config('app.golfer_id', '$g', true) \g /dev/null"$'\n'; fi
  script+="$sql;"$'\n'"COMMIT;"
  set +e
  OUT="$(printf '%s\n' "$script" | "$PSQL_BIN" -X -q -tA -v ON_ERROR_STOP=1 -h "$TMP" -p "$PORT" -U owner -d "$db" 2>&1)"
  RC=$?
  set -e
}
ok()   { echo "ok:   $1"; passes=$((passes+1)); }
bad()  { echo "FAIL: $1"; echo "$2" | sed 's/^/        /'; fails=$((fails+1)); }
# expect LABEL ROLE TENANT GOLFER SQL EXPECTED: exit 0 and exactly EXPECTED.
expect() {
  run_sql postgres "$2" "$3" "$4" "$5"
  if [ "$RC" -eq 0 ] && [ "$OUT" = "$6" ]; then ok "$1"; else bad "$1" "expected '$6' (exit 0), got exit $RC: $OUT"; fi
}
# expect_error LABEL ROLE TENANT GOLFER SQL SQLSTATE MESSAGE: non-zero exit and an "ERROR:  SQLSTATE: ..." line that
# contains MESSAGE (exact SQLSTATE, exact message text).
expect_error() {
  run_sql postgres "$2" "$3" "$4" "$5"
  if [ "$RC" -ne 0 ] && printf '%s\n' "$OUT" | grep -F "ERROR:  $6: " | grep -qF -- "$7"; then ok "$1"
  else bad "$1" "expected ERROR $6: $7 (non-zero exit), got exit $RC: $OUT"; fi
}
# setup ROLE TENANT GOLFER SQL: must succeed or the whole run aborts.
setup() {
  run_sql postgres "$1" "$2" "$3" "$4"
  if [ "$RC" -ne 0 ]; then echo "SETUP FAILED: $4"; echo "$OUT"; exit 1; fi
}
APP=spokane_golf_app
# count of rows a session can see across every golfer-owned table
ALL_GOLFER_ROWS="SELECT (SELECT count(*) FROM $S.golfer_profiles)+(SELECT count(*) FROM $S.golfer_rounds)+(SELECT count(*) FROM $S.golfer_round_players)+(SELECT count(*) FROM $S.golfer_hole_scores)+(SELECT count(*) FROM $S.nassau_matches)+(SELECT count(*) FROM $S.skins_games)+(SELECT count(*) FROM $S.tab_settlements)"
ROUND_ROWS="SELECT (SELECT count(*) FROM $S.golfer_rounds)+(SELECT count(*) FROM $S.golfer_round_players)+(SELECT count(*) FROM $S.golfer_hole_scores)+(SELECT count(*) FROM $S.nassau_matches)+(SELECT count(*) FROM $S.skins_games)+(SELECT count(*) FROM $S.tab_settlements)"
n() { echo "WITH x AS ($1 RETURNING 1) SELECT count(*) FROM x"; }   # affected-row count of a DML statement

echo "-- schema"
expect "every table ENABLE+FORCE RLS" owner UNSET UNSET "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='$S' AND c.relkind='r' AND NOT (c.relrowsecurity AND c.relforcerowsecurity)" "0"
expect "twenty-one tables (12 from 0001 + 9 from 0003)" owner UNSET UNSET "SELECT count(*) FROM pg_tables WHERE schemaname='$S'" "21"
expect "no float/real/money columns" owner UNSET UNSET "SELECT count(*) FROM information_schema.columns WHERE table_schema='$S' AND data_type IN ('real','double precision','money')" "0"
expect "cents columns are bigint" owner UNSET UNSET "SELECT count(*) FROM information_schema.columns WHERE table_schema='$S' AND column_name LIKE '%cents%' AND data_type <> 'bigint'" "0"
expect "app role is neither SUPERUSER nor BYPASSRLS" owner UNSET UNSET "SELECT rolsuper::text||','||rolbypassrls::text FROM pg_roles WHERE rolname='$APP'" "false,false"
expect "no policy uses USING (true) / WITH CHECK (true)" owner UNSET UNSET "SELECT count(*) FROM pg_policies WHERE schemaname='$S' AND (qual='true' OR with_check='true')" "0"
expect "golfer tables: no FOR ALL policies (SELECT split from writes)" owner UNSET UNSET "SELECT count(*) FROM pg_policies WHERE schemaname='$S' AND cmd='ALL' AND tablename IN ('golfer_rounds','golfer_round_players','golfer_hole_scores','nassau_matches','skins_games','tab_settlements')" "0"
expect "every SECURITY DEFINER function pins search_path=''" owner UNSET UNSET "SELECT count(*) FROM pg_proc WHERE pronamespace='$S'::regnamespace AND prosecdef AND NOT coalesce(proconfig @> ARRAY['search_path=\"\"'], false)" "0"
expect "SECURITY DEFINER helpers and guards present (0001: 4 helpers + 6 trigger functions; 0003: 9 helpers + 8 trigger functions)" owner UNSET UNSET "SELECT count(*) FROM pg_proc WHERE pronamespace='$S'::regnamespace AND prosecdef" "27"
expect "PUBLIC cannot execute any spokane_golf function" owner UNSET UNSET "SELECT count(*) FROM pg_proc WHERE pronamespace='$S'::regnamespace AND has_function_privilege('public', oid, 'EXECUTE')" "0"
expect_error "app cannot call the internal trigger helper" "$APP" "$CITY" "$GA" "SELECT $S.round_status_for_guard('$CITY','$R1')" "42501" "permission denied for function round_status_for_guard"
expect "S3 indexes: rounds(tenant,course), nassau(tenant,round), skins(tenant,round)" owner UNSET UNSET "SELECT count(*) FROM pg_indexes WHERE schemaname='$S' AND ((tablename='golfer_rounds' AND indexdef LIKE '%(tenant_id, course_id)') OR (tablename IN ('nassau_matches','skins_games') AND indexdef LIKE '%(tenant_id, round_id)'))" "3"
expect "round players UNIQUE (tenant_id, round_id, golfer_id)" owner UNSET UNSET "SELECT count(*) FROM pg_constraint WHERE conrelid='$S.golfer_round_players'::regclass AND contype='u' AND pg_get_constraintdef(oid)='UNIQUE (tenant_id, round_id, golfer_id)'" "1"
expect "tab payer/payee + score golfer are composite FKs to round players" owner UNSET UNSET "SELECT count(*) FROM pg_constraint WHERE contype='f' AND confrelid='$S.golfer_round_players'::regclass AND pg_get_constraintdef(oid) LIKE 'FOREIGN KEY (tenant_id, round_id, %) REFERENCES $S.golfer_round_players(tenant_id, round_id, golfer_id)%'" "5"

echo "-- course reference data"
expect "app: no context -> 0 courses" "$APP" "" "" "SELECT count(*) FROM $S.spokane_courses" "0"
expect "app: city tenant -> 4 courses" "$APP" "$CITY" "" "SELECT count(*) FROM $S.spokane_courses" "4"
expect "app: city tenant -> 72 hole rows" "$APP" "$CITY" "" "SELECT count(*) FROM $S.spokane_course_holes" "72"
expect "app: 23 City tee ratings" "$APP" "$CITY" "" "SELECT count(*) FROM $S.spokane_course_tees" "23"
expect "app: slugs" "$APP" "$CITY" "" "SELECT string_agg(slug, ',' ORDER BY slug) FROM $S.spokane_courses" "creek-at-qualchan,downriver,esmeralda,indian-canyon"
expect "app: city par totals" "$APP" "$CITY" "" "SELECT string_agg(slug||'='||city_par, ',' ORDER BY slug) FROM $S.spokane_courses" "creek-at-qualchan=72,downriver=71,esmeralda=70,indian-canyon=71"
expect "app: hole pars sum to City par where complete" "$APP" "$CITY" "" "SELECT string_agg(c.slug||'='||coalesce(h.sum_par::text,'incomplete'), ',' ORDER BY c.slug) FROM $S.spokane_courses c JOIN (SELECT course_id, CASE WHEN count(par)=18 THEN sum(par) END AS sum_par FROM $S.spokane_course_holes GROUP BY course_id) h ON h.course_id=c.id" "creek-at-qualchan=72,downriver=71,esmeralda=incomplete,indian-canyon=71"
expect "app: holes with USGS elevation" "$APP" "$CITY" "" "SELECT count(*) FROM $S.spokane_course_holes WHERE elevation_delta_ft IS NOT NULL" "57"
expect "app: no stroke index / scorecard yardage invented" "$APP" "$CITY" "" "SELECT (SELECT count(*) FROM $S.spokane_course_holes WHERE handicap IS NOT NULL) + (SELECT count(*) FROM $S.spokane_course_hole_yardages)" "0"
expect "app: other tenant -> 0 courses" "$APP" "$OTHER" "" "SELECT count(*) FROM $S.spokane_courses" "0"
expect_error "app: cannot write course data" "$APP" "$CITY" "" "INSERT INTO $S.spokane_courses (tenant_id, slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url, osm_element_type, osm_element_id, retrieved_on) VALUES ('$CITY','downriver','x','x',70,6000,'x','x','https://my.spokanecity.org/golf/x/','way',1,'2026-12-12')" "42501" "permission denied for table spokane_courses"
expect_error "allowlist CHECK rejects a fifth course" owner "$CITY" UNSET "INSERT INTO $S.spokane_courses (tenant_id, slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url, osm_element_type, osm_element_id, retrieved_on) VALUES ('$CITY','manito','x','x',70,6000,'x','x','https://my.spokanecity.org/golf/x/','way',1,'2026-12-12')" "23514" "violates check constraint \"spokane_courses_slug_check\""

echo "-- golfer flows"
for g in "$GA:sub-a:Golfer A" "$GB:sub-b:Golfer B" "$GC:sub-c:Golfer C"; do
  IFS=: read -r gid sub name <<<"$g"
  setup "$APP" "$CITY" "$gid" "INSERT INTO $S.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ('$gid','$CITY','$sub','$name')"
done
expect_error "golfer cannot create someone else's profile" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_profiles (tenant_id, auth_subject, display_name) VALUES ('$CITY','sub-x','X')" "42501" "new row violates row-level security policy for table \"golfer_profiles\""
expect_error "round cannot be created already final" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_rounds (id, tenant_id, course_id, owner_golfer_id, played_on, status, finalized_at) SELECT '$R2', '$CITY', id, '$GA', '2026-12-12', 'final', now() FROM $S.spokane_courses WHERE slug='downriver'" "42501" "new row violates row-level security policy for table \"golfer_rounds\""
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_rounds (id, tenant_id, course_id, owner_golfer_id, played_on) SELECT '$R1', '$CITY', id, '$GA', '2026-12-12' FROM $S.spokane_courses WHERE slug='indian-canyon'"
expect "owner sees own round" "$APP" "$CITY" "$GA" "SELECT count(*) FROM $S.golfer_rounds" "1"
expect "other golfer cannot see it yet" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.golfer_rounds" "0"
expect "S1-1 owner adds players A and B" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R1','$GA','$GA'), ('$CITY','$R1','$GB','$GA')")" "2"
expect "added player sees the round" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.golfer_rounds" "1"
expect "added player sees both players of the round" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.golfer_round_players WHERE round_id='$R1'" "2"

echo "-- S1-1 / attack a: uninvited same-tenant self-enrollment"
expect_error "attack a: C self-enrolls (added_by = C) -> rejected" "$APP" "$CITY" "$GC" "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R1','$GC','$GC')" "42501" "new row violates row-level security policy for table \"golfer_round_players\""
expect_error "attack a: C self-enrolls spoofing added_by = owner -> rejected" "$APP" "$CITY" "$GC" "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R1','$GC','$GA')" "42501" "new row violates row-level security policy for table \"golfer_round_players\""
expect_error "attack a: invited player B (not owner) cannot add C" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R1','$GC','$GB')" "42501" "new row violates row-level security policy for table \"golfer_round_players\""
expect "attack a: B (not owner) cannot remove A -> 0 rows" "$APP" "$CITY" "$GB" "$(n "DELETE FROM $S.golfer_round_players WHERE round_id='$R1' AND golfer_id='$GA'")" "0"
expect "attack a: B (not owner) cannot change own course handicap -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.golfer_round_players SET course_handicap=30 WHERE round_id='$R1' AND golfer_id='$GB'")" "0"
expect "players unchanged after attacks" owner UNSET UNSET "SELECT string_agg(golfer_id::text||':'||course_handicap, ',' ORDER BY golfer_id) FROM $S.golfer_round_players WHERE round_id='$R1'" "$GA:0,$GB:0"

echo "-- S1-2 / attack b: scores"
expect "B enters own score" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GB',1,5,'$GB') RETURNING strokes" "5"
expect "A enters own score" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GA',1,4,'$GA') RETURNING strokes" "4"
expect "B reads both scores of the round" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.golfer_hole_scores WHERE round_id='$R1'" "2"
expect_error "attack b: B inserts a score for A -> rejected" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GA',2,9,'$GB')" "42501" "new row violates row-level security policy for table \"golfer_hole_scores\""
expect_error "attack b: B spoofs entered_by = A -> rejected" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GB',2,4,'$GA')" "42501" "new row violates row-level security policy for table \"golfer_hole_scores\""
expect "attack b: B overwrites A's score -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.golfer_hole_scores SET strokes=12, entered_by_golfer_id='$GB' WHERE round_id='$R1' AND golfer_id='$GA'")" "0"
expect "attack b: B deletes A's score -> 0 rows" "$APP" "$CITY" "$GB" "$(n "DELETE FROM $S.golfer_hole_scores WHERE round_id='$R1' AND golfer_id='$GA'")" "0"
expect "attack b: A's score untouched" owner UNSET UNSET "SELECT strokes||':'||entered_by_golfer_id FROM $S.golfer_hole_scores WHERE round_id='$R1' AND golfer_id='$GA' AND hole_number=1" "4:$GA"
expect_error "attack b: C (uninvited) inserts own score on the round -> rejected" "$APP" "$CITY" "$GC" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GC',1,3,'$GC')" "42501" "new row violates row-level security policy for table \"golfer_hole_scores\""
expect "owner A may correct B's score (entered_by = A)" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.golfer_hole_scores SET strokes=6, entered_by_golfer_id='$GA' WHERE round_id='$R1' AND golfer_id='$GB' AND hole_number=1")" "1"
expect_error "score entered_by must be a real golfer profile (FK)" owner UNSET UNSET "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GB',3,4,'$GHOST')" "23503" "violates foreign key constraint \"golfer_hole_scores_tenant_id_entered_by_golfer_id_fkey\""

echo "-- S2-4 / attack e: participants must be round players"
expect_error "attack e: Nassau side with uninvited C -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R1','$GA',ARRAY['$GA']::uuid[],ARRAY['$GC']::uuid[],500)" "23503" "Nassau side golfer $GC is not a player in round $R1"
expect_error "attack e: Nassau side with unknown UUID -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R1','$GA',ARRAY['$GHOST']::uuid[],ARRAY['$GB']::uuid[],500)" "23503" "Nassau side golfer $GHOST is not a player in round $R1"
expect_error "attack e: same golfer on both Nassau sides -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R1','$GA',ARRAY['$GA']::uuid[],ARRAY['$GA']::uuid[],500)" "23514" "a golfer can appear only once across both Nassau sides"
expect_error "attack e: NULL in a Nassau side -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R1','$GA',ARRAY['$GA',NULL]::uuid[],ARRAY['$GB']::uuid[],500)" "23514" "Nassau sides cannot contain NULL golfers"
expect_error "attack e: Nassau created by uninvited C -> rejected" "$APP" "$CITY" "$GC" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R1','$GC',ARRAY['$GA']::uuid[],ARRAY['$GB']::uuid[],500)" "42501" "new row violates row-level security policy for table \"nassau_matches\""
expect_error "attack e: tab line with non-player payer C -> rejected (FK)" "$APP" "$CITY" "$GB" "INSERT INTO $S.tab_settlements (tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$CITY','$R1','$GC','$GB',1000,'other')" "23503" "violates foreign key constraint \"tab_settlements_tenant_id_round_id_payer_golfer_id_fkey\""
expect_error "attack e: tab line with non-player payee C -> rejected (FK)" "$APP" "$CITY" "$GB" "INSERT INTO $S.tab_settlements (tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$CITY','$R1','$GB','$GC',1000,'other')" "23503" "violates foreign key constraint \"tab_settlements_tenant_id_round_id_payee_golfer_id_fkey\""
expect "A creates Nassau A vs B" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.nassau_matches (id, tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$N1','$CITY','$R1','$GA',ARRAY['$GA']::uuid[],ARRAY['$GB']::uuid[],500)")" "1"
expect_error "attack e: re-sides Nassau with uninvited C -> rejected" "$APP" "$CITY" "$GA" "UPDATE $S.nassau_matches SET side_b_golfer_ids=ARRAY['$GC']::uuid[] WHERE id='$N1'" "23503" "Nassau side golfer $GC is not a player in round $R1"
expect_error "owner cannot remove a player who is on a Nassau side" "$APP" "$CITY" "$GA" "DELETE FROM $S.golfer_round_players WHERE round_id='$R1' AND golfer_id='$GB'" "23503" "is on a Nassau side in this round"
expect "A creates Skins" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.skins_games (id, tenant_id, round_id, created_by_golfer_id, skin_value_cents) VALUES ('$S1','$CITY','$R1','$GA',200)")" "1"
expect "attack a: uninvited C sees no round, players, scores, games or tab" "$APP" "$CITY" "$GC" "$ROUND_ROWS" "0"

echo "-- S1-3 / attack d: finalized games"
expect "B (not creator) cannot finalize or edit A's Nassau -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.nassau_matches SET stake_cents=0 WHERE id='$N1'")" "0"
expect "A finalizes Nassau" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.nassau_matches SET status='final' WHERE id='$N1'")" "1"
expect "attack d: A edits finalized Nassau stake -> 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.nassau_matches SET stake_cents=100000 WHERE id='$N1'")" "0"
expect "attack d: A re-opens finalized Nassau -> 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.nassau_matches SET status='open' WHERE id='$N1'")" "0"
expect "attack d: A deletes finalized Nassau -> 0 rows" "$APP" "$CITY" "$GA" "$(n "DELETE FROM $S.nassau_matches WHERE id='$N1'")" "0"
expect_error "attack d: RLS-bypassing session updates finalized Nassau -> trigger" owner UNSET UNSET "UPDATE $S.nassau_matches SET status='open' WHERE id='$N1'" "55000" "cannot modify or delete finalized game"
expect_error "attack d: RLS-bypassing session deletes finalized Nassau -> trigger" owner UNSET UNSET "DELETE FROM $S.nassau_matches WHERE id='$N1'" "55000" "cannot modify or delete finalized game"
expect "attack d: finalized Nassau intact" owner UNSET UNSET "SELECT status||':'||stake_cents FROM $S.nassau_matches WHERE id='$N1'" "final:500"
expect "A finalizes Skins" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.skins_games SET status='final' WHERE id='$S1'")" "1"
expect "attack d: A edits finalized Skins -> 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.skins_games SET skin_value_cents=9999, status='open' WHERE id='$S1'")" "0"
expect "attack d: A deletes finalized Skins -> 0 rows" "$APP" "$CITY" "$GA" "$(n "DELETE FROM $S.skins_games WHERE id='$S1'")" "0"
expect_error "attack d: RLS-bypassing session updates finalized Skins -> trigger" owner UNSET UNSET "UPDATE $S.skins_games SET skin_value_cents=1 WHERE id='$S1'" "55000" "cannot modify or delete finalized game"
expect_error "attack d: RLS-bypassing session deletes finalized Skins -> trigger" owner UNSET UNSET "DELETE FROM $S.skins_games WHERE id='$S1'" "55000" "cannot modify or delete finalized game"
expect "attack d: finalized Skins intact" owner UNSET UNSET "SELECT status||':'||skin_value_cents FROM $S.skins_games WHERE id='$S1'" "final:200"

echo "-- S1-3 / attack d: settled tab"
expect "tab line in integer cents" "$APP" "$CITY" "$GB" "INSERT INTO $S.tab_settlements (id, tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$T1','$CITY','$R1','$GB','$GA',1500,'nassau') RETURNING amount_cents" "1500"
expect_error "unsettled line: amount cannot be rewritten" "$APP" "$CITY" "$GB" "UPDATE $S.tab_settlements SET amount_cents=1 WHERE id='$T1'" "55000" "tab line amount, parties and round cannot change"
expect "C (not a party) cannot settle the line -> 0 rows" "$APP" "$CITY" "$GC" "$(n "UPDATE $S.tab_settlements SET settled_at=now() WHERE id='$T1'")" "0"
expect "payee A settles the line" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.tab_settlements SET settled_at=now(), note='paid at the 19th' WHERE id='$T1'")" "1"
expect "attack d: payer B un-settles -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.tab_settlements SET settled_at=NULL WHERE id='$T1'")" "0"
expect "attack d: B edits settled note -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.tab_settlements SET note='never paid' WHERE id='$T1'")" "0"
expect "attack d: A deletes settled line -> 0 rows" "$APP" "$CITY" "$GA" "$(n "DELETE FROM $S.tab_settlements WHERE id='$T1'")" "0"
expect_error "attack d: RLS-bypassing session un-settles -> trigger" owner UNSET UNSET "UPDATE $S.tab_settlements SET settled_at=NULL WHERE id='$T1'" "55000" "cannot modify or delete settled tab"
expect_error "attack d: RLS-bypassing session deletes settled line -> trigger" owner UNSET UNSET "DELETE FROM $S.tab_settlements WHERE id='$T1'" "55000" "cannot modify or delete settled tab"
expect "attack d: settled line intact" owner UNSET UNSET "SELECT amount_cents||':'||(settled_at IS NOT NULL)||':'||note FROM $S.tab_settlements WHERE id='$T1'" "1500:true:paid at the 19th"

echo "-- S1-2 / attack c: finalized round"
expect "B (not owner) cannot finalize the round -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.golfer_rounds SET status='final' WHERE id='$R1'")" "0"
expect "owner A finalizes the round (finalized_at stamped)" "$APP" "$CITY" "$GA" "WITH x AS (UPDATE $S.golfer_rounds SET status='final' WHERE id='$R1' RETURNING finalized_at IS NOT NULL AS f) SELECT count(*)||':'||bool_and(f) FROM x" "1:true"
expect_error "attack c: owner inserts a score on the final round -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GA',2,3,'$GA')" "55000" "cannot modify scores on a finalized round"
expect_error "attack c: player inserts own score on the final round -> rejected" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R1','$GB',2,3,'$GB')" "55000" "cannot modify scores on a finalized round"
expect "attack c: owner updates a score -> 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.golfer_hole_scores SET strokes=1, entered_by_golfer_id='$GA' WHERE round_id='$R1'")" "0"
expect "attack c: player updates own score -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.golfer_hole_scores SET strokes=1, entered_by_golfer_id='$GB' WHERE round_id='$R1' AND golfer_id='$GB'")" "0"
expect "attack c: owner deletes scores -> 0 rows" "$APP" "$CITY" "$GA" "$(n "DELETE FROM $S.golfer_hole_scores WHERE round_id='$R1'")" "0"
expect "attack c: player deletes own score -> 0 rows" "$APP" "$CITY" "$GB" "$(n "DELETE FROM $S.golfer_hole_scores WHERE round_id='$R1' AND golfer_id='$GB'")" "0"
expect_error "attack c: RLS-bypassing session updates a score -> trigger" owner UNSET UNSET "UPDATE $S.golfer_hole_scores SET strokes=1 WHERE round_id='$R1'" "55000" "cannot modify scores on a finalized round"
expect_error "attack c: RLS-bypassing session deletes a score -> trigger" owner UNSET UNSET "DELETE FROM $S.golfer_hole_scores WHERE round_id='$R1'" "55000" "cannot modify scores on a finalized round"
expect "attack c: final scores intact" owner UNSET UNSET "SELECT string_agg(golfer_id::text||'='||strokes, ',' ORDER BY golfer_id) FROM $S.golfer_hole_scores WHERE round_id='$R1'" "$GA=4,$GB=6"
expect_error "attack c: owner adds a player to the final round -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R1','$GC','$GA')" "55000" "cannot change players on a finalized round"
expect_error "attack c: owner creates a game on the final round -> rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.skins_games (tenant_id, round_id, created_by_golfer_id, skin_value_cents) VALUES ('$CITY','$R1','$GA',100)" "55000" "cannot create, modify or delete games on a finalized round"
expect "attack c: owner re-opens the final round -> 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.golfer_rounds SET status='open', finalized_at=NULL WHERE id='$R1'")" "0"
expect "attack c: owner deletes the final round -> 0 rows" "$APP" "$CITY" "$GA" "$(n "DELETE FROM $S.golfer_rounds WHERE id='$R1'")" "0"
expect_error "attack c: RLS-bypassing session re-opens the final round -> trigger" owner UNSET UNSET "UPDATE $S.golfer_rounds SET status='open', finalized_at=NULL WHERE id='$R1'" "55000" "cannot modify or delete finalized round"
expect_error "attack c: RLS-bypassing session deletes the final round -> trigger" owner UNSET UNSET "DELETE FROM $S.golfer_rounds WHERE id='$R1'" "55000" "cannot modify or delete finalized round"
expect "tab lines can still be entered after the round is final" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.tab_settlements (id, tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$T2','$CITY','$R1','$GA','$GB',200,'skins')")" "1"

echo "-- open rounds still delete cleanly (cascade through the guards)"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_rounds (id, tenant_id, course_id, owner_golfer_id, played_on) SELECT '$R2', '$CITY', id, '$GA', '2026-12-13' FROM $S.spokane_courses WHERE slug='downriver'"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R2','$GA','$GA'), ('$CITY','$R2','$GB','$GA')"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R2','$GA',1,4,'$GA')"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R2','$GA',ARRAY['$GA']::uuid[],ARRAY['$GB']::uuid[],100)"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.tab_settlements (tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$CITY','$R2','$GA','$GB',100,'nassau')"
expect "owner deletes an open round with players, scores, open game and unsettled tab" "$APP" "$CITY" "$GA" "$(n "DELETE FROM $S.golfer_rounds WHERE id='$R2'")" "1"
expect "cascade left nothing behind for the deleted round" owner UNSET UNSET "SELECT (SELECT count(*) FROM $S.golfer_round_players WHERE round_id='$R2')+(SELECT count(*) FROM $S.golfer_hole_scores WHERE round_id='$R2')+(SELECT count(*) FROM $S.nassau_matches WHERE round_id='$R2')+(SELECT count(*) FROM $S.tab_settlements WHERE round_id='$R2')" "0"

echo "-- tenant isolation and attack f: session context"
expect "golfer in another tenant sees nothing" "$APP" "$OTHER" "$GA" "$ALL_GOLFER_ROWS" "0"
for ctx in "UNSET|$GA|tenant unset" "|$GA|tenant empty" "$CITY|UNSET|golfer unset" "$CITY||golfer empty"; do
  IFS='|' read -r ct cg label <<<"$ctx"
  expect "attack f ($label): every golfer table returns 0 rows" "$APP" "$ct" "$cg" "$ALL_GOLFER_ROWS" "0"
  expect_error "attack f ($label): round insert rejected" "$APP" "$ct" "$cg" "INSERT INTO $S.golfer_rounds (tenant_id, course_id, owner_golfer_id, played_on) VALUES ('$CITY', '$R1', '$GA', '2026-12-14')" "42501" "new row violates row-level security policy for table \"golfer_rounds\""
  expect_error "attack f ($label): tab insert rejected" "$APP" "$ct" "$cg" "INSERT INTO $S.tab_settlements (tenant_id, round_id, payer_golfer_id, payee_golfer_id, amount_cents, source_game) VALUES ('$CITY','$R1','$GA','$GB',100,'other')" "42501" "new row violates row-level security policy for table \"tab_settlements\""
  expect "attack f ($label): updates and deletes reach 0 rows" "$APP" "$ct" "$cg" "WITH u AS (UPDATE $S.tab_settlements SET note='x' WHERE settled_at IS NULL RETURNING 1), d AS (DELETE FROM $S.golfer_round_players RETURNING 1), p AS (UPDATE $S.golfer_profiles SET display_name='x' RETURNING 1) SELECT (SELECT count(*) FROM u)+(SELECT count(*) FROM d)+(SELECT count(*) FROM p)" "0"
done

echo "-- 0003: schema shape (accounts, sessions, bag, outings)"
NEW_TABLES="'golfer_bag_clubs','golfer_accounts','golfer_sessions','outings','outing_players','outing_hole_scores','outing_games','outing_settlement_snapshots','outing_settlement_lines'"
OUTING_TABLES="'outings','outing_players','outing_hole_scores','outing_games','outing_settlement_snapshots','outing_settlement_lines'"
expect "0003 tables: all nine exist, each ENABLE+FORCE RLS" owner UNSET UNSET "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='$S' AND c.relname IN ($NEW_TABLES) AND c.relrowsecurity AND c.relforcerowsecurity" "9"
expect "0003 tables: every one has tenant_id uuid NOT NULL" owner UNSET UNSET "SELECT count(*) FROM information_schema.columns WHERE table_schema='$S' AND table_name IN ($NEW_TABLES) AND column_name='tenant_id' AND data_type='uuid' AND is_nullable='NO'" "9"
expect "0003 tables: every one has an index that leads with tenant_id" owner UNSET UNSET "SELECT count(DISTINCT t.relname) FROM pg_index i JOIN pg_class t ON t.oid=i.indrelid JOIN pg_attribute a ON a.attrelid=t.oid AND a.attnum=i.indkey[0] WHERE t.relnamespace='$S'::regnamespace AND t.relname IN ($NEW_TABLES) AND a.attname='tenant_id'" "9"
expect "0003 tables: no FOR ALL policies (policies are split by command)" owner UNSET UNSET "SELECT count(*) FROM pg_policies WHERE schemaname='$S' AND cmd='ALL' AND tablename IN ($NEW_TABLES)" "0"
expect "0003 outing tables: exactly SELECT, INSERT, UPDATE and DELETE policies each" owner UNSET UNSET "SELECT count(*) FROM (SELECT tablename FROM pg_policies WHERE schemaname='$S' AND tablename IN ($OUTING_TABLES) GROUP BY tablename HAVING count(DISTINCT cmd)=4 AND count(*)=4) x" "6"
expect "0003 tables: every foreign key is a composite (tenant_id, ...) key" owner UNSET UNSET "SELECT count(*) FROM pg_constraint WHERE contype='f' AND conrelid IN (SELECT oid FROM pg_class WHERE relnamespace='$S'::regnamespace AND relname IN ($NEW_TABLES)) AND pg_get_constraintdef(oid) NOT LIKE 'FOREIGN KEY (tenant_id, %'" "0"
expect "0003: stake_cents and net_cents are bigint" owner UNSET UNSET "SELECT string_agg(table_name||'.'||column_name||'='||data_type, ',' ORDER BY table_name) FROM information_schema.columns WHERE table_schema='$S' AND column_name IN ('stake_cents','net_cents') AND table_name LIKE 'outing%'" "outing_games.stake_cents=bigint,outing_settlement_lines.net_cents=bigint"
expect "0003: app role cannot read password_hash or token_hash (column grants)" owner UNSET UNSET "SELECT has_column_privilege('$APP','$S.golfer_accounts','password_hash','SELECT')::text||','||has_column_privilege('$APP','$S.golfer_sessions','token_hash','SELECT')::text||','||has_column_privilege('$APP','$S.golfer_profiles','course_pass_number','SELECT')::text" "false,false,false"
expect "0003: app has no DELETE on outings, players, scores, games, snapshots, lines, accounts, sessions" owner UNSET UNSET "SELECT count(*) FROM information_schema.role_table_grants WHERE table_schema='$S' AND grantee='$APP' AND privilege_type='DELETE' AND table_name IN ('outings','outing_players','outing_hole_scores','outing_games','outing_settlement_snapshots','outing_settlement_lines','golfer_accounts','golfer_sessions')" "0"
expect_error "app cannot call the internal outing guard helper" "$APP" "$CITY" "$GA" "SELECT $S.outing_status_for_guard('$CITY','$CITY')" "42501" "permission denied for function outing_status_for_guard"
expect "app may call exactly the 0003 policy and auth helpers" owner UNSET UNSET "SELECT string_agg(proname, ',' ORDER BY proname) FROM pg_proc WHERE pronamespace='$S'::regnamespace AND has_function_privilege('$APP', oid, 'EXECUTE') AND proname NOT IN ('app_tenant_id','app_golfer_id','is_round_owner','is_round_participant','is_round_open')" "auth_account_for_login,auth_resolve_session,can_read_snapshot,is_outing_creator,is_outing_open,is_outing_player,is_snapshot_author,outing_id_for_code"

echo "-- 0003: CTO follow-ups (a) FOR SHARE round lock, (b) Nassau sides trigger AFTER"
expect "(a) round_status_for_guard is VOLATILE plpgsql SECURITY DEFINER, search_path pinned, takes FOR SHARE" owner UNSET UNSET "SELECT (provolatile='v' AND prosecdef AND lanname='plpgsql' AND proconfig @> ARRAY['search_path=\"\"'] AND prosrc LIKE '%FOR SHARE%')::text FROM pg_proc p JOIN pg_language l ON l.oid=p.prolang WHERE p.oid='$S.round_status_for_guard(uuid,uuid)'::regprocedure" "true"
expect "(a) outing_status_for_guard is VOLATILE plpgsql SECURITY DEFINER, search_path pinned, FOR SHARE and FOR NO KEY UPDATE" owner UNSET UNSET "SELECT (provolatile='v' AND prosecdef AND lanname='plpgsql' AND proconfig @> ARRAY['search_path=\"\"'] AND prosrc LIKE '%FOR SHARE%' AND prosrc LIKE '%FOR NO KEY UPDATE%')::text FROM pg_proc p JOIN pg_language l ON l.oid=p.prolang WHERE p.oid='$S.outing_status_for_guard(uuid,uuid,boolean)'::regprocedure" "true"
expect "(a) no PUBLIC or app EXECUTE on either guard helper" owner UNSET UNSET "SELECT count(*) FROM pg_proc WHERE proname IN ('round_status_for_guard','outing_status_for_guard') AND pronamespace='$S'::regnamespace AND (has_function_privilege('public', oid, 'EXECUTE') OR has_function_privilege('$APP', oid, 'EXECUTE'))" "0"
expect "(b) Nassau sides trigger is AFTER INSERT OR UPDATE (not BEFORE)" owner UNSET UNSET "SELECT count(*) FROM pg_trigger WHERE tgrelid='$S.nassau_matches'::regclass AND tgname='nassau_matches_sides_guard' AND pg_get_triggerdef(oid) LIKE '%AFTER INSERT OR UPDATE ON%' AND pg_get_triggerdef(oid) NOT LIKE '%BEFORE%'" "1"
R3=00000000-0000-4000-8000-00000000f003
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_rounds (id, tenant_id, course_id, owner_golfer_id, played_on) SELECT '$R3', '$CITY', id, '$GA', '2026-12-13' FROM $S.spokane_courses WHERE slug='downriver'"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_round_players (tenant_id, round_id, golfer_id, added_by_golfer_id) VALUES ('$CITY','$R3','$GA','$GA'), ('$CITY','$R3','$GB','$GA')"
expect_error "(b) uninvited C creating a Nassau with a ghost golfer gets the RLS error, not the sides error" "$APP" "$CITY" "$GC" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R3','$GC',ARRAY['$GHOST']::uuid[],ARRAY['$GC']::uuid[],100)" "42501" "new row violates row-level security policy for table \"nassau_matches\""
expect_error "(b) the round owner with a ghost golfer still gets the sides error" "$APP" "$CITY" "$GA" "INSERT INTO $S.nassau_matches (tenant_id, round_id, created_by_golfer_id, side_a_golfer_ids, side_b_golfer_ids, stake_cents) VALUES ('$CITY','$R3','$GA',ARRAY['$GHOST']::uuid[],ARRAY['$GB']::uuid[],100)" "23503" "Nassau side golfer $GHOST is not a player in round $R3"

# race LABEL FINALIZE_SQL ATTACK_SQL GOLFER SQLSTATE MESSAGE: one session finalizes (uncommitted for ~4 s) while a second
# session writes. The write must block on the FOR SHARE lock, then see the final status and fail with the guard error.
race() {
  local label="$1" fin="$2" atk="$3" g="$4" code="$5" msg="$6" pid t0 t1
  printf '%s\n' "BEGIN;" "$fin;" "SELECT pg_sleep(4);" "COMMIT;" | "$PSQL_BIN" -X -q -tA -v ON_ERROR_STOP=1 -h "$TMP" -p "$PORT" -U owner -d postgres >"$TMP/race.out" 2>&1 &
  pid=$!
  sleep 1.5
  t0=$(date +%s%N)
  run_sql postgres "$APP" "$CITY" "$g" "$atk"
  t1=$(date +%s%N)
  wait "$pid" || { bad "$label" "finalizing session failed: $(cat "$TMP/race.out")"; return; }
  if [ "$RC" -ne 0 ] && printf '%s\n' "$OUT" | grep -F "ERROR:  $code: " | grep -qF -- "$msg" && [ $(( (t1 - t0) / 1000000 )) -ge 1000 ]; then ok "$label"
  else bad "$label" "expected the write to block >= 1 s then fail with $code: $msg; got exit $RC after $(( (t1 - t0) / 1000000 )) ms: $OUT"; fi
}
race "(a) race: score written while the round is being finalized blocks, then is rejected" "UPDATE $S.golfer_rounds SET status='final' WHERE id='$R3'" "INSERT INTO $S.golfer_hole_scores (tenant_id, round_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$R3','$GB',1,4,'$GB')" "$GB" "55000" "cannot modify scores on a finalized round"
expect "(a) race: no score slipped onto the finalized round" owner UNSET UNSET "SELECT count(*) FROM $S.golfer_hole_scores WHERE round_id='$R3'" "0"

echo "-- 0003: profile columns and bag"
expect_error "profile: home_course_slug rejects a non-Spokane course" "$APP" "$CITY" "$GA" "UPDATE $S.golfer_profiles SET home_course_slug='manito' WHERE id='$GA'" "23514" "violates check constraint \"golfer_profiles_home_course_slug_check\""
expect_error "profile: handicap_band rejects an unknown band" "$APP" "$CITY" "$GA" "UPDATE $S.golfer_profiles SET handicap_band='scratch' WHERE id='$GA'" "23514" "violates check constraint \"golfer_profiles_handicap_band_check\""
expect "profile: owner updates own home course and band" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.golfer_profiles SET home_course_slug='indian-canyon', handicap_band='sixToTen', updated_at=now() WHERE id='$GA'")" "1"
expect "profile: another golfer cannot update it -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.golfer_profiles SET home_course_slug='downriver' WHERE id='$GA'")" "0"
expect_error "profile: app cannot read the legacy course_pass_number column" "$APP" "$CITY" "$GA" "SELECT course_pass_number FROM $S.golfer_profiles" "42501" "permission denied for table golfer_profiles"
expect_error "profile: app cannot rewrite auth_subject" "$APP" "$CITY" "$GA" "UPDATE $S.golfer_profiles SET auth_subject='x' WHERE id='$GA'" "42501" "permission denied for table golfer_profiles"
expect "bag: A saves a bag (putter has no carry)" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.golfer_bag_clubs (tenant_id, golfer_id, club, carry_yards, is_estimate, sort_order) VALUES ('$CITY','$GA','driver',250,false,0), ('$CITY','$GA','iron7',150,true,1), ('$CITY','$GA','putter',NULL,false,2)")" "3"
expect "bag: B sees none of A's clubs" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.golfer_bag_clubs" "0"
expect_error "bag: B cannot write into A's bag" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_bag_clubs (tenant_id, golfer_id, club, carry_yards, sort_order) VALUES ('$CITY','$GA','iron8',140,3)" "42501" "new row violates row-level security policy for table \"golfer_bag_clubs\""
expect "bag: B cannot change or delete A's clubs -> 0 rows" "$APP" "$CITY" "$GB" "WITH u AS (UPDATE $S.golfer_bag_clubs SET carry_yards=1 RETURNING 1), d AS (DELETE FROM $S.golfer_bag_clubs RETURNING 1) SELECT (SELECT count(*) FROM u)+(SELECT count(*) FROM d)" "0"
expect_error "bag: carry above 400 yards rejected" "$APP" "$CITY" "$GA" "UPDATE $S.golfer_bag_clubs SET carry_yards=401 WHERE club='driver'" "23514" "violates check constraint \"golfer_bag_clubs_carry_yards_check\""
expect_error "bag: unknown club rejected" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_bag_clubs (tenant_id, golfer_id, club, carry_yards, sort_order) VALUES ('$CITY','$GA','banana',100,4)" "23514" "violates check constraint \"golfer_bag_clubs_club_check\""

echo "-- 0003: accounts and sessions"
HASH_OK="scrypt\$16384\$8\$1\$c2FsdHNhbHRzYWx0\$aGFzaA"
SA="decode(repeat('ab',32),'hex')"; SB="decode(repeat('cd',32),'hex')"; SX="decode(repeat('ef',32),'hex')"
expect "account: A registers (email, pass ID, scrypt hash)" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, course_pass_number, password_hash) VALUES ('$CITY','$GA','a@example.org','PASS-1','$HASH_OK')")" "1"
expect "account: B registers" "$APP" "$CITY" "$GB" "$(n "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, password_hash) VALUES ('$CITY','$GB','b@example.org','$HASH_OK')")" "1"
expect_error "account: cannot be created for someone else" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, password_hash) VALUES ('$CITY','$GC','c@example.org','$HASH_OK')" "42501" "new row violates row-level security policy for table \"golfer_accounts\""
expect_error "account: email is unique within a tenant" owner UNSET UNSET "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, password_hash) VALUES ('$CITY','$GC','a@example.org','$HASH_OK')" "23505" "duplicate key value violates unique constraint \"golfer_accounts_tenant_id_email_key\""
expect_error "account: email must be lower-case" owner UNSET UNSET "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, password_hash) VALUES ('$CITY','$GC','C@Example.org','$HASH_OK')" "23514" "violates check constraint \"golfer_accounts_email_check\""
expect_error "account: password_hash must start with scrypt\$" owner UNSET UNSET "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, password_hash) VALUES ('$CITY','$GC','c@example.org','plaintext')" "23514" "violates check constraint \"golfer_accounts_password_hash_check\""
expect "account: a golfer sees only their own account row" "$APP" "$CITY" "$GB" "SELECT count(*)||':'||min(email) FROM $S.golfer_accounts" "1:b@example.org"
expect_error "account: app cannot select password_hash" "$APP" "$CITY" "$GA" "SELECT password_hash FROM $S.golfer_accounts" "42501" "permission denied for table golfer_accounts"
expect "login lookup: finds A by email, any case, inside the tenant" "$APP" "$CITY" "" "SELECT count(*)||':'||bool_and(password_hash LIKE 'scrypt\$%') FROM $S.auth_account_for_login('$CITY', ' A@Example.ORG ')" "1:true"
expect "login lookup: unknown email -> nothing" "$APP" "$CITY" "" "SELECT count(*) FROM $S.auth_account_for_login('$CITY', 'nobody@example.org')" "0"
expect "login lookup: another tenant's context cannot ask about this tenant" "$APP" "$OTHER" "" "SELECT count(*) FROM $S.auth_account_for_login('$CITY', 'a@example.org')" "0"
expect "login lookup: no tenant context -> nothing" "$APP" UNSET UNSET "SELECT count(*) FROM $S.auth_account_for_login('$CITY', 'a@example.org')" "0"
expect "session: A signs in (token_hash is a 32-byte SHA-256)" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.golfer_sessions (tenant_id, golfer_id, token_hash, expires_at) VALUES ('$CITY','$GA',$SA, now() + interval '30 days')")" "1"
expect_error "session: token_hash must be exactly 32 bytes" "$APP" "$CITY" "$GA" "INSERT INTO $S.golfer_sessions (tenant_id, golfer_id, token_hash, expires_at) VALUES ('$CITY','$GA',decode('abcd','hex'), now() + interval '30 days')" "23514" "violates check constraint \"golfer_sessions_token_hash_check\""
expect_error "session: B cannot create one for A" "$APP" "$CITY" "$GB" "INSERT INTO $S.golfer_sessions (tenant_id, golfer_id, token_hash, expires_at) VALUES ('$CITY','$GA',$SX, now() + interval '30 days')" "42501" "new row violates row-level security policy for table \"golfer_sessions\""
expect "session: a valid token resolves to tenant and golfer (tenant context, no golfer)" "$APP" "$CITY" "" "SELECT tenant_id||':'||golfer_id FROM $S.auth_resolve_session('$CITY', $SA)" "$CITY:$GA"
expect "session: an unknown token resolves to nothing" "$APP" "$CITY" "" "SELECT count(*) FROM $S.auth_resolve_session('$CITY', $SX)" "0"
setup owner UNSET UNSET "INSERT INTO $S.golfer_sessions (tenant_id, golfer_id, token_hash, created_at, expires_at) VALUES ('$CITY','$GB',$SB, now() - interval '2 days', now() - interval '1 day')"
expect "session: an expired token resolves to nothing" "$APP" "$CITY" "" "SELECT count(*) FROM $S.auth_resolve_session('$CITY', $SB)" "0"
expect "session: B sees no sessions of A" "$APP" "$CITY" "$GB" "SELECT count(*) FILTER (WHERE golfer_id='$GA') FROM $S.golfer_sessions" "0"
expect "session: B cannot revoke A's session -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.golfer_sessions SET revoked_at=now() WHERE golfer_id='$GA'")" "0"
expect_error "session: app cannot select token_hash" "$APP" "$CITY" "$GA" "SELECT token_hash FROM $S.golfer_sessions" "42501" "permission denied for table golfer_sessions"
expect "session: A logs out (revokes own session)" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.golfer_sessions SET revoked_at=now() WHERE golfer_id='$GA'")" "1"
expect "session: a revoked token resolves to nothing" "$APP" "$CITY" "" "SELECT count(*) FROM $S.auth_resolve_session('$CITY', $SA)" "0"
expect_error "session: a revoked session cannot be un-revoked (even bypassing RLS)" owner UNSET UNSET "UPDATE $S.golfer_sessions SET revoked_at=NULL WHERE golfer_id='$GA'" "55000" "a revoked session cannot be changed"
expect_error "session: expiry cannot be extended" "$APP" "$CITY" "$GB" "UPDATE $S.golfer_sessions SET expires_at=now() + interval '1 year' WHERE golfer_id='$GB'" "42501" "permission denied for table golfer_sessions"

echo "-- 0003: outings, outing codes, self-join"
GE=00000000-0000-4000-8000-0000000000e5   # same tenant, never joins
GF=00000000-0000-4000-8000-0000000000f6   # tenant B golfer
O1=00000000-0000-4000-8000-00000000b001; O2=00000000-0000-4000-8000-00000000b002
O3=00000000-0000-4000-8000-00000000b003; O4=00000000-0000-4000-8000-00000000b004
setup "$APP" "$CITY" "$GE" "INSERT INTO $S.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ('$GE','$CITY','sub-e','Golfer E')"
setup owner "$OTHER" UNSET "INSERT INTO $S.golf_tenants (id, slug, name) VALUES ('$OTHER','other-tenant','Other Tenant')"
setup owner "$OTHER" UNSET "INSERT INTO $S.spokane_courses (tenant_id, slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url, osm_element_type, osm_element_id, retrieved_on) VALUES ('$OTHER','downriver','Downriver','Downriver',71,6130,'x','x','https://my.spokanecity.org/golf/x/','way',1,'2026-12-12')"
setup owner "$OTHER" UNSET "INSERT INTO $S.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ('$GF','$OTHER','sub-f','Golfer F')"
expect_error "outing: course CHECK rejects a non-Spokane course (direct SQL)" owner "$CITY" UNSET "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','ABC234','manito','$GA')" "23514" "violates check constraint \"outings_course_slug_check\""
expect_error "outing: outing_code CHECK rejects look-alike characters (O, 0, 1, I, L)" "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','ABC10O','downriver','$GA')" "23514" "violates check constraint \"outings_outing_code_check\""
expect_error "outing: outing_code CHECK rejects lower-case and wrong length" "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','abc234','downriver','$GA')" "23514" "violates check constraint \"outings_outing_code_check\""
expect_error "outing: outing_code CHECK rejects 7 characters" "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','ABC2345','downriver','$GA')" "23514" "violates check constraint \"outings_outing_code_check\""
expect_error "outing: scoring_basis only allows gross-stroke-index-pending" "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id, scoring_basis) VALUES ('$CITY','ABC234','downriver','$GA','net')" "23514" "violates check constraint \"outings_scoring_basis_check\""
expect_error "outing: cannot be created in another golfer's name" "$APP" "$CITY" "$GB" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','ABC234','downriver','$GA')" "42501" "new row violates row-level security policy for table \"outings\""
expect_error "outing: cannot be created already final" "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id, status, finalized_at) VALUES ('$CITY','ABC234','downriver','$GA','final',now())" "42501" "new row violates row-level security policy for table \"outings\""
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (id, tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$O1','$CITY','ABC234','creek-at-qualchan','$GA')"
expect "outing: creator A joins own outing as a player" "$APP" "$CITY" "$GA" "$(n "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GA')")" "1"
expect_error "outing: the (tenant, code) pair is unique" "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','ABC234','downriver','$GA')" "23505" "duplicate key value violates unique constraint \"outings_tenant_id_outing_code_key\""
setup owner "$OTHER" UNSET "INSERT INTO $S.outings (id, tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$O2','$OTHER','ABC234','downriver','$GF')"
expect "outing: tenant B may use the same code (unique per tenant)" owner UNSET UNSET "SELECT count(*) FROM $S.outings WHERE outing_code='ABC234'" "2"
expect "outing: B (not yet a player) cannot read the outing directly" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.outings" "0"
expect "outing code: B resolves the code to the outing id inside the tenant" "$APP" "$CITY" "$GB" "SELECT $S.outing_id_for_code('ABC234')" "$O1"
expect "outing code: tenant B's golfer resolves the same code to tenant B's outing, not A's" "$APP" "$OTHER" "$GF" "SELECT $S.outing_id_for_code('ABC234')" "$O2"
expect "outing code: an unknown code resolves to nothing" "$APP" "$CITY" "$GB" "SELECT count(*) FROM (SELECT $S.outing_id_for_code('ZZZ999') AS id) x WHERE id IS NOT NULL" "0"
expect "outing code: no signed-in golfer -> nothing" "$APP" "$CITY" "" "SELECT count(*) FROM (SELECT $S.outing_id_for_code('ABC234') AS id) x WHERE id IS NOT NULL" "0"
expect "outing code: no tenant context -> nothing" "$APP" UNSET UNSET "SELECT count(*) FROM (SELECT $S.outing_id_for_code('ABC234') AS id) x WHERE id IS NOT NULL" "0"
expect_error "self-join: B cannot add C to the outing" "$APP" "$CITY" "$GB" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GC')" "42501" "new row violates row-level security policy for table \"outing_players\""
expect_error "self-join: even the creator cannot add someone else" "$APP" "$CITY" "$GA" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GC')" "42501" "new row violates row-level security policy for table \"outing_players\""
expect_error "self-join: tenant B's golfer cannot join tenant A's outing (tenant_id = A)" "$APP" "$OTHER" "$GF" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GF')" "42501" "new row violates row-level security policy for table \"outing_players\""
expect_error "self-join: tenant B's golfer cannot join tenant A's outing (tenant_id = B)" "$APP" "$OTHER" "$GF" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$OTHER','$O1','$GF')" "42501" "new row violates row-level security policy for table \"outing_players\""
expect_error "self-join: a missing golfer context cannot join" "$APP" "$CITY" "" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GB')" "42501" "new row violates row-level security policy for table \"outing_players\""
expect "self-join: B joins by code (own row only)" "$APP" "$CITY" "$GB" "$(n "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) SELECT '$CITY', $S.outing_id_for_code('ABC234'), '$GB'")" "1"
expect "self-join: C joins by code" "$APP" "$CITY" "$GC" "$(n "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) SELECT '$CITY', $S.outing_id_for_code('ABC234'), '$GC'")" "1"
expect_error "self-join: joining twice is rejected" "$APP" "$CITY" "$GB" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GB')" "23505" "duplicate key value violates unique constraint \"outing_players_pkey\""
expect_error "self-join: a joined player's row cannot be changed" owner UNSET UNSET "UPDATE $S.outing_players SET joined_at=now() WHERE outing_id='$O1'" "55000" "outing players cannot be changed or removed"
expect_error "self-join: a joined player's row cannot be removed (even bypassing RLS)" owner UNSET UNSET "DELETE FROM $S.outing_players WHERE outing_id='$O1' AND golfer_id='$GC'" "55000" "outing players cannot be changed or removed"
expect "players: B reads all three players of the outing" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.outing_players WHERE outing_id='$O1'" "3"
expect "players: B now reads the outing itself" "$APP" "$CITY" "$GB" "SELECT outing_code||':'||course_slug||':'||status||':'||scoring_basis FROM $S.outings" "ABC234:creek-at-qualchan:open:gross-stroke-index-pending"
expect "players: E (never joined) sees no outing, players, scores or games" "$APP" "$CITY" "$GE" "SELECT (SELECT count(*) FROM $S.outings)+(SELECT count(*) FROM $S.outing_players)+(SELECT count(*) FROM $S.outing_hole_scores)+(SELECT count(*) FROM $S.outing_games)" "0"

echo "-- 0003: outing scores"
INS_SC="INSERT INTO $S.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id)"
expect "score: B posts own score" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',1,5,'$GB') RETURNING strokes" "5"
expect "score: A posts own score" "$APP" "$CITY" "$GA" "$INS_SC VALUES ('$CITY','$O1','$GA',1,4,'$GA') RETURNING strokes" "4"
expect "score: C reads both scores of the outing" "$APP" "$CITY" "$GC" "SELECT count(*) FROM $S.outing_hole_scores WHERE outing_id='$O1'" "2"
expect "score: E (non-player) cannot read the outing's scores" "$APP" "$CITY" "$GE" "SELECT count(*) FROM $S.outing_hole_scores WHERE outing_id='$O1'" "0"
expect_error "score: B cannot post a score for A" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GA',2,9,'$GB')" "42501" "new row violates row-level security policy for table \"outing_hole_scores\""
expect_error "score: B cannot spoof entered_by = A" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',2,4,'$GA')" "42501" "new row violates row-level security policy for table \"outing_hole_scores\""
expect "score: B cannot overwrite A's score -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.outing_hole_scores SET strokes=12, entered_by_golfer_id='$GB' WHERE outing_id='$O1' AND golfer_id='$GA'")" "0"
expect "score: A's score untouched" owner UNSET UNSET "SELECT strokes||':'||entered_by_golfer_id FROM $S.outing_hole_scores WHERE outing_id='$O1' AND golfer_id='$GA'" "4:$GA"
expect_error "score: E (non-player, not creator) cannot post one" "$APP" "$CITY" "$GE" "$INS_SC VALUES ('$CITY','$O1','$GE',1,3,'$GE')" "42501" "new row violates row-level security policy for table \"outing_hole_scores\""
expect_error "score: strokes 21 rejected" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',2,21,'$GB')" "23514" "violates check constraint \"outing_hole_scores_strokes_check\""
expect_error "score: strokes 0 rejected" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',2,0,'$GB')" "23514" "violates check constraint \"outing_hole_scores_strokes_check\""
expect "score: strokes 20 is allowed" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',2,20,'$GB') RETURNING strokes" "20"
expect_error "score: hole 19 rejected" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',19,4,'$GB')" "23514" "violates check constraint \"outing_hole_scores_hole_number_check\""
expect "score: B corrects own score by upsert" "$APP" "$CITY" "$GB" "$(n "INSERT INTO $S.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('$CITY','$O1','$GB',2,6,'$GB') ON CONFLICT (outing_id, golfer_id, hole_number) DO UPDATE SET strokes=EXCLUDED.strokes, entered_by_golfer_id=EXCLUDED.entered_by_golfer_id, entered_at=now()")" "1"
expect "score: C cannot overwrite B's score -> 0 rows" "$APP" "$CITY" "$GC" "$(n "UPDATE $S.outing_hole_scores SET strokes=1, entered_by_golfer_id='$GC' WHERE outing_id='$O1' AND golfer_id='$GB'")" "0"
expect "score: creator A may correct B's score (entered_by = A)" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.outing_hole_scores SET strokes=6, entered_by_golfer_id='$GA' WHERE outing_id='$O1' AND golfer_id='$GB' AND hole_number=1")" "1"
expect_error "score: creator cannot score a golfer who is not a player (FK)" "$APP" "$CITY" "$GA" "$INS_SC VALUES ('$CITY','$O1','$GE',1,4,'$GA')" "23503" "violates foreign key constraint \"outing_hole_scores_tenant_id_outing_id_golfer_id_fkey\""
expect_error "score: nobody can delete a score" "$APP" "$CITY" "$GA" "DELETE FROM $S.outing_hole_scores WHERE outing_id='$O1'" "42501" "permission denied for table outing_hole_scores"

echo "-- 0003: outing games and the stake cap"
INS_G="INSERT INTO $S.outing_games (tenant_id, outing_id, game_kind, stake_cents, updated_by_golfer_id)"
expect "game: B configures Nassau at \$5.00" "$APP" "$CITY" "$GB" "$INS_G VALUES ('$CITY','$O1','nassau',500,'$GB') RETURNING stake_cents" "500"
expect "game: a stake of exactly \$1,000.00 is allowed" "$APP" "$CITY" "$GA" "$INS_G VALUES ('$CITY','$O1','matchPlay',100000,'$GA') RETURNING stake_cents" "100000"
expect_error "game: a stake of 100001 cents is rejected" "$APP" "$CITY" "$GA" "$INS_G VALUES ('$CITY','$O1','wolf',100001,'$GA')" "23514" "violates check constraint \"outing_games_stake_cents_check\""
expect_error "game: a negative stake is rejected" "$APP" "$CITY" "$GA" "$INS_G VALUES ('$CITY','$O1','wolf',-1,'$GA')" "23514" "violates check constraint \"outing_games_stake_cents_check\""
expect_error "game: an unknown kind is rejected" "$APP" "$CITY" "$GA" "$INS_G VALUES ('$CITY','$O1','scramble',100,'$GA')" "23514" "violates check constraint \"outing_games_game_kind_check\""
expect_error "game: a Nassau cannot carry the skins carryover flag off" "$APP" "$CITY" "$GA" "INSERT INTO $S.outing_games (tenant_id, outing_id, game_kind, stake_cents, skins_carryover, updated_by_golfer_id) VALUES ('$CITY','$O1','stableford',100,false,'$GA')" "23514" "violates check constraint \"outing_games_check\""
expect_error "game: one row per kind per outing" "$APP" "$CITY" "$GA" "$INS_G VALUES ('$CITY','$O1','nassau',100,'$GA')" "23505" "duplicate key value violates unique constraint \"outing_games_tenant_id_outing_id_game_kind_key\""
expect_error "game: E (non-player) cannot configure a game" "$APP" "$CITY" "$GE" "$INS_G VALUES ('$CITY','$O1','skins',100,'$GE')" "42501" "new row violates row-level security policy for table \"outing_games\""
expect_error "game: B cannot spoof updated_by" "$APP" "$CITY" "$GB" "$INS_G VALUES ('$CITY','$O1','skins',100,'$GA')" "42501" "new row violates row-level security policy for table \"outing_games\""
expect "game: any player (C) may change a stake while open" "$APP" "$CITY" "$GC" "$(n "UPDATE $S.outing_games SET stake_cents=700, updated_by_golfer_id='$GC', updated_at=now() WHERE outing_id='$O1' AND game_kind='nassau'")" "1"
expect "game: E (non-player) cannot change a stake -> 0 rows" "$APP" "$CITY" "$GE" "$(n "UPDATE $S.outing_games SET stake_cents=1, updated_by_golfer_id='$GE' WHERE outing_id='$O1'")" "0"
expect_error "game: an update past the cap is rejected" "$APP" "$CITY" "$GC" "UPDATE $S.outing_games SET stake_cents=100001, updated_by_golfer_id='$GC' WHERE outing_id='$O1' AND game_kind='nassau'" "23514" "violates check constraint \"outing_games_stake_cents_check\""
expect "game: players read the games, a non-player reads none" "$APP" "$CITY" "$GB" "SELECT count(*) FROM $S.outing_games" "2"

echo "-- 0003: cross-tenant isolation (tenant B cannot see or modify tenant A)"
NEW_ROWS="SELECT (SELECT count(*) FROM $S.golfer_bag_clubs)+(SELECT count(*) FROM $S.golfer_accounts)+(SELECT count(*) FROM $S.golfer_sessions)+(SELECT count(*) FROM $S.outings)+(SELECT count(*) FROM $S.outing_players)+(SELECT count(*) FROM $S.outing_hole_scores)+(SELECT count(*) FROM $S.outing_games)+(SELECT count(*) FROM $S.outing_settlement_snapshots)+(SELECT count(*) FROM $S.outing_settlement_lines)"
expect "tenant B: A's golfer identity inside tenant B sees none of A's outings, players, scores, games, accounts, sessions or bag" "$APP" "$OTHER" "$GA" "$NEW_ROWS" "0"
expect "tenant B: B's golfer (creator) sees exactly B's own outing, with tenant A's identical code" "$APP" "$OTHER" "$GF" "SELECT count(*)||':'||min(id::text) FROM $S.outings" "1:$O2"
setup "$APP" "$OTHER" "$GF" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$OTHER','$O2','$GF')"
expect "tenant B: B's golfer now sees exactly B's outing and B's one player" "$APP" "$OTHER" "$GF" "SELECT (SELECT count(*) FROM $S.outings WHERE id='$O2')||':'||(SELECT count(*) FROM $S.outings)||':'||(SELECT count(*) FROM $S.outing_players)||':'||(SELECT count(*) FROM $S.outing_hole_scores)||':'||(SELECT count(*) FROM $S.outing_games)" "1:1:1:0:0"
expect_error "tenant B: cannot post a score into A's outing" "$APP" "$OTHER" "$GF" "$INS_SC VALUES ('$CITY','$O1','$GB',3,4,'$GF')" "42501" "new row violates row-level security policy for table \"outing_hole_scores\""
expect_error "tenant B: cannot configure a game on A's outing" "$APP" "$OTHER" "$GF" "$INS_G VALUES ('$CITY','$O1','skins',100,'$GF')" "42501" "new row violates row-level security policy for table \"outing_games\""
expect "tenant B: cannot change A's scores, games or outing -> 0 rows" "$APP" "$OTHER" "$GF" "WITH s AS (UPDATE $S.outing_hole_scores SET strokes=1 WHERE outing_id='$O1' RETURNING 1), g AS (UPDATE $S.outing_games SET stake_cents=0 WHERE outing_id='$O1' RETURNING 1), o AS (UPDATE $S.outings SET status='final' WHERE id='$O1' RETURNING 1), a AS (UPDATE $S.golfer_accounts SET course_pass_number='X' WHERE golfer_id='$GA' RETURNING 1), t AS (UPDATE $S.golfer_sessions SET revoked_at=now() WHERE golfer_id='$GA' RETURNING 1), b AS (DELETE FROM $S.golfer_bag_clubs WHERE golfer_id='$GA' RETURNING 1) SELECT (SELECT count(*) FROM s)+(SELECT count(*) FROM g)+(SELECT count(*) FROM o)+(SELECT count(*) FROM a)+(SELECT count(*) FROM t)+(SELECT count(*) FROM b)" "0"
expect "tenant B: A's outing and scores are intact" owner UNSET UNSET "SELECT (SELECT status FROM $S.outings WHERE id='$O1')||':'||(SELECT count(*) FROM $S.outing_hole_scores WHERE outing_id='$O1')||':'||(SELECT count(*) FROM $S.golfer_bag_clubs WHERE golfer_id='$GA')" "open:3:3"
expect_error "tenant B: cannot create an account row in tenant A" "$APP" "$OTHER" "$GF" "INSERT INTO $S.golfer_accounts (tenant_id, golfer_id, email, password_hash) VALUES ('$CITY','$GF','f@example.org','$HASH_OK')" "42501" "new row violates row-level security policy for table \"golfer_accounts\""
setup "$APP" "$CITY" "$GE" "INSERT INTO $S.golfer_sessions (tenant_id, golfer_id, token_hash, expires_at) VALUES ('$CITY','$GE',$SX, now() + interval '30 days')"
expect "fixed tenant B context: does not resolve a live tenant A token (asking for tenant A)" "$APP" "$OTHER" "$GF" "SELECT count(*) FROM $S.auth_resolve_session('$CITY', $SX)" "0"
expect "fixed tenant B context: does not resolve a live tenant A token (asking for tenant B)" "$APP" "$OTHER" "$GF" "SELECT count(*) FROM $S.auth_resolve_session('$OTHER', $SX)" "0"
expect "tenant A control: the same token resolves in tenant A's own context" "$APP" "$CITY" "" "SELECT tenant_id||':'||golfer_id FROM $S.auth_resolve_session('$CITY', $SX)" "$CITY:$GE"
expect "session: no tenant context resolves nothing" "$APP" UNSET UNSET "SELECT count(*) FROM $S.auth_resolve_session('$CITY', $SX)" "0"
expect "session: a tenant A context asking for tenant B's id resolves nothing" "$APP" "$CITY" "" "SELECT count(*) FROM $S.auth_resolve_session('$OTHER', $SX)" "0"
expect "login lookup: fixed tenant B context does not read tenant A's hash with the right email (asking for A)" "$APP" "$OTHER" "$GF" "SELECT count(*) FROM $S.auth_account_for_login('$CITY', 'a@example.org')" "0"
expect "login lookup: fixed tenant B context does not read tenant A's hash with the right email (asking for B)" "$APP" "$OTHER" "$GF" "SELECT count(*) FROM $S.auth_account_for_login('$OTHER', 'a@example.org')" "0"
expect "login lookup: tenant A context asking for tenant B's id reads nothing" "$APP" "$CITY" "" "SELECT count(*) FROM $S.auth_account_for_login('$OTHER', 'a@example.org')" "0"
# Honest limit (CTO decision item, server/README.md): the app role sets app.tenant_id itself, so a holder of that credential
# can switch the context to tenant A and the pre-auth functions then answer. The functions keep an honest process inside
# the tenant it set; they are not a defense against a compromised app credential.
expect "KNOWN LIMIT: an app credential that sets its own context to tenant A CAN resolve a tenant A token (no defense against a compromised app role)" "$APP" "$OTHER" "$GF" "SELECT set_config('app.tenant_id','$CITY',true) \\g /dev/null
SELECT tenant_id||':'||golfer_id FROM $S.auth_resolve_session('$CITY', $SX)" "$CITY:$GE"
expect "KNOWN LIMIT: an app credential that sets its own context to tenant A CAN read tenant A's password hash lookup" "$APP" "$OTHER" "$GF" "SELECT set_config('app.tenant_id','$CITY',true) \\g /dev/null
SELECT count(*) FROM $S.auth_account_for_login('$CITY', 'a@example.org')" "1"
expect "tenant B: the golfer-less context in B resolves no A accounts" "$APP" "$OTHER" "" "SELECT count(*) FROM $S.auth_account_for_login('$OTHER', 'a@example.org')" "0"
for ctx in "UNSET|$GA|tenant unset" "|$GA|tenant empty" "$CITY|UNSET|golfer unset" "$CITY||golfer empty"; do
  IFS='|' read -r ct cg label <<<"$ctx"
  expect "0003 attack f ($label): every new table returns 0 rows" "$APP" "$ct" "$cg" "$NEW_ROWS" "0"
  expect_error "0003 attack f ($label): outing insert rejected" "$APP" "$ct" "$cg" "INSERT INTO $S.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$CITY','QRS567','downriver','$GA')" "42501" "new row violates row-level security policy for table \"outings\""
done

echo "-- 0003: the 8-player cap"
for i in 4 5 6 7 8; do
  gid="$(printf '00000000-0000-4000-8000-%012x' $((0x1000 + i)))"
  setup "$APP" "$CITY" "$gid" "INSERT INTO $S.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ('$gid','$CITY','sub-$i','Golfer $i')"
  setup "$APP" "$CITY" "$gid" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$gid')"
done
expect "cap: the outing now has 8 players" owner UNSET UNSET "SELECT count(*) FROM $S.outing_players WHERE outing_id='$O1'" "8"
expect_error "cap: a 9th player is rejected" "$APP" "$CITY" "$GE" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GE')" "23514" "an outing holds at most 8 players"
expect "cap: still 8 players" owner UNSET UNSET "SELECT count(*) FROM $S.outing_players WHERE outing_id='$O1'" "8"

echo "-- 0003: finalized outings are immutable"
expect "final: B (not creator) cannot finalize -> 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.outings SET status='final' WHERE id='$O1'")" "0"
expect "final: creator A finalizes (finalized_at stamped)" "$APP" "$CITY" "$GA" "WITH x AS (UPDATE $S.outings SET status='final' WHERE id='$O1' RETURNING finalized_at IS NOT NULL AS f) SELECT count(*)||':'||bool_and(f) FROM x" "1:true"
expect_error "final: creator cannot post a score" "$APP" "$CITY" "$GA" "$INS_SC VALUES ('$CITY','$O1','$GA',3,4,'$GA')" "55000" "cannot modify scores on a finalized outing"
expect_error "final: player cannot post own score" "$APP" "$CITY" "$GB" "$INS_SC VALUES ('$CITY','$O1','$GB',3,4,'$GB')" "55000" "cannot modify scores on a finalized outing"
expect "final: a player's score update reaches 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.outing_hole_scores SET strokes=1, entered_by_golfer_id='$GB' WHERE outing_id='$O1' AND golfer_id='$GB'")" "0"
expect "final: the creator's score correction reaches 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.outing_hole_scores SET strokes=1, entered_by_golfer_id='$GA' WHERE outing_id='$O1'")" "0"
expect_error "final: RLS-bypassing session updates a score -> trigger" owner UNSET UNSET "UPDATE $S.outing_hole_scores SET strokes=1 WHERE outing_id='$O1'" "55000" "cannot modify scores on a finalized outing"
expect_error "final: RLS-bypassing session deletes a score -> trigger" owner UNSET UNSET "DELETE FROM $S.outing_hole_scores WHERE outing_id='$O1'" "55000" "cannot modify scores on a finalized outing"
expect "final: a player's game update reaches 0 rows" "$APP" "$CITY" "$GB" "$(n "UPDATE $S.outing_games SET stake_cents=1, updated_by_golfer_id='$GB' WHERE outing_id='$O1'")" "0"
expect_error "final: a new game is rejected" "$APP" "$CITY" "$GA" "$INS_G VALUES ('$CITY','$O1','skins',100,'$GA')" "55000" "cannot create, modify or delete games on a finalized outing"
expect_error "final: RLS-bypassing session updates a game -> trigger" owner UNSET UNSET "UPDATE $S.outing_games SET stake_cents=1 WHERE outing_id='$O1'" "55000" "cannot create, modify or delete games on a finalized outing"
expect_error "final: nobody can join" "$APP" "$CITY" "$GE" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O1','$GE')" "55000" "cannot join a finalized outing"
expect "final: re-opening reaches 0 rows" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.outings SET status='open', finalized_at=NULL WHERE id='$O1'")" "0"
expect_error "final: RLS-bypassing session re-opens -> trigger" owner UNSET UNSET "UPDATE $S.outings SET status='open', finalized_at=NULL WHERE id='$O1'" "55000" "cannot modify finalized outing"
expect_error "final: RLS-bypassing session deletes the outing -> trigger" owner UNSET UNSET "DELETE FROM $S.outings WHERE id='$O1'" "55000" "outings cannot be deleted"
expect_error "final: the app has no DELETE privilege on outings" "$APP" "$CITY" "$GA" "DELETE FROM $S.outings WHERE id='$O1'" "42501" "permission denied for table outings"
expect "final: the outing and its scores are intact" owner UNSET UNSET "SELECT status||':'||(SELECT count(*) FROM $S.outing_hole_scores WHERE outing_id='$O1')||':'||(SELECT string_agg(strokes::text, ',' ORDER BY golfer_id, hole_number) FROM $S.outing_hole_scores WHERE outing_id='$O1') FROM $S.outings WHERE id='$O1'" "final:3:4,6,6"

echo "-- 0003: settlement snapshots (zero-sum, immutable, one per outing)"
SN1=00000000-0000-4000-8000-00000000c001
INS_SN="INSERT INTO $S.outing_settlement_snapshots (id, tenant_id, outing_id, basis, computed_by_golfer_id)"
INS_LN="INSERT INTO $S.outing_settlement_lines (tenant_id, snapshot_id, golfer_id, game_kind, net_cents)"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (id, tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$O3','$CITY','XYZ789','downriver','$GA'); INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O3','$GA')"
setup "$APP" "$CITY" "$GB" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O3','$GB')"
expect_error "snapshot: a non-creator player cannot write one" "$APP" "$CITY" "$GB" "$INS_SN VALUES ('$SN1','$CITY','$O3','gross-stroke-index-pending','$GB')" "42501" "new row violates row-level security policy for table \"outing_settlement_snapshots\""
expect_error "snapshot: basis must be gross-stroke-index-pending" "$APP" "$CITY" "$GA" "$INS_SN VALUES ('$SN1','$CITY','$O3','net','$GA')" "23514" "violates check constraint \"outing_settlement_snapshots_basis_check\""
expect_error "snapshot: lines that do not sum to zero are rejected at commit (deferred constraint trigger)" "$APP" "$CITY" "$GA" "$INS_SN VALUES ('$SN1','$CITY','$O3','gross-stroke-index-pending','$GA'); $INS_LN VALUES ('$CITY','$SN1','$GA','nassau',500), ('$CITY','$SN1','$GB','nassau',-400)" "23514" "settlement lines for nassau must sum to zero cents (got 100)"
expect "snapshot: the rejected snapshot left nothing behind" owner UNSET UNSET "SELECT (SELECT count(*) FROM $S.outing_settlement_snapshots)+(SELECT count(*) FROM $S.outing_settlement_lines)" "0"
expect "snapshot: a zero-sum snapshot commits (Nassau +500/-500, Skins odd-cent split +1/-1)" "$APP" "$CITY" "$GA" "$INS_SN VALUES ('$SN1','$CITY','$O3','gross-stroke-index-pending','$GA'); $INS_LN VALUES ('$CITY','$SN1','$GA','nassau',500), ('$CITY','$SN1','$GB','nassau',-500), ('$CITY','$SN1','$GA','skins',-1), ('$CITY','$SN1','$GB','skins',1)" ""
expect_error "snapshot: a voided line must carry zero money" owner UNSET UNSET "INSERT INTO $S.outing_settlement_lines (tenant_id, snapshot_id, golfer_id, game_kind, net_cents, voided) VALUES ('$CITY','$SN1','$GA','wolf',5,true)" "23514" "violates check constraint \"outing_settlement_lines_check\""
expect "snapshot: players read the lines" "$APP" "$CITY" "$GB" "SELECT count(*)||':'||sum(net_cents) FROM $S.outing_settlement_lines WHERE snapshot_id='$SN1'" "4:0"
expect "snapshot: a non-player reads no snapshot or line" "$APP" "$CITY" "$GE" "SELECT (SELECT count(*) FROM $S.outing_settlement_snapshots)+(SELECT count(*) FROM $S.outing_settlement_lines)" "0"
expect "snapshot: tenant B reads no snapshot or line" "$APP" "$OTHER" "$GF" "SELECT (SELECT count(*) FROM $S.outing_settlement_snapshots)+(SELECT count(*) FROM $S.outing_settlement_lines)" "0"
expect_error "snapshot: only one per outing" "$APP" "$CITY" "$GA" "$INS_SN VALUES (gen_random_uuid(),'$CITY','$O3','gross-stroke-index-pending','$GA')" "23505" "duplicate key value violates unique constraint \"outing_settlement_snapshots_tenant_id_outing_id_key\""
expect_error "snapshot: lines cannot be changed (no privilege)" "$APP" "$CITY" "$GA" "UPDATE $S.outing_settlement_lines SET net_cents=0" "42501" "permission denied for table outing_settlement_lines"
expect_error "snapshot: lines cannot be changed even bypassing RLS" owner UNSET UNSET "UPDATE $S.outing_settlement_lines SET net_cents=0" "55000" "settlement lines cannot be changed or deleted"
expect_error "snapshot: snapshots cannot be deleted even bypassing RLS" owner UNSET UNSET "DELETE FROM $S.outing_settlement_snapshots" "55000" "settlement snapshots cannot be changed or deleted"
expect "snapshot: the creator finalizes O3 in the same flow" "$APP" "$CITY" "$GA" "$(n "UPDATE $S.outings SET status='final' WHERE id='$O3'")" "1"
expect_error "snapshot: no snapshot can be added to a finalized outing" "$APP" "$CITY" "$GA" "$INS_SN VALUES (gen_random_uuid(),'$CITY','$O1','gross-stroke-index-pending','$GA')" "55000" "cannot add a settlement to a finalized outing"

echo "-- 0003: outing race (FOR SHARE on the outing row)"
setup "$APP" "$CITY" "$GA" "INSERT INTO $S.outings (id, tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('$O4','$CITY','MNP456','esmeralda','$GA'); INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O4','$GA')"
setup "$APP" "$CITY" "$GB" "INSERT INTO $S.outing_players (tenant_id, outing_id, golfer_id) VALUES ('$CITY','$O4','$GB')"
race "(a) race: outing score written while the outing is being finalized blocks, then is rejected" "UPDATE $S.outings SET status='final' WHERE id='$O4'" "$INS_SC VALUES ('$CITY','$O4','$GB',1,4,'$GB')" "$GB" "55000" "cannot modify scores on a finalized outing"
expect "(a) race: no score slipped onto the finalized outing" owner UNSET UNSET "SELECT count(*) FROM $S.outing_hole_scores WHERE outing_id='$O4'" "0"

echo "-- S2-6 / attack g: app role privilege guard"
MIG="$ROOT/db/migrations/0001_spokane_golf_core.sql"
"${PSQL[@]}" -c "CREATE DATABASE guard_probe" >/dev/null
migrate_probe() { # DB USER: apply 0001, set OUT/RC
  set +e; OUT="$("$PSQL_BIN" -X -q -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -h "$TMP" -p "$PORT" -U "$2" -d "$1" -f "$MIG" 2>&1)"; RC=$?; set -e
}
expect_migrate_fail() { # LABEL DB USER MESSAGE
  migrate_probe "$2" "$3"
  if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -qF "$4"; then ok "$1"; else bad "$1" "expected migration failure '$4', got exit $RC: $OUT"; fi
}
"${PSQL[@]}" -c "ALTER ROLE $APP BYPASSRLS" >/dev/null
expect_migrate_fail "attack g: existing app role with BYPASSRLS -> migration refuses" guard_probe owner "spokane_golf_app must not be SUPERUSER or BYPASSRLS (rolsuper=f, rolbypassrls=t)"
"${PSQL[@]}" -c "ALTER ROLE $APP NOBYPASSRLS SUPERUSER" >/dev/null
expect_migrate_fail "attack g: existing app role with SUPERUSER -> migration refuses" guard_probe owner "spokane_golf_app must not be SUPERUSER or BYPASSRLS (rolsuper=t, rolbypassrls=f)"
"${PSQL[@]}" -c "ALTER ROLE $APP NOSUPERUSER" >/dev/null
if [ "$("${PSQL[@]}" -tA -d guard_probe -c "SELECT count(*) FROM pg_namespace WHERE nspname='$S'")" = "0" ]; then ok "attack g: refused migrations rolled back (no schema in guard_probe)"; else bad "attack g: refused migrations rolled back (no schema in guard_probe)" "schema exists"; fi
migrate_probe guard_probe owner
if [ "$RC" -eq 0 ]; then ok "attack g: clean app role -> migration applies (control)"; else bad "attack g: clean app role -> migration applies (control)" "exit $RC: $OUT"; fi
"${PSQL[@]}" -c "CREATE ROLE mig_probe LOGIN NOSUPERUSER NOBYPASSRLS" >/dev/null
"${PSQL[@]}" -c "CREATE DATABASE guard_probe2 OWNER mig_probe" >/dev/null
expect_migrate_fail "attack g: non-superuser, non-BYPASSRLS migration owner -> refused" guard_probe2 mig_probe "spokane_golf migrations must run as a superuser or BYPASSRLS role (current_user mig_probe)"
expect "app role still neither SUPERUSER nor BYPASSRLS" owner UNSET UNSET "SELECT rolsuper::text||','||rolbypassrls::text FROM pg_roles WHERE rolname='$APP'" "false,false"

echo "-- FORCE ROW LEVEL SECURITY"
# A non-superuser table owner gets no rows without the tenant context.
"${PSQL[@]}" -c "CREATE ROLE owner_probe NOSUPERUSER NOBYPASSRLS; GRANT USAGE ON SCHEMA $S TO owner_probe; GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA $S TO owner_probe; ALTER TABLE $S.spokane_courses OWNER TO owner_probe;" >/dev/null
expect "FORCE: table owner without context sees 0" owner_probe UNSET UNSET "SELECT count(*) FROM $S.spokane_courses" "0"
expect "FORCE: table owner with city context sees 4" owner_probe "$CITY" UNSET "SELECT count(*) FROM $S.spokane_courses" "4"
expect "FORCE flag set on owned table" owner UNSET UNSET "SELECT relforcerowsecurity FROM pg_class WHERE oid='$S.spokane_courses'::regclass" "t"

echo "-- re-apply and upgrade paths"
echo "re-apply 0002 after 0003 (idempotent)"; "${PSQL[@]}" -f "$ROOT/db/migrations/0002_spokane_courses_seed.sql" >/dev/null
expect "0002 re-applied after 0003: still 4 courses, 72 holes, 23 tees" "$APP" "$CITY" "" "SELECT (SELECT count(*) FROM $S.spokane_courses)||':'||(SELECT count(*) FROM $S.spokane_course_holes)||':'||(SELECT count(*) FROM $S.spokane_course_tees)" "4:72:23"
expect "0003 data survives the 0002 re-apply (outings, accounts untouched)" owner UNSET UNSET "SELECT (SELECT count(*) FROM $S.outings)||':'||(SELECT count(*) FROM $S.golfer_accounts)" "4:2"
MIG3="$ROOT/db/migrations/0003_shared_api_sessions_and_outings.sql"
set +e; OUT="$("$PSQL_BIN" -X -q -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -h "$TMP" -p "$PORT" -U owner -d postgres -f "$MIG3" 2>&1)"; RC=$?; set -e
if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -qF 'ERROR:  42P07: relation "golfer_bag_clubs" already exists'; then ok "0003 is forward-only: a second apply fails on the first CREATE TABLE"; else bad "0003 is forward-only: a second apply fails on the first CREATE TABLE" "exit $RC: $OUT"; fi
expect "0003 failed re-apply rolled back completely (still 21 tables, Nassau trigger still AFTER, round guard still FOR SHARE)" owner UNSET UNSET "SELECT (SELECT count(*) FROM pg_tables WHERE schemaname='$S')||':'||(SELECT count(*) FROM pg_trigger WHERE tgname='nassau_matches_sides_guard' AND pg_get_triggerdef(oid) LIKE '%AFTER INSERT OR UPDATE%')||':'||(SELECT (prosrc LIKE '%FOR SHARE%')::text FROM pg_proc WHERE oid='$S.round_status_for_guard(uuid,uuid)'::regprocedure)" "21:1:true"
# Upgrade path: a database that already holds 0001-era golfers and rounds takes 0003 without losing a row.
"${PSQL[@]}" -c "CREATE DATABASE upgrade_probe" >/dev/null
UPG=("$PSQL_BIN" -X -q -v ON_ERROR_STOP=1 -h "$TMP" -p "$PORT" -U owner -d upgrade_probe)
"${UPG[@]}" -f "$ROOT/db/migrations/0001_spokane_golf_core.sql" >/dev/null
"${UPG[@]}" -f "$ROOT/db/migrations/0002_spokane_courses_seed.sql" >/dev/null
"${UPG[@]}" -c "INSERT INTO $S.golfer_profiles (id, tenant_id, auth_subject, display_name, course_pass_number) VALUES ('$GA','$CITY','sub-a','Golfer A','PASS-OLD'); INSERT INTO $S.golfer_rounds (id, tenant_id, course_id, owner_golfer_id, played_on) SELECT '$R1','$CITY',id,'$GA','2026-12-12' FROM $S.spokane_courses WHERE slug='downriver'" >/dev/null
"${UPG[@]}" -f "$MIG3" >/dev/null
UPGOUT="$("${UPG[@]}" -tA -c "SELECT (SELECT count(*) FROM $S.golfer_profiles WHERE home_course_slug IS NULL AND handicap_band IS NULL AND updated_at IS NOT NULL AND course_pass_number='PASS-OLD')||':'||(SELECT count(*) FROM $S.golfer_rounds)")"
if [ "$UPGOUT" = "1:1" ]; then ok "0003 upgrades a database with 0001-era golfers and rounds (rows kept, new columns NULL)"; else bad "0003 upgrades a database with 0001-era golfers and rounds" "got $UPGOUT"; fi

total=$((passes+fails))
if [ "$fails" -gt 0 ]; then echo "verify-migrations: $passes passed, $fails failed (of $total)"; exit 1; fi
echo "verify-migrations: all checks passed ($passes/$total)"
