-- 0003_shared_api_sessions_and_outings.sql
-- Spokane 19th Hole & Caddie: shared signed-in API (Phase 0). Golfer accounts and sessions, bag, outings joined by
-- outing code, outing scores, games and settlement snapshots (STD-63). Forward-only, applied after 0001 and 0002.
--
-- Rules this file follows (same as 0001):
--   * Native relational tables, integer cents (bigint), no JSON blobs, every table tenant_id NOT NULL with composite
--     (tenant_id, ...) foreign keys, ENABLE + FORCE ROW LEVEL SECURITY, split SELECT / INSERT / UPDATE / DELETE policies.
--   * The API server sets app.tenant_id / app.golfer_id with set_config(..., true) inside each transaction and runs as
--     spokane_golf_app (NOLOGIN NOINHERIT NOBYPASSRLS). Missing context means no rows.
--   * Auth needs two lookups before a golfer is known (login by email, bearer token). They are narrow SECURITY DEFINER
--     functions (SET search_path = ''). Tables never expose password_hash or token_hash to the app role.
--   * Not re-runnable: like 0001, a second apply fails on the first CREATE TABLE and rolls back (ADD COLUMN uses IF NOT
--     EXISTS only so the golfer_profiles additions are safe next to a partial manual fix).
--
-- Changes to objects from 0001 (the CTO STD-63 follow-ups from the PR #1 review):
--   (a) round_status_for_guard() becomes a VOLATILE plpgsql function that reads the round with SELECT ... FOR SHARE, so a
--       score, player or game write cannot slip past a round that is being finalized in a concurrent transaction.
--   (b) the Nassau sides trigger moves from BEFORE to AFTER INSERT OR UPDATE, so the RLS WITH CHECK policy answers first
--       and the trigger cannot tell an unauthorized caller whether a golfer is in a round.
-- New guards that read outings take the same FOR SHARE lock (or FOR NO KEY UPDATE where they must serialize joins).

BEGIN;

-- Preflight: SECURITY DEFINER helpers must read past FORCE RLS, so this must run as a superuser or BYPASSRLS role.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'spokane_golf migrations must run as a superuser or BYPASSRLS role (current_user %)', current_user;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spokane_golf_app' AND NOT rolsuper AND NOT rolbypassrls) THEN
    RAISE EXCEPTION 'spokane_golf_app must exist and must not be SUPERUSER or BYPASSRLS (apply 0001 first)';
  END IF;
END $$;

-- ---------------------------------------------------------------- (a) FOR SHARE round lock
CREATE OR REPLACE FUNCTION spokane_golf.round_status_for_guard(p_tenant_id uuid, p_round_id uuid) RETURNS text
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_status text;
  BEGIN
    SELECT r.status INTO v_status FROM spokane_golf.golfer_rounds r
     WHERE r.id = p_round_id AND r.tenant_id = p_tenant_id
       FOR SHARE;
    RETURN v_status;
  END
  $fn$;

-- ---------------------------------------------------------------- (b) Nassau sides check runs AFTER the RLS check
-- The player rows are locked FOR SHARE too, so a side golfer cannot be removed from the round mid-check.
CREATE OR REPLACE FUNCTION spokane_golf.nassau_sides_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_all uuid[]; v_missing uuid;
  BEGIN
    v_all := NEW.side_a_golfer_ids || NEW.side_b_golfer_ids;
    IF cardinality(NEW.side_a_golfer_ids) = 0 OR cardinality(NEW.side_b_golfer_ids) = 0 THEN
      RAISE EXCEPTION 'each Nassau side needs at least one golfer' USING ERRCODE = 'check_violation';
    END IF;
    IF array_position(v_all, NULL) IS NOT NULL THEN
      RAISE EXCEPTION 'Nassau sides cannot contain NULL golfers' USING ERRCODE = 'check_violation';
    END IF;
    IF (SELECT count(DISTINCT g) FROM unnest(v_all) AS g) <> cardinality(v_all) THEN
      RAISE EXCEPTION 'a golfer can appear only once across both Nassau sides' USING ERRCODE = 'check_violation';
    END IF;
    PERFORM p.golfer_id FROM spokane_golf.golfer_round_players p
     WHERE p.tenant_id = NEW.tenant_id AND p.round_id = NEW.round_id AND p.golfer_id = ANY (v_all)
       FOR SHARE;
    SELECT g INTO v_missing FROM unnest(v_all) AS g
     WHERE NOT EXISTS (SELECT 1 FROM spokane_golf.golfer_round_players p
                       WHERE p.tenant_id = NEW.tenant_id AND p.round_id = NEW.round_id AND p.golfer_id = g)
     LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'Nassau side golfer % is not a player in round %', v_missing, NEW.round_id
        USING ERRCODE = 'foreign_key_violation';
    END IF;
    RETURN NEW;
  END
  $fn$;
DROP TRIGGER nassau_matches_sides_guard ON spokane_golf.nassau_matches;
CREATE TRIGGER nassau_matches_sides_guard AFTER INSERT OR UPDATE ON spokane_golf.nassau_matches
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.nassau_sides_guard();

-- ---------------------------------------------------------------- golfer_profiles additions
ALTER TABLE spokane_golf.golfer_profiles
  ADD COLUMN IF NOT EXISTS home_course_slug text
    CHECK (home_course_slug IN ('downriver', 'esmeralda', 'indian-canyon', 'creek-at-qualchan')),
  ADD COLUMN IF NOT EXISTS handicap_band text
    CHECK (handicap_band IN ('zeroToFive', 'sixToTen', 'elevenToFifteen', 'sixteenToTwenty', 'twentyOnePlus', 'justGettingStarted')),
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

-- ---------------------------------------------------------------- bag
-- club values are the Swift Club raw values; carry_yards is NULL for the putter.
CREATE TABLE spokane_golf.golfer_bag_clubs (
  tenant_id     uuid NOT NULL,
  golfer_id     uuid NOT NULL,
  club          text NOT NULL CHECK (club IN (
                  'driver', 'wood3', 'wood5', 'wood7', 'hybrid3', 'hybrid4', 'hybrid5', 'hybrid6',
                  'iron3', 'iron4', 'iron5', 'iron6', 'iron7', 'iron8', 'iron9',
                  'pitchingWedge', 'gapWedge', 'sandWedge', 'lobWedge', 'putter')),
  carry_yards   integer CHECK (carry_yards BETWEEN 1 AND 400),
  is_estimate   boolean NOT NULL DEFAULT false,
  brand_model   text CHECK (length(brand_model) BETWEEN 1 AND 60),
  sort_order    integer NOT NULL CHECK (sort_order BETWEEN 0 AND 40),
  PRIMARY KEY (tenant_id, golfer_id, club),
  FOREIGN KEY (tenant_id, golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- ---------------------------------------------------------------- accounts and sessions (no paid auth vendor)
-- password_hash is 'scrypt$...' made by the API (node:crypto, per-golfer random salt). token_hash is the SHA-256 of an
-- opaque 32-byte random bearer token; the token itself is never stored.
CREATE TABLE spokane_golf.golfer_accounts (
  tenant_id            uuid NOT NULL,
  golfer_id            uuid NOT NULL,
  email                text NOT NULL CHECK (email = lower(btrim(email)) AND length(email) BETWEEN 3 AND 254
                                            AND email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  course_pass_number   text CHECK (length(course_pass_number) BETWEEN 1 AND 24),
  password_hash        text NOT NULL CHECK (password_hash LIKE 'scrypt$%' AND length(password_hash) <= 512),
  created_at           timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, golfer_id),
  UNIQUE (tenant_id, email),
  FOREIGN KEY (tenant_id, golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE TABLE spokane_golf.golfer_sessions (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id     uuid NOT NULL,
  golfer_id     uuid NOT NULL,
  token_hash    bytea NOT NULL UNIQUE CHECK (octet_length(token_hash) = 32),
  created_at    timestamptz NOT NULL DEFAULT now(),
  expires_at    timestamptz NOT NULL,
  revoked_at    timestamptz,
  last_seen_at  timestamptz,
  CHECK (expires_at > created_at),
  FOREIGN KEY (tenant_id, golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- ---------------------------------------------------------------- outings
CREATE TABLE spokane_golf.outings (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id             uuid NOT NULL,
  outing_code           text NOT NULL CHECK (outing_code ~ '^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$'),
  course_slug           text NOT NULL CHECK (course_slug IN ('downriver', 'esmeralda', 'indian-canyon', 'creek-at-qualchan')),
  created_by_golfer_id  uuid NOT NULL,
  scoring_basis         text NOT NULL DEFAULT 'gross-stroke-index-pending' CHECK (scoring_basis IN ('gross-stroke-index-pending')),
  status                text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'final')),
  created_at            timestamptz NOT NULL DEFAULT now(),
  finalized_at          timestamptz,
  UNIQUE (tenant_id, outing_code),
  UNIQUE (tenant_id, id),
  CHECK ((status = 'final') = (finalized_at IS NOT NULL)),
  FOREIGN KEY (tenant_id, course_slug) REFERENCES spokane_golf.spokane_courses(tenant_id, slug),
  FOREIGN KEY (tenant_id, created_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE TABLE spokane_golf.outing_players (
  tenant_id    uuid NOT NULL,
  outing_id    uuid NOT NULL,
  golfer_id    uuid NOT NULL,
  joined_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (outing_id, golfer_id),
  UNIQUE (tenant_id, outing_id, golfer_id),
  FOREIGN KEY (tenant_id, outing_id) REFERENCES spokane_golf.outings(tenant_id, id),
  FOREIGN KEY (tenant_id, golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE TABLE spokane_golf.outing_hole_scores (
  tenant_id             uuid NOT NULL,
  outing_id             uuid NOT NULL,
  golfer_id             uuid NOT NULL,
  hole_number           integer NOT NULL CHECK (hole_number BETWEEN 1 AND 18),
  strokes               integer NOT NULL CHECK (strokes BETWEEN 1 AND 20),
  entered_by_golfer_id  uuid NOT NULL,
  entered_at            timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (outing_id, golfer_id, hole_number),
  FOREIGN KEY (tenant_id, outing_id, golfer_id)
    REFERENCES spokane_golf.outing_players(tenant_id, outing_id, golfer_id),
  FOREIGN KEY (tenant_id, outing_id) REFERENCES spokane_golf.outings(tenant_id, id),
  FOREIGN KEY (tenant_id, entered_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- One row per game kind per outing. Native option columns: skins_carryover only means something for skins and
-- nassau_auto_press only for nassau. Wolf picks and Nassau sides are not modeled in Phase 0.
CREATE TABLE spokane_golf.outing_games (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id            uuid NOT NULL,
  outing_id            uuid NOT NULL,
  game_kind            text NOT NULL CHECK (game_kind IN ('nassau', 'skins', 'matchPlay', 'stableford', 'bestBall', 'wolf')),
  stake_cents          bigint NOT NULL CHECK (stake_cents BETWEEN 0 AND 100000),
  enabled              boolean NOT NULL DEFAULT true,
  skins_carryover      boolean NOT NULL DEFAULT true,
  nassau_auto_press    boolean NOT NULL DEFAULT false,
  updated_by_golfer_id uuid NOT NULL,
  updated_at           timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, outing_id, game_kind),
  CHECK (game_kind = 'skins' OR skins_carryover),
  CHECK (game_kind = 'nassau' OR NOT nassau_auto_press),
  FOREIGN KEY (tenant_id, outing_id) REFERENCES spokane_golf.outings(tenant_id, id),
  FOREIGN KEY (tenant_id, updated_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE TABLE spokane_golf.outing_settlement_snapshots (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id             uuid NOT NULL,
  outing_id             uuid NOT NULL,
  basis                 text NOT NULL CHECK (basis IN ('gross-stroke-index-pending')),
  computed_at           timestamptz NOT NULL DEFAULT now(),
  computed_by_golfer_id uuid NOT NULL,
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, outing_id),
  FOREIGN KEY (tenant_id, outing_id) REFERENCES spokane_golf.outings(tenant_id, id),
  FOREIGN KEY (tenant_id, computed_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- net_cents per golfer per game; each game's lines in a snapshot must sum to zero (deferred constraint trigger below).
CREATE TABLE spokane_golf.outing_settlement_lines (
  tenant_id    uuid NOT NULL,
  snapshot_id  uuid NOT NULL,
  golfer_id    uuid NOT NULL,
  game_kind    text NOT NULL CHECK (game_kind IN ('nassau', 'skins', 'matchPlay', 'stableford', 'bestBall', 'wolf')),
  net_cents    bigint NOT NULL CHECK (net_cents BETWEEN -100000000 AND 100000000),
  -- A game the creator voided at finalize because it was not finished: stored as voided, with zero money.
  voided       boolean NOT NULL DEFAULT false,
  CHECK (NOT voided OR net_cents = 0),
  PRIMARY KEY (snapshot_id, golfer_id, game_kind),
  FOREIGN KEY (tenant_id, snapshot_id) REFERENCES spokane_golf.outing_settlement_snapshots(tenant_id, id),
  FOREIGN KEY (tenant_id, golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE INDEX ON spokane_golf.golfer_bag_clubs (tenant_id, golfer_id, sort_order);
CREATE INDEX ON spokane_golf.golfer_sessions (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.outings (tenant_id, created_by_golfer_id, created_at DESC);
CREATE INDEX ON spokane_golf.outings (tenant_id, course_slug);
CREATE INDEX ON spokane_golf.outing_players (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.outing_players (tenant_id, outing_id);
CREATE INDEX ON spokane_golf.outing_hole_scores (tenant_id, outing_id, golfer_id);
CREATE INDEX ON spokane_golf.outing_hole_scores (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.outing_games (tenant_id, outing_id);
CREATE INDEX ON spokane_golf.outing_settlement_snapshots (tenant_id, outing_id);
CREATE INDEX ON spokane_golf.outing_settlement_lines (tenant_id, snapshot_id);
CREATE INDEX ON spokane_golf.outing_settlement_lines (tenant_id, golfer_id);

-- ---------------------------------------------------------------- RLS helpers (SECURITY DEFINER, no recursion)
-- Every helper answers only for the caller's own session context, so none can probe another tenant or golfer.
CREATE FUNCTION spokane_golf.is_outing_creator(p_tenant_id uuid, p_outing_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.outings o
      WHERE o.id = p_outing_id AND o.tenant_id = p_tenant_id
        AND o.tenant_id = spokane_golf.app_tenant_id()
        AND o.created_by_golfer_id = spokane_golf.app_golfer_id())
  $fn$;

CREATE FUNCTION spokane_golf.is_outing_player(p_tenant_id uuid, p_outing_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.outing_players p
      WHERE p.outing_id = p_outing_id AND p.tenant_id = p_tenant_id
        AND p.tenant_id = spokane_golf.app_tenant_id()
        AND p.golfer_id = spokane_golf.app_golfer_id())
  $fn$;

-- True for any open outing in the caller's tenant, member or not: this is what lets a golfer with the code join.
CREATE FUNCTION spokane_golf.is_outing_open(p_tenant_id uuid, p_outing_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.outings o
      WHERE o.id = p_outing_id AND o.tenant_id = p_tenant_id
        AND o.tenant_id = spokane_golf.app_tenant_id()
        AND o.status = 'open'
        AND spokane_golf.app_golfer_id() IS NOT NULL)
  $fn$;

-- Finds an outing by its code, only inside the caller's tenant and only for a signed-in golfer. Codes are matched
-- exactly (the API upper-cases and strips spaces and dashes first).
CREATE FUNCTION spokane_golf.outing_id_for_code(p_code text) RETURNS uuid
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT o.id FROM spokane_golf.outings o
    WHERE o.tenant_id = spokane_golf.app_tenant_id()
      AND spokane_golf.app_golfer_id() IS NOT NULL
      AND o.outing_code = p_code
  $fn$;

-- A snapshot is readable by the creator and players of its outing; writable by the golfer who computed it.
CREATE FUNCTION spokane_golf.can_read_snapshot(p_tenant_id uuid, p_snapshot_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.outing_settlement_snapshots s
      WHERE s.id = p_snapshot_id AND s.tenant_id = p_tenant_id
        AND s.tenant_id = spokane_golf.app_tenant_id()
        AND (spokane_golf.is_outing_creator(s.tenant_id, s.outing_id)
             OR spokane_golf.is_outing_player(s.tenant_id, s.outing_id)))
  $fn$;

CREATE FUNCTION spokane_golf.is_snapshot_author(p_tenant_id uuid, p_snapshot_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.outing_settlement_snapshots s
      WHERE s.id = p_snapshot_id AND s.tenant_id = p_tenant_id
        AND s.tenant_id = spokane_golf.app_tenant_id()
        AND s.computed_by_golfer_id = spokane_golf.app_golfer_id())
  $fn$;

-- Pre-auth lookups. Both run before a golfer is known.
-- Login: the stored scrypt hash for an email in tenant p_tenant. p_tenant must equal app.tenant_id, which keeps an honest
-- API process from asking about a tenant other than the one it set for the request. It is NOT a defense against a
-- compromised app credential: the app role sets app.tenant_id itself (the 0001 session-context model), so whoever holds
-- that credential can set it to any tenant. Closing that needs a separate auth role or per-tenant credentials
-- (CTO decision item in server/README.md).
CREATE FUNCTION spokane_golf.auth_account_for_login(p_tenant uuid, p_email text)
  RETURNS TABLE (golfer_id uuid, password_hash text)
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT a.golfer_id, a.password_hash FROM spokane_golf.golfer_accounts a
    WHERE a.tenant_id = p_tenant AND p_tenant = spokane_golf.app_tenant_id()
      AND a.email = lower(btrim(p_email))
  $fn$;

-- Bearer token: only an unexpired, unrevoked session of tenant p_tenant resolves; p_tenant must equal app.tenant_id and
-- match the session row. Same limit as above: this keeps an honest process inside the tenant it set, and does not stop a
-- holder of the app credential from setting app.tenant_id to another tenant first. The token itself is never stored,
-- only its SHA-256.
CREATE FUNCTION spokane_golf.auth_resolve_session(p_tenant uuid, p_token_hash bytea)
  RETURNS TABLE (session_id uuid, tenant_id uuid, golfer_id uuid)
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT s.id, s.tenant_id, s.golfer_id FROM spokane_golf.golfer_sessions s
    WHERE s.tenant_id = p_tenant AND p_tenant = spokane_golf.app_tenant_id()
      AND s.token_hash = p_token_hash AND s.revoked_at IS NULL AND s.expires_at > now()
  $fn$;

-- Internal, triggers only (no EXECUTE for the app): the outing's status regardless of session context. A shared lock
-- (FOR SHARE) keeps a concurrent finalize from slipping past a write; the exclusive form (FOR NO KEY UPDATE) is used
-- by joins so the 8-player cap holds under concurrent joins. NULL when the outing does not exist.
CREATE FUNCTION spokane_golf.outing_status_for_guard(p_tenant_id uuid, p_outing_id uuid, p_exclusive boolean DEFAULT false)
  RETURNS text
  LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_status text;
  BEGIN
    IF p_exclusive THEN
      SELECT o.status INTO v_status FROM spokane_golf.outings o
       WHERE o.id = p_outing_id AND o.tenant_id = p_tenant_id FOR NO KEY UPDATE;
    ELSE
      SELECT o.status INTO v_status FROM spokane_golf.outings o
       WHERE o.id = p_outing_id AND o.tenant_id = p_tenant_id FOR SHARE;
    END IF;
    RETURN v_status;
  END
  $fn$;

-- ---------------------------------------------------------------- guard triggers (fire for every role)
CREATE FUNCTION spokane_golf.golfer_sessions_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.golfer_id IS DISTINCT FROM OLD.golfer_id OR NEW.token_hash IS DISTINCT FROM OLD.token_hash
       OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.expires_at IS DISTINCT FROM OLD.expires_at THEN
      RAISE EXCEPTION 'session identity and expiry cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF OLD.revoked_at IS NOT NULL AND NEW.revoked_at IS DISTINCT FROM OLD.revoked_at THEN
      RAISE EXCEPTION 'a revoked session cannot be changed' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER golfer_sessions_guard BEFORE UPDATE ON spokane_golf.golfer_sessions
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.golfer_sessions_guard();

CREATE FUNCTION spokane_golf.outings_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF TG_OP = 'DELETE' THEN
      RAISE EXCEPTION 'outings cannot be deleted' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF OLD.status = 'final' THEN
      RAISE EXCEPTION 'cannot modify finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.outing_code IS DISTINCT FROM OLD.outing_code OR NEW.course_slug IS DISTINCT FROM OLD.course_slug
       OR NEW.created_by_golfer_id IS DISTINCT FROM OLD.created_by_golfer_id
       OR NEW.scoring_basis IS DISTINCT FROM OLD.scoring_basis OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'outing id, tenant, code, course, creator, basis and created_at cannot change'
        USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF NEW.status = 'final' THEN
      NEW.finalized_at := now();
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER outings_guard BEFORE UPDATE OR DELETE ON spokane_golf.outings
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outings_guard();

-- Players: no changes or removals ever; joins only on an open outing, at most 8 players, serialized per outing.
CREATE FUNCTION spokane_golf.outing_players_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_status text;
  BEGIN
    IF TG_OP <> 'INSERT' THEN
      RAISE EXCEPTION 'outing players cannot be changed or removed' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.outing_status_for_guard(NEW.tenant_id, NEW.outing_id, true);
    IF v_status IS NULL THEN
      RETURN NEW; -- the outing foreign key rejects it
    END IF;
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot join a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF (SELECT count(*) FROM spokane_golf.outing_players p WHERE p.outing_id = NEW.outing_id) >= 8 THEN
      RAISE EXCEPTION 'an outing holds at most 8 players' USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER outing_players_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.outing_players
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_players_guard();

CREATE FUNCTION spokane_golf.outing_hole_scores_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record; v_status text;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF TG_OP = 'UPDATE' AND (NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.outing_id IS DISTINCT FROM OLD.outing_id
       OR NEW.golfer_id IS DISTINCT FROM OLD.golfer_id OR NEW.hole_number IS DISTINCT FROM OLD.hole_number) THEN
      RAISE EXCEPTION 'score tenant, outing, golfer and hole cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.outing_status_for_guard(v_row.tenant_id, v_row.outing_id);
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot modify scores on a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER outing_hole_scores_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.outing_hole_scores
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_hole_scores_guard();

CREATE FUNCTION spokane_golf.outing_games_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record; v_status text;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF TG_OP = 'UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.outing_id IS DISTINCT FROM OLD.outing_id OR NEW.game_kind IS DISTINCT FROM OLD.game_kind) THEN
      RAISE EXCEPTION 'game id, tenant, outing and kind cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.outing_status_for_guard(v_row.tenant_id, v_row.outing_id);
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot create, modify or delete games on a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER outing_games_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.outing_games
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_games_guard();

-- Snapshots and lines are written once, while the outing is open (the finalize transaction), and never changed.
CREATE FUNCTION spokane_golf.outing_snapshots_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_status text;
  BEGIN
    IF TG_OP <> 'INSERT' THEN
      RAISE EXCEPTION 'settlement snapshots cannot be changed or deleted' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.outing_status_for_guard(NEW.tenant_id, NEW.outing_id);
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot add a settlement to a finalized outing' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER outing_snapshots_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.outing_settlement_snapshots
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_snapshots_guard();

CREATE FUNCTION spokane_golf.outing_lines_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF TG_OP <> 'INSERT' THEN
      RAISE EXCEPTION 'settlement lines cannot be changed or deleted' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER outing_lines_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.outing_settlement_lines
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_lines_guard();

-- Deferred: at commit, every game in the snapshot sums to exactly zero cents.
CREATE FUNCTION spokane_golf.outing_lines_zero_sum() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_kind text; v_sum bigint;
  BEGIN
    SELECT l.game_kind, sum(l.net_cents) INTO v_kind, v_sum
      FROM spokane_golf.outing_settlement_lines l
     WHERE l.snapshot_id = NEW.snapshot_id AND l.game_kind = NEW.game_kind
     GROUP BY l.game_kind;
    IF v_sum <> 0 THEN
      RAISE EXCEPTION 'settlement lines for % must sum to zero cents (got %)', v_kind, v_sum
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
  END
  $fn$;
CREATE CONSTRAINT TRIGGER outing_lines_zero_sum AFTER INSERT ON spokane_golf.outing_settlement_lines
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION spokane_golf.outing_lines_zero_sum();

-- ---------------------------------------------------------------- privileges
-- New functions get PUBLIC EXECUTE by default; take it away, then grant the app exactly what it may call.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA spokane_golf FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA spokane_golf FROM PUBLIC;
GRANT EXECUTE ON FUNCTION spokane_golf.is_outing_creator(uuid, uuid), spokane_golf.is_outing_player(uuid, uuid),
  spokane_golf.is_outing_open(uuid, uuid), spokane_golf.outing_id_for_code(text),
  spokane_golf.can_read_snapshot(uuid, uuid), spokane_golf.is_snapshot_author(uuid, uuid),
  spokane_golf.auth_account_for_login(uuid, text), spokane_golf.auth_resolve_session(uuid, bytea) TO spokane_golf_app;

-- Profiles: the app never reads auth_subject or the legacy course_pass_number column (the pass ID lives in
-- golfer_accounts, readable only by its own golfer), and updates only the profile fields.
REVOKE SELECT, UPDATE ON spokane_golf.golfer_profiles FROM spokane_golf_app;
GRANT SELECT (id, tenant_id, display_name, handicap_index_tenths, created_at, home_course_slug, handicap_band, updated_at)
  ON spokane_golf.golfer_profiles TO spokane_golf_app;
GRANT UPDATE (display_name, handicap_index_tenths, home_course_slug, handicap_band, updated_at)
  ON spokane_golf.golfer_profiles TO spokane_golf_app;

GRANT SELECT, INSERT, UPDATE, DELETE ON spokane_golf.golfer_bag_clubs TO spokane_golf_app;
GRANT SELECT (tenant_id, golfer_id, email, course_pass_number, created_at) ON spokane_golf.golfer_accounts TO spokane_golf_app;
GRANT INSERT ON spokane_golf.golfer_accounts TO spokane_golf_app;
GRANT UPDATE (course_pass_number) ON spokane_golf.golfer_accounts TO spokane_golf_app;
GRANT SELECT (id, tenant_id, golfer_id, created_at, expires_at, revoked_at, last_seen_at) ON spokane_golf.golfer_sessions TO spokane_golf_app;
GRANT INSERT ON spokane_golf.golfer_sessions TO spokane_golf_app;
GRANT UPDATE (revoked_at, last_seen_at) ON spokane_golf.golfer_sessions TO spokane_golf_app;
GRANT SELECT, INSERT ON spokane_golf.outings, spokane_golf.outing_players, spokane_golf.outing_hole_scores,
  spokane_golf.outing_games, spokane_golf.outing_settlement_snapshots, spokane_golf.outing_settlement_lines TO spokane_golf_app;
GRANT UPDATE (status, finalized_at) ON spokane_golf.outings TO spokane_golf_app;
GRANT UPDATE (strokes, entered_by_golfer_id, entered_at) ON spokane_golf.outing_hole_scores TO spokane_golf_app;
GRANT UPDATE (stake_cents, enabled, skins_carryover, nassau_auto_press, updated_by_golfer_id, updated_at)
  ON spokane_golf.outing_games TO spokane_golf_app;

-- ---------------------------------------------------------------- row level security
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'spokane_golf' AND c.relkind = 'r'
             AND c.relname IN ('golfer_bag_clubs', 'golfer_accounts', 'golfer_sessions', 'outings', 'outing_players',
                               'outing_hole_scores', 'outing_games', 'outing_settlement_snapshots', 'outing_settlement_lines')
  LOOP
    EXECUTE format('ALTER TABLE spokane_golf.%I ENABLE ROW LEVEL SECURITY', r.relname);
    EXECUTE format('ALTER TABLE spokane_golf.%I FORCE ROW LEVEL SECURITY', r.relname);
  END LOOP;
END $$;

-- Bag: only the golfer reads or writes their own clubs.
CREATE POLICY bag_read ON spokane_golf.golfer_bag_clubs FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY bag_insert ON spokane_golf.golfer_bag_clubs FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY bag_update ON spokane_golf.golfer_bag_clubs FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY bag_delete ON spokane_golf.golfer_bag_clubs FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());

-- Accounts and sessions: only the golfer's own rows. No DELETE policy (and no DELETE grant): sessions are revoked, not removed.
CREATE POLICY account_read ON spokane_golf.golfer_accounts FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY account_insert ON spokane_golf.golfer_accounts FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY account_update ON spokane_golf.golfer_accounts FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());

CREATE POLICY session_read ON spokane_golf.golfer_sessions FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY session_insert ON spokane_golf.golfer_sessions FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id() AND revoked_at IS NULL);
CREATE POLICY session_update ON spokane_golf.golfer_sessions FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id());

-- Outings: the creator and players read; any signed-in golfer creates their own open outing; only the creator closes it.
CREATE POLICY outing_read ON spokane_golf.outings FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (created_by_golfer_id = spokane_golf.app_golfer_id() OR spokane_golf.is_outing_player(tenant_id, id)));
CREATE POLICY outing_insert ON spokane_golf.outings FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND status = 'open');
CREATE POLICY outing_update ON spokane_golf.outings FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id() AND status = 'open')
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY outing_delete ON spokane_golf.outings FOR DELETE
  USING (false);

-- Outing players: self-join is the point of an outing code. A signed-in golfer in the same tenant may add ONLY their
-- own row, and only to an open outing. Players read every row of their outing.
CREATE POLICY outing_player_read ON spokane_golf.outing_players FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (golfer_id = spokane_golf.app_golfer_id()
              OR spokane_golf.is_outing_creator(tenant_id, outing_id)
              OR spokane_golf.is_outing_player(tenant_id, outing_id)));
CREATE POLICY outing_player_insert ON spokane_golf.outing_players FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_outing_open(tenant_id, outing_id));
CREATE POLICY outing_player_update ON spokane_golf.outing_players FOR UPDATE
  USING (false) WITH CHECK (false);
CREATE POLICY outing_player_delete ON spokane_golf.outing_players FOR DELETE
  USING (false);

-- Scores: players of the outing read them all; a player writes their own; the creator may correct anyone's;
-- entered_by is always the caller; nothing changes once the outing is final.
CREATE POLICY outing_score_read ON spokane_golf.outing_hole_scores FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_outing_creator(tenant_id, outing_id) OR spokane_golf.is_outing_player(tenant_id, outing_id)));
CREATE POLICY outing_score_insert ON spokane_golf.outing_hole_scores FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND entered_by_golfer_id = spokane_golf.app_golfer_id()
              AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_outing_player(tenant_id, outing_id))
                   OR spokane_golf.is_outing_creator(tenant_id, outing_id))
              AND spokane_golf.is_outing_open(tenant_id, outing_id));
CREATE POLICY outing_score_update ON spokane_golf.outing_hole_scores FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_outing_player(tenant_id, outing_id))
              OR spokane_golf.is_outing_creator(tenant_id, outing_id))
         AND spokane_golf.is_outing_open(tenant_id, outing_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND entered_by_golfer_id = spokane_golf.app_golfer_id()
              AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_outing_player(tenant_id, outing_id))
                   OR spokane_golf.is_outing_creator(tenant_id, outing_id))
              AND spokane_golf.is_outing_open(tenant_id, outing_id));
CREATE POLICY outing_score_delete ON spokane_golf.outing_hole_scores FOR DELETE
  USING (false);

-- Games: players read; any player may configure while the outing is open.
CREATE POLICY outing_game_read ON spokane_golf.outing_games FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_outing_creator(tenant_id, outing_id) OR spokane_golf.is_outing_player(tenant_id, outing_id)));
CREATE POLICY outing_game_insert ON spokane_golf.outing_games FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND updated_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_outing_player(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id));
CREATE POLICY outing_game_update ON spokane_golf.outing_games FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND spokane_golf.is_outing_player(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND updated_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_outing_player(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id));
CREATE POLICY outing_game_delete ON spokane_golf.outing_games FOR DELETE
  USING (false);

-- Settlement: players read. The outing's creator writes one snapshot while the outing is open (the finalize step).
CREATE POLICY outing_snapshot_read ON spokane_golf.outing_settlement_snapshots FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_outing_creator(tenant_id, outing_id) OR spokane_golf.is_outing_player(tenant_id, outing_id)));
CREATE POLICY outing_snapshot_insert ON spokane_golf.outing_settlement_snapshots FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND computed_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_outing_creator(tenant_id, outing_id) AND spokane_golf.is_outing_open(tenant_id, outing_id));
CREATE POLICY outing_snapshot_update ON spokane_golf.outing_settlement_snapshots FOR UPDATE
  USING (false) WITH CHECK (false);
CREATE POLICY outing_snapshot_delete ON spokane_golf.outing_settlement_snapshots FOR DELETE
  USING (false);

CREATE POLICY outing_line_read ON spokane_golf.outing_settlement_lines FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id() AND spokane_golf.can_read_snapshot(tenant_id, snapshot_id));
CREATE POLICY outing_line_insert ON spokane_golf.outing_settlement_lines FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND spokane_golf.is_snapshot_author(tenant_id, snapshot_id));
CREATE POLICY outing_line_update ON spokane_golf.outing_settlement_lines FOR UPDATE
  USING (false) WITH CHECK (false);
CREATE POLICY outing_line_delete ON spokane_golf.outing_settlement_lines FOR DELETE
  USING (false);

COMMIT;
