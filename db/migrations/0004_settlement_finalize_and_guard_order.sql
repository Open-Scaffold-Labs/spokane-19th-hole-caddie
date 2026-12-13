-- 0004_settlement_finalize_and_guard_order.sql
-- Spokane 19th Hole & Caddie: CTO STD-63 round 1 follow-ups on 0003 (forward-only, applied after 0003).
--
--   CTO-1  Settlement lines are bound to outing_players with tenant-scoped composite foreign keys, and the only way the
--          app can write a snapshot, its lines and close the outing is spokane_golf.finalize_outing(): one locked
--          transaction. Direct INSERT on snapshots and lines is revoked and their INSERT policies become false.
--   CTO-2  The zero-sum constraint trigger now locks the parent snapshot row before it sums, so concurrent checks
--          serialize. The finalize function holds the outing row FOR UPDATE, so finalizations serialize too.
--   CTO-3  The BEFORE INSERT definer guards (which ran before the RLS WITH CHECK and could tell an unauthorized caller
--          whether an outing was final or full, and locked it first) become AFTER INSERT guards. RLS answers first, so
--          every unauthorized insert gets the same generic denial and takes no lock. Only identity / immutability
--          checks, which reveal nothing about other rows, stay BEFORE.
--   CTO-4  An outing can no longer be 'final' without a settlement snapshot (checked at insert and at update).
--
-- Why a new file and not an edit of 0003: 0003 is the file the CTO reviewed at 83f449d (and the auditor ran on Postgres
-- 17), so the fixes ship as a reviewable forward-only delta. 0001, 0002 and 0003 are untouched.
-- Not re-runnable: like 0003, a second apply fails (ADD COLUMN) and rolls back.
-- Upgrade note: the lines foreign keys fail the migration, loudly, if some earlier line names a golfer who is not a
-- player in the snapshot's outing. Nothing has been deployed, so no such row is expected.

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'spokane_golf migrations must run as a superuser or BYPASSRLS role (current_user %)', current_user;
  END IF;
  IF to_regclass('spokane_golf.outing_settlement_lines') IS NULL THEN
    RAISE EXCEPTION 'apply 0003 first';
  END IF;
END $$;

-- ---------------------------------------------------------------- CTO-1: lines belong to a player of the outing
ALTER TABLE spokane_golf.outing_settlement_snapshots
  ADD CONSTRAINT outing_settlement_snapshots_tenant_id_id_outing_id_key UNIQUE (tenant_id, id, outing_id);

ALTER TABLE spokane_golf.outing_settlement_lines ADD COLUMN outing_id uuid;
-- Lines are immutable, so the guard is switched off for this one backfill and straight back on.
ALTER TABLE spokane_golf.outing_settlement_lines DISABLE TRIGGER outing_lines_guard;
UPDATE spokane_golf.outing_settlement_lines l SET outing_id = s.outing_id
  FROM spokane_golf.outing_settlement_snapshots s WHERE s.tenant_id = l.tenant_id AND s.id = l.snapshot_id;
ALTER TABLE spokane_golf.outing_settlement_lines ENABLE TRIGGER outing_lines_guard;
ALTER TABLE spokane_golf.outing_settlement_lines ALTER COLUMN outing_id SET NOT NULL;

ALTER TABLE spokane_golf.outing_settlement_lines DROP CONSTRAINT outing_settlement_lines_tenant_id_snapshot_id_fkey;
ALTER TABLE spokane_golf.outing_settlement_lines
  ADD CONSTRAINT outing_settlement_lines_snapshot_fkey FOREIGN KEY (tenant_id, snapshot_id, outing_id)
    REFERENCES spokane_golf.outing_settlement_snapshots (tenant_id, id, outing_id),
  ADD CONSTRAINT outing_settlement_lines_player_fkey FOREIGN KEY (tenant_id, outing_id, golfer_id)
    REFERENCES spokane_golf.outing_players (tenant_id, outing_id, golfer_id);
CREATE INDEX ON spokane_golf.outing_settlement_lines (tenant_id, outing_id, golfer_id);

-- ---------------------------------------------------------------- CTO-1: only finalize_outing() writes settlements
REVOKE INSERT ON spokane_golf.outing_settlement_snapshots, spokane_golf.outing_settlement_lines FROM spokane_golf_app;
REVOKE UPDATE (status, finalized_at) ON spokane_golf.outings FROM spokane_golf_app;

DROP POLICY outing_snapshot_insert ON spokane_golf.outing_settlement_snapshots;
CREATE POLICY outing_snapshot_insert ON spokane_golf.outing_settlement_snapshots FOR INSERT WITH CHECK (false);
DROP POLICY outing_line_insert ON spokane_golf.outing_settlement_lines;
CREATE POLICY outing_line_insert ON spokane_golf.outing_settlement_lines FOR INSERT WITH CHECK (false);
DROP POLICY outing_update ON spokane_golf.outings;
CREATE POLICY outing_update ON spokane_golf.outings FOR UPDATE USING (false) WITH CHECK (false);

-- ---------------------------------------------------------------- CTO-3: guards that run after RLS
-- Postgres runs BEFORE ROW triggers before the INSERT WITH CHECK policy, so a definer trigger that reads or locks a
-- parent row there answers an unauthorized caller. These guards move to AFTER INSERT (after the policy has passed).
-- Race guarantees are kept: the AFTER trigger takes the same outing row lock and READ COMMITTED re-reads under it.

-- Players: a change or removal is never allowed (BEFORE, reveals nothing); joins are checked AFTER the insert, under
-- an exclusive outing lock, so the 8-player cap holds under concurrent joins (the new row is already counted).
CREATE OR REPLACE FUNCTION spokane_golf.outing_players_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    RAISE EXCEPTION 'outing players cannot be changed or removed' USING ERRCODE = 'object_not_in_prerequisite_state';
  END
  $fn$;
DROP TRIGGER outing_players_guard ON spokane_golf.outing_players;
CREATE TRIGGER outing_players_guard BEFORE UPDATE OR DELETE ON spokane_golf.outing_players
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_players_guard();

CREATE FUNCTION spokane_golf.outing_players_join_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_status text;
  BEGIN
    v_status := spokane_golf.outing_status_for_guard(NEW.tenant_id, NEW.outing_id, true);
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot join a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF (SELECT count(*) FROM spokane_golf.outing_players p WHERE p.outing_id = NEW.outing_id) > 8 THEN
      RAISE EXCEPTION 'an outing holds at most 8 players' USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outing_players_join_guard AFTER INSERT ON spokane_golf.outing_players
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_players_join_guard();

-- Scores: identity columns cannot change (BEFORE UPDATE); the outing must be open (AFTER, under FOR SHARE).
CREATE OR REPLACE FUNCTION spokane_golf.outing_hole_scores_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.outing_id IS DISTINCT FROM OLD.outing_id
       OR NEW.golfer_id IS DISTINCT FROM OLD.golfer_id OR NEW.hole_number IS DISTINCT FROM OLD.hole_number THEN
      RAISE EXCEPTION 'score tenant, outing, golfer and hole cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NEW;
  END
  $fn$;
DROP TRIGGER outing_hole_scores_guard ON spokane_golf.outing_hole_scores;
CREATE TRIGGER outing_hole_scores_guard BEFORE UPDATE ON spokane_golf.outing_hole_scores
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_hole_scores_guard();

CREATE FUNCTION spokane_golf.outing_hole_scores_state_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF spokane_golf.outing_status_for_guard(v_row.tenant_id, v_row.outing_id) = 'final' THEN
      RAISE EXCEPTION 'cannot modify scores on a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outing_hole_scores_state_guard AFTER INSERT OR UPDATE OR DELETE ON spokane_golf.outing_hole_scores
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_hole_scores_state_guard();

-- Games: same split.
CREATE OR REPLACE FUNCTION spokane_golf.outing_games_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.outing_id IS DISTINCT FROM OLD.outing_id OR NEW.game_kind IS DISTINCT FROM OLD.game_kind THEN
      RAISE EXCEPTION 'game id, tenant, outing and kind cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NEW;
  END
  $fn$;
DROP TRIGGER outing_games_guard ON spokane_golf.outing_games;
CREATE TRIGGER outing_games_guard BEFORE UPDATE ON spokane_golf.outing_games
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_games_guard();

CREATE FUNCTION spokane_golf.outing_games_state_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF spokane_golf.outing_status_for_guard(v_row.tenant_id, v_row.outing_id) = 'final' THEN
      RAISE EXCEPTION 'cannot create, modify or delete games on a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outing_games_state_guard AFTER INSERT OR UPDATE OR DELETE ON spokane_golf.outing_games
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_games_state_guard();

-- Snapshots and lines: never changed or deleted (BEFORE); written only while the outing is open (AFTER, FOR SHARE).
CREATE OR REPLACE FUNCTION spokane_golf.outing_snapshots_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    RAISE EXCEPTION 'settlement snapshots cannot be changed or deleted' USING ERRCODE = 'object_not_in_prerequisite_state';
  END
  $fn$;
DROP TRIGGER outing_snapshots_guard ON spokane_golf.outing_settlement_snapshots;
CREATE TRIGGER outing_snapshots_guard BEFORE UPDATE OR DELETE ON spokane_golf.outing_settlement_snapshots
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_snapshots_guard();

CREATE FUNCTION spokane_golf.outing_snapshots_open_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF spokane_golf.outing_status_for_guard(NEW.tenant_id, NEW.outing_id) = 'final' THEN
      RAISE EXCEPTION 'cannot add a settlement to a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outing_snapshots_open_guard AFTER INSERT ON spokane_golf.outing_settlement_snapshots
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_snapshots_open_guard();

CREATE FUNCTION spokane_golf.outing_lines_open_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF spokane_golf.outing_status_for_guard(NEW.tenant_id, NEW.outing_id) = 'final' THEN
      RAISE EXCEPTION 'cannot add settlement lines to a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outing_lines_open_guard AFTER INSERT ON spokane_golf.outing_settlement_lines
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_lines_open_guard();

-- ---------------------------------------------------------------- CTO-2: zero-sum check serializes on the snapshot row
-- FOR NO KEY UPDATE conflicts with itself but not with the foreign keys' FOR KEY SHARE, so concurrent checks for one
-- snapshot run one after another and each sums over everything already committed. READ COMMITTED re-reads under the lock.
-- Lines are never updated or deleted (guard trigger and grants), so INSERT is the only event to check; if UPDATE or
-- DELETE were ever permitted this trigger would have to check both the old and the new snapshot and game.
CREATE OR REPLACE FUNCTION spokane_golf.outing_lines_zero_sum() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_sum bigint;
  BEGIN
    PERFORM 1 FROM spokane_golf.outing_settlement_snapshots s
      WHERE s.tenant_id = NEW.tenant_id AND s.id = NEW.snapshot_id FOR NO KEY UPDATE;
    SELECT sum(l.net_cents) INTO v_sum FROM spokane_golf.outing_settlement_lines l
     WHERE l.tenant_id = NEW.tenant_id AND l.snapshot_id = NEW.snapshot_id AND l.game_kind = NEW.game_kind;
    IF v_sum <> 0 THEN
      RAISE EXCEPTION 'settlement lines for % must sum to zero cents (got %)', NEW.game_kind, v_sum
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
  END
  $fn$;

-- ---------------------------------------------------------------- CTO-4: final needs a snapshot
CREATE FUNCTION spokane_golf.outings_final_needs_snapshot() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM spokane_golf.outing_settlement_snapshots s
                    WHERE s.tenant_id = NEW.tenant_id AND s.outing_id = NEW.id) THEN
      RAISE EXCEPTION 'a finalized outing needs its settlement snapshot' USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outings_final_needs_snapshot AFTER INSERT OR UPDATE OF status ON spokane_golf.outings
  FOR EACH ROW WHEN (NEW.status = 'final') EXECUTE FUNCTION spokane_golf.outings_final_needs_snapshot();

-- ---------------------------------------------------------------- CTO-1 / CTO-4: the one finalize operation
-- Both functions authorize first (caller context, creator, open) and take the outing row lock only for a row that
-- passes that filter, so an unauthorized caller locks nothing and learns nothing: every refusal is the same error.
-- The lock (FOR UPDATE) conflicts with the FOR SHARE / FOR NO KEY UPDATE guards on scores, games and joins, so nothing
-- the settlement was computed from can change before the function commits.
CREATE FUNCTION spokane_golf.lock_outing_for_finalize(p_outing_id uuid) RETURNS boolean
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_tenant uuid := spokane_golf.app_tenant_id(); v_golfer uuid := spokane_golf.app_golfer_id();
  BEGIN
    IF v_tenant IS NULL OR v_golfer IS NULL THEN RETURN false; END IF;
    PERFORM 1 FROM spokane_golf.outings o
      WHERE o.id = p_outing_id AND o.tenant_id = v_tenant AND o.created_by_golfer_id = v_golfer AND o.status = 'open'
        FOR UPDATE;
    RETURN FOUND;
  END
  $fn$;

-- The settlement arrives as four parallel arrays (golfer, game kind, net cents, voided), one element per line.
-- The lines must be exactly one per (player of the outing, enabled game): nothing for a non-player, nothing extra, nothing
-- missing. An outing with no enabled game finalizes with a snapshot and no lines (nothing to settle). Each game's
-- lines must sum to zero. The function does not recompute the arithmetic of the splits; the API does and the creator
-- vouches for it, as in 0003.
CREATE FUNCTION spokane_golf.finalize_outing(
  p_outing_id uuid, p_golfer_ids uuid[], p_game_kinds text[], p_net_cents bigint[], p_voided boolean[]) RETURNS uuid
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_tenant uuid := spokane_golf.app_tenant_id(); v_golfer uuid := spokane_golf.app_golfer_id();
          v_snapshot uuid; v_bad text;
  BEGIN
    IF v_tenant IS NULL OR v_golfer IS NULL THEN
      RAISE EXCEPTION 'finalize not permitted' USING ERRCODE = 'insufficient_privilege';
    END IF;
    PERFORM 1 FROM spokane_golf.outings o
      WHERE o.id = p_outing_id AND o.tenant_id = v_tenant AND o.created_by_golfer_id = v_golfer AND o.status = 'open'
        FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'finalize not permitted' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_golfer_ids IS NULL OR p_game_kinds IS NULL OR p_net_cents IS NULL OR p_voided IS NULL
       OR cardinality(p_golfer_ids) <> cardinality(p_game_kinds) OR cardinality(p_golfer_ids) <> cardinality(p_net_cents)
       OR cardinality(p_golfer_ids) <> cardinality(p_voided) THEN
      RAISE EXCEPTION 'settlement arrays must be present and the same length' USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(p_golfer_ids, p_game_kinds, p_net_cents, p_voided) AS t(g, k, n, v)
                WHERE g IS NULL OR k IS NULL OR n IS NULL OR v IS NULL) THEN
      RAISE EXCEPTION 'settlement lines cannot contain NULLs' USING ERRCODE = 'check_violation';
    END IF;

    -- Exactly one line per (player, enabled game), in both directions.
    IF EXISTS (
         (SELECT p.golfer_id, gm.game_kind FROM spokane_golf.outing_players p
            JOIN spokane_golf.outing_games gm ON gm.tenant_id = p.tenant_id AND gm.outing_id = p.outing_id AND gm.enabled
           WHERE p.tenant_id = v_tenant AND p.outing_id = p_outing_id
          EXCEPT ALL SELECT t.g, t.k FROM unnest(p_golfer_ids, p_game_kinds) AS t(g, k))
         UNION ALL
         (SELECT t.g, t.k FROM unnest(p_golfer_ids, p_game_kinds) AS t(g, k)
          EXCEPT ALL
          SELECT p.golfer_id, gm.game_kind FROM spokane_golf.outing_players p
            JOIN spokane_golf.outing_games gm ON gm.tenant_id = p.tenant_id AND gm.outing_id = p.outing_id AND gm.enabled
           WHERE p.tenant_id = v_tenant AND p.outing_id = p_outing_id)) THEN
      RAISE EXCEPTION 'settlement lines must be exactly one per player and enabled game of the outing'
        USING ERRCODE = 'check_violation';
    END IF;

    SELECT t.k INTO v_bad FROM unnest(p_game_kinds, p_net_cents) AS t(k, n) GROUP BY t.k HAVING sum(t.n) <> 0 LIMIT 1;
    IF v_bad IS NOT NULL THEN
      RAISE EXCEPTION 'settlement lines for % must sum to zero cents', v_bad USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO spokane_golf.outing_settlement_snapshots (tenant_id, outing_id, basis, computed_by_golfer_id)
      VALUES (v_tenant, p_outing_id, 'gross-stroke-index-pending', v_golfer) RETURNING id INTO v_snapshot;
    INSERT INTO spokane_golf.outing_settlement_lines (tenant_id, snapshot_id, outing_id, golfer_id, game_kind, net_cents, voided)
      SELECT v_tenant, v_snapshot, p_outing_id, t.g, t.k, t.n, t.v
        FROM unnest(p_golfer_ids, p_game_kinds, p_net_cents, p_voided) AS t(g, k, n, v);
    UPDATE spokane_golf.outings SET status = 'final' WHERE id = p_outing_id AND tenant_id = v_tenant;
    RETURN v_snapshot;
  END
  $fn$;

-- ---------------------------------------------------------------- privileges for the new functions
-- (0003 revoked PUBLIC on the functions that existed then; new ones start with PUBLIC EXECUTE, so take it away here.)
REVOKE ALL ON FUNCTION spokane_golf.outing_players_join_guard(), spokane_golf.outing_hole_scores_state_guard(),
  spokane_golf.outing_games_state_guard(), spokane_golf.outing_snapshots_open_guard(), spokane_golf.outing_lines_open_guard(),
  spokane_golf.outings_final_needs_snapshot(), spokane_golf.lock_outing_for_finalize(uuid),
  spokane_golf.finalize_outing(uuid, uuid[], text[], bigint[], boolean[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION spokane_golf.lock_outing_for_finalize(uuid),
  spokane_golf.finalize_outing(uuid, uuid[], text[], bigint[], boolean[]) TO spokane_golf_app;

COMMIT;
