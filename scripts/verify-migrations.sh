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
expect "twelve tables" owner UNSET UNSET "SELECT count(*) FROM pg_tables WHERE schemaname='$S'" "12"
expect "no float/real/money columns" owner UNSET UNSET "SELECT count(*) FROM information_schema.columns WHERE table_schema='$S' AND data_type IN ('real','double precision','money')" "0"
expect "cents columns are bigint" owner UNSET UNSET "SELECT count(*) FROM information_schema.columns WHERE table_schema='$S' AND column_name LIKE '%cents%' AND data_type <> 'bigint'" "0"
expect "app role is neither SUPERUSER nor BYPASSRLS" owner UNSET UNSET "SELECT rolsuper::text||','||rolbypassrls::text FROM pg_roles WHERE rolname='$APP'" "false,false"
expect "no policy uses USING (true) / WITH CHECK (true)" owner UNSET UNSET "SELECT count(*) FROM pg_policies WHERE schemaname='$S' AND (qual='true' OR with_check='true')" "0"
expect "golfer tables: no FOR ALL policies (SELECT split from writes)" owner UNSET UNSET "SELECT count(*) FROM pg_policies WHERE schemaname='$S' AND cmd='ALL' AND tablename IN ('golfer_rounds','golfer_round_players','golfer_hole_scores','nassau_matches','skins_games','tab_settlements')" "0"
expect "every SECURITY DEFINER function pins search_path=''" owner UNSET UNSET "SELECT count(*) FROM pg_proc WHERE pronamespace='$S'::regnamespace AND prosecdef AND NOT coalesce(proconfig @> ARRAY['search_path=\"\"'], false)" "0"
expect "SECURITY DEFINER helpers and guards present (4 helpers + 6 trigger functions)" owner UNSET UNSET "SELECT count(*) FROM pg_proc WHERE pronamespace='$S'::regnamespace AND prosecdef" "10"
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

total=$((passes+fails))
if [ "$fails" -gt 0 ]; then echo "verify-migrations: $passes passed, $fails failed (of $total)"; exit 1; fi
echo "verify-migrations: all checks passed ($passes/$total)"
