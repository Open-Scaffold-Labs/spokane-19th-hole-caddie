-- 0006_game_locks_and_score_tombstones.sql
-- Spokane 19th Hole & Caddie: shared-play trust rules (forward-only, applied after 0005).
--
-- Agreed product rule: "Games are open until the first score. After that, the setup is locked. Scores can be corrected
-- until the round is finalized, but corrections are recorded. Final settlement is permanent."
--
-- What changes:
--   * outings.games_locked_at is stamped by the first active shared score. Once set, outing_games cannot be inserted,
--     updated or deleted, even by the creator and even if that first score is later cleared.
--   * Only the outing creator may configure games, and only while the outing is open and unlocked. Players can still
--     read the exact terms before scoring starts.
--   * Shared scores are no longer deleted. Clearing a score sets cleared_at / cleared_by_golfer_id on the same row;
--     settlement and leaderboards read only active scores. Re-entering a cleared hole restores the same row.
--   * outing_score_events is an append-only audit trail: entered, corrected, cleared and restored. Players of the outing
--     can read it; nobody can update or delete it; the app role cannot insert it directly.
--
-- Not re-runnable: like 0003 and 0004, a second apply fails on the first ADD COLUMN / CREATE TABLE and rolls back.

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'spokane_golf migrations must run as a superuser or BYPASSRLS role (current_user %)', current_user;
  END IF;
  IF to_regclass('spokane_golf.outing_games') IS NULL OR to_regclass('spokane_golf.outing_hole_scores') IS NULL THEN
    RAISE EXCEPTION 'apply 0003 first';
  END IF;
  IF to_regprocedure('spokane_golf.finalize_outing(uuid,uuid[],text[],bigint[],boolean[])') IS NULL THEN
    RAISE EXCEPTION 'apply 0004 first';
  END IF;
END $$;

-- ---------------------------------------------------------------- game lock state
ALTER TABLE spokane_golf.outings
  ADD COLUMN games_locked_at timestamptz;

-- Existing shared outings already have scores, so their games are already locked. The first entered score is the lock
-- moment; entered_at is immutable for those existing rows.
UPDATE spokane_golf.outings o
   SET games_locked_at = s.first_score_at
  FROM (
    SELECT tenant_id, outing_id, min(entered_at) AS first_score_at
      FROM spokane_golf.outing_hole_scores
     GROUP BY tenant_id, outing_id
  ) s
 WHERE s.tenant_id = o.tenant_id
   AND s.outing_id = o.id
   AND o.games_locked_at IS NULL;

-- ---------------------------------------------------------------- score tombstones
ALTER TABLE spokane_golf.outing_hole_scores
  ADD COLUMN cleared_at timestamptz,
  ADD COLUMN cleared_by_golfer_id uuid,
  ADD CONSTRAINT outing_hole_scores_cleared_by_fkey FOREIGN KEY (tenant_id, cleared_by_golfer_id)
    REFERENCES spokane_golf.golfer_profiles(tenant_id, id),
  ADD CONSTRAINT outing_hole_scores_clear_consistent CHECK ((cleared_at IS NULL) = (cleared_by_golfer_id IS NULL));

CREATE INDEX outing_hole_scores_active_idx ON spokane_golf.outing_hole_scores (tenant_id, outing_id, golfer_id)
  WHERE cleared_at IS NULL;

-- ---------------------------------------------------------------- append-only score audit
CREATE TABLE spokane_golf.outing_score_events (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id            uuid NOT NULL,
  outing_id            uuid NOT NULL,
  golfer_id            uuid NOT NULL,
  hole_number          integer NOT NULL CHECK (hole_number BETWEEN 1 AND 18),
  event_kind           text NOT NULL CHECK (event_kind IN ('entered', 'corrected', 'cleared', 'restored')),
  strokes              integer CHECK (strokes BETWEEN 1 AND 20),
  actor_golfer_id      uuid NOT NULL,
  created_at           timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  CHECK ((event_kind = 'cleared' AND strokes IS NULL) OR (event_kind <> 'cleared' AND strokes IS NOT NULL)),
  FOREIGN KEY (tenant_id, outing_id) REFERENCES spokane_golf.outings(tenant_id, id),
  FOREIGN KEY (tenant_id, outing_id, golfer_id)
    REFERENCES spokane_golf.outing_players(tenant_id, outing_id, golfer_id),
  FOREIGN KEY (tenant_id, actor_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE INDEX outing_score_events_outing_idx ON spokane_golf.outing_score_events (tenant_id, outing_id, created_at, id);
CREATE INDEX outing_score_events_golfer_idx ON spokane_golf.outing_score_events (tenant_id, golfer_id);

-- Every pre-0006 score gets the one event the old schema can prove: who entered it, when, and for how many strokes.
INSERT INTO spokane_golf.outing_score_events
  (tenant_id, outing_id, golfer_id, hole_number, event_kind, strokes, actor_golfer_id, created_at)
SELECT tenant_id, outing_id, golfer_id, hole_number, 'entered', strokes, entered_by_golfer_id, entered_at
  FROM spokane_golf.outing_hole_scores;

-- ---------------------------------------------------------------- guards
-- BEFORE UPDATE: identity columns cannot move; clearing changes only the clear fields; a correction or restore is
-- always attributed to the caller by the RLS policy below.
CREATE OR REPLACE FUNCTION spokane_golf.outing_hole_scores_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.outing_id IS DISTINCT FROM OLD.outing_id
       OR NEW.golfer_id IS DISTINCT FROM OLD.golfer_id OR NEW.hole_number IS DISTINCT FROM OLD.hole_number THEN
      RAISE EXCEPTION 'score tenant, outing, golfer and hole cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF OLD.cleared_at IS NULL AND NEW.cleared_at IS NOT NULL THEN
      IF NEW.strokes IS DISTINCT FROM OLD.strokes OR NEW.entered_by_golfer_id IS DISTINCT FROM OLD.entered_by_golfer_id
         OR NEW.entered_at IS DISTINCT FROM OLD.entered_at THEN
        RAISE EXCEPTION 'clearing a score changes only its clear fields' USING ERRCODE = 'object_not_in_prerequisite_state';
      END IF;
      IF NEW.cleared_by_golfer_id IS DISTINCT FROM spokane_golf.app_golfer_id() THEN
        RAISE EXCEPTION 'a cleared score must name the golfer who cleared it' USING ERRCODE = 'object_not_in_prerequisite_state';
      END IF;
    END IF;
    IF NEW.cleared_at IS NULL THEN
      NEW.cleared_by_golfer_id := NULL;
    END IF;
    RETURN NEW;
  END
  $fn$;

-- AFTER INSERT OR UPDATE: record the event and stamp the game lock. Runs after the RLS check and after the open/final
-- state guard; a refused write rolls back its event and lock attempt too.
CREATE FUNCTION spokane_golf.outing_hole_scores_audit_and_game_lock() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_kind text; v_actor uuid; v_strokes integer;
  BEGIN
    IF TG_OP = 'INSERT' THEN
      v_kind := 'entered';
      v_actor := NEW.entered_by_golfer_id;
      v_strokes := NEW.strokes;
    ELSIF OLD.cleared_at IS NOT NULL AND NEW.cleared_at IS NULL THEN
      v_kind := 'restored';
      v_actor := NEW.entered_by_golfer_id;
      v_strokes := NEW.strokes;
    ELSIF OLD.cleared_at IS NULL AND NEW.cleared_at IS NOT NULL THEN
      v_kind := 'cleared';
      v_actor := NEW.cleared_by_golfer_id;
      v_strokes := NULL;
    ELSIF NEW.strokes IS DISTINCT FROM OLD.strokes THEN
      v_kind := 'corrected';
      v_actor := NEW.entered_by_golfer_id;
      v_strokes := NEW.strokes;
    ELSE
      RETURN NULL;
    END IF;

    INSERT INTO spokane_golf.outing_score_events
      (tenant_id, outing_id, golfer_id, hole_number, event_kind, strokes, actor_golfer_id)
    VALUES (NEW.tenant_id, NEW.outing_id, NEW.golfer_id, NEW.hole_number, v_kind, v_strokes, v_actor);

    IF NEW.cleared_at IS NULL THEN
      -- The status predicate keeps this a no-op on a finalized outing, so the open/final state guard remains the
      -- voice that refuses a late score ("cannot modify scores on a finalized outing"), not the outings guard.
      UPDATE spokane_golf.outings o
         SET games_locked_at = coalesce(o.games_locked_at, now())
       WHERE o.tenant_id = NEW.tenant_id
         AND o.id = NEW.outing_id
         AND o.status = 'open';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE TRIGGER outing_hole_scores_audit_and_game_lock AFTER INSERT OR UPDATE ON spokane_golf.outing_hole_scores
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_hole_scores_audit_and_game_lock();

-- Games: final still wins; a stamped game lock wins too. The FOR SHARE read serializes against the first-score update,
-- so a game save cannot slip between "no lock yet" and the score commit that sets it.
CREATE OR REPLACE FUNCTION spokane_golf.outing_games_state_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record; v_status text; v_locked timestamptz;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    SELECT o.status, o.games_locked_at INTO v_status, v_locked
      FROM spokane_golf.outings o
     WHERE o.tenant_id = v_row.tenant_id AND o.id = v_row.outing_id
       FOR SHARE;
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot create, modify or delete games on a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF v_locked IS NOT NULL THEN
      RAISE EXCEPTION 'games are locked once the first score is posted' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NULL;
  END
  $fn$;

-- The audit table is append-only, even for a role that bypasses RLS.
CREATE FUNCTION spokane_golf.outing_score_events_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    RAISE EXCEPTION 'score audit events cannot be changed or deleted' USING ERRCODE = 'object_not_in_prerequisite_state';
  END
  $fn$;
CREATE TRIGGER outing_score_events_guard BEFORE UPDATE OR DELETE ON spokane_golf.outing_score_events
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_score_events_guard();

-- ---------------------------------------------------------------- RLS and privileges
ALTER TABLE spokane_golf.outing_score_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE spokane_golf.outing_score_events FORCE ROW LEVEL SECURITY;

-- Games: players read; only the creator configures, and only before the first score (the trigger above enforces the
-- lock atomically; this policy is the authorization boundary).
DROP POLICY outing_game_insert ON spokane_golf.outing_games;
CREATE POLICY outing_game_insert ON spokane_golf.outing_games FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND updated_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_outing_creator(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id));
DROP POLICY outing_game_update ON spokane_golf.outing_games;
CREATE POLICY outing_game_update ON spokane_golf.outing_games FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND spokane_golf.is_outing_creator(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND updated_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_outing_creator(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id));

-- Scores: the update policy now has two lawful shapes. A correction keeps the row active and attributes entered_by to
-- the caller. A clear keeps the original entered_by/entered_at (the BEFORE trigger requires that) and attributes
-- cleared_by to the caller. DELETE remains forbidden: clearing is the tombstone.
DROP POLICY outing_score_insert ON spokane_golf.outing_hole_scores;
CREATE POLICY outing_score_insert ON spokane_golf.outing_hole_scores FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND cleared_at IS NULL
              AND entered_by_golfer_id = spokane_golf.app_golfer_id()
              AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_outing_player(tenant_id, outing_id))
                   OR spokane_golf.is_outing_creator(tenant_id, outing_id))
              AND spokane_golf.is_outing_open(tenant_id, outing_id));
DROP POLICY outing_score_update ON spokane_golf.outing_hole_scores;
CREATE POLICY outing_score_update ON spokane_golf.outing_hole_scores FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_outing_player(tenant_id, outing_id))
              OR spokane_golf.is_outing_creator(tenant_id, outing_id))
         AND spokane_golf.is_outing_open(tenant_id, outing_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_outing_player(tenant_id, outing_id))
                   OR spokane_golf.is_outing_creator(tenant_id, outing_id))
              AND spokane_golf.is_outing_open(tenant_id, outing_id)
              AND ((cleared_at IS NULL AND cleared_by_golfer_id IS NULL AND entered_by_golfer_id = spokane_golf.app_golfer_id())
                   OR (cleared_at IS NOT NULL AND cleared_by_golfer_id = spokane_golf.app_golfer_id())));

-- Audit events: the outing's players and creator read them. The score trigger writes them; nobody writes them directly.
CREATE POLICY outing_score_event_read ON spokane_golf.outing_score_events FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_outing_creator(tenant_id, outing_id) OR spokane_golf.is_outing_player(tenant_id, outing_id)));
CREATE POLICY outing_score_event_insert ON spokane_golf.outing_score_events FOR INSERT WITH CHECK (false);
CREATE POLICY outing_score_event_update ON spokane_golf.outing_score_events FOR UPDATE USING (false) WITH CHECK (false);
CREATE POLICY outing_score_event_delete ON spokane_golf.outing_score_events FOR DELETE USING (false);

GRANT UPDATE (cleared_at, cleared_by_golfer_id) ON spokane_golf.outing_hole_scores TO spokane_golf_app;
GRANT SELECT ON spokane_golf.outing_score_events TO spokane_golf_app;

REVOKE ALL ON FUNCTION spokane_golf.outing_hole_scores_audit_and_game_lock(),
  spokane_golf.outing_score_events_guard() FROM PUBLIC;

COMMIT;
