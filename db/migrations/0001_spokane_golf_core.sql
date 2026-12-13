-- 0001_spokane_golf_core.sql
-- Spokane 19th Hole & Caddie: core golfer + course schema (STD-63).
--
-- Rules this file follows:
--   * Native relational Postgres tables. No SQLite, no JSON snapshot blobs, no gcos_app_snapshot.
--     The only JSONB columns hold OpenStreetMap line geometry and source provenance.
--   * Forward-only: never edit this file after it ships; add 0003_... instead. There are no down migrations.
--   * Every table has ENABLE + FORCE ROW LEVEL SECURITY. Policies key on the signed session context:
--     the API server verifies the golfer's signed session token, then (inside each transaction) runs
--       SELECT set_config('app.tenant_id', '<tenant uuid>', true), set_config('app.golfer_id', '<golfer uuid>', true);
--     Missing context means no rows (fail closed). The app role has no BYPASSRLS.
--   * Money is integer cents (bigint), never numeric/float.
--   * Courses are locked to the four City of Spokane municipal courses by CHECK constraint.
--   * Round membership, score writes, games and the tab are authorized at the database boundary, not in the app:
--     only a round's owner adds or removes players; a golfer writes only their own scores (the owner may correct any);
--     a finalized round, a finalized or voided game and a settled tab line can never be changed or deleted
--     (RLS USING clauses plus BEFORE triggers that raise, so even a session that bypasses RLS cannot do it).
--   * Cross-table RLS checks go through small SECURITY DEFINER helpers (SET search_path = '', schema-qualified,
--     EXECUTE revoked from PUBLIC) so policies never recurse. Those helpers must read past FORCE ROW LEVEL SECURITY,
--     so this migration must run as a superuser or a BYPASSRLS role; the preflight below refuses anything else.

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS spokane_golf;

-- Preflight 1: the migration owner owns the SECURITY DEFINER RLS helpers, which must see past FORCE RLS.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'spokane_golf migrations must run as a superuser or BYPASSRLS role (current_user %)', current_user;
  END IF;
END $$;

-- Preflight 2: the app role. Create it without BYPASSRLS; if it already exists, refuse to continue when it is a
-- superuser or has BYPASSRLS, because row level security would silently not apply to it.
DO $$
DECLARE v_role record;
BEGIN
  SELECT rolsuper, rolbypassrls INTO v_role FROM pg_roles WHERE rolname = 'spokane_golf_app';
  IF NOT FOUND THEN
    CREATE ROLE spokane_golf_app NOLOGIN NOINHERIT NOBYPASSRLS;
  ELSIF v_role.rolsuper OR v_role.rolbypassrls THEN
    RAISE EXCEPTION 'spokane_golf_app must not be SUPERUSER or BYPASSRLS (rolsuper=%, rolbypassrls=%)',
      v_role.rolsuper, v_role.rolbypassrls;
  END IF;
END $$;

-- Session context helpers. NULL (no rows) when the server has not set the context.
CREATE OR REPLACE FUNCTION spokane_golf.app_tenant_id() RETURNS uuid
  LANGUAGE sql STABLE PARALLEL SAFE
  AS $fn$ SELECT NULLIF(current_setting('app.tenant_id', true), '')::uuid $fn$;

CREATE OR REPLACE FUNCTION spokane_golf.app_golfer_id() RETURNS uuid
  LANGUAGE sql STABLE PARALLEL SAFE
  AS $fn$ SELECT NULLIF(current_setting('app.golfer_id', true), '')::uuid $fn$;

-- ---------------------------------------------------------------- tenants
CREATE TABLE spokane_golf.golf_tenants (
  id          uuid PRIMARY KEY,
  slug        text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9-]{3,64}$'),
  name        text NOT NULL CHECK (length(name) BETWEEN 1 AND 200),
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------- course reference data (per tenant, read-only to the app)
CREATE TABLE spokane_golf.spokane_courses (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id           uuid NOT NULL REFERENCES spokane_golf.golf_tenants(id),
  slug                text NOT NULL CHECK (slug IN ('downriver', 'esmeralda', 'indian-canyon', 'creek-at-qualchan')),
  name                text NOT NULL,
  display_name        text NOT NULL,
  city_par            integer NOT NULL CHECK (city_par BETWEEN 54 AND 80),
  city_yards          integer NOT NULL CHECK (city_yards BETWEEN 1000 AND 9000),
  address             text NOT NULL,
  pro_shop_phone      text NOT NULL,
  city_source_url     text NOT NULL CHECK (city_source_url LIKE 'https://my.spokanecity.org/golf/%'),
  osm_element_type    text NOT NULL CHECK (osm_element_type IN ('way', 'relation')),
  osm_element_id      bigint NOT NULL,
  osm_timestamp       timestamptz,
  retrieved_on        date NOT NULL,
  provenance          jsonb NOT NULL DEFAULT '{}'::jsonb,
  UNIQUE (tenant_id, slug),
  UNIQUE (tenant_id, id)
);

CREATE TABLE spokane_golf.spokane_course_tees (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL,
  course_id      uuid NOT NULL,
  tee            text NOT NULL CHECK (tee IN ('blue', 'white', 'short-white', 'red')),
  gender         text NOT NULL CHECK (gender IN ('men', 'women')),
  course_rating  numeric(4,1) NOT NULL CHECK (course_rating BETWEEN 50.0 AND 85.0),
  slope          integer NOT NULL CHECK (slope BETWEEN 55 AND 155),
  source_url     text NOT NULL,
  UNIQUE (course_id, tee, gender),
  FOREIGN KEY (tenant_id, course_id) REFERENCES spokane_golf.spokane_courses(tenant_id, id)
);

CREATE TABLE spokane_golf.spokane_course_holes (
  id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id                uuid NOT NULL,
  course_id                uuid NOT NULL,
  hole_number              integer NOT NULL CHECK (hole_number BETWEEN 1 AND 18),
  -- NULL means no allowed source publishes it yet (waiting on the City scorecard).
  par                      integer CHECK (par BETWEEN 3 AND 6),
  par_source               text CHECK (par_source IN ('city-scorecard', 'openstreetmap-cross-checked-city-total', 'openstreetmap-unconfirmed')),
  handicap                 integer CHECK (handicap BETWEEN 1 AND 18),
  handicap_source          text CHECK (handicap_source IN ('city-scorecard')),
  osm_way_id               bigint,
  osm_line_yards           integer CHECK (osm_line_yards BETWEEN 1 AND 800),
  tee_lat                  numeric(10,7) CHECK (tee_lat BETWEEN 47.5 AND 47.8),
  tee_lon                  numeric(11,7) CHECK (tee_lon BETWEEN -117.6 AND -117.3),
  green_lat                numeric(10,7) CHECK (green_lat BETWEEN 47.5 AND 47.8),
  green_lon                numeric(11,7) CHECK (green_lon BETWEEN -117.6 AND -117.3),
  tee_elevation_ft         numeric(7,1),
  green_elevation_ft       numeric(7,1),
  elevation_delta_ft       numeric(6,1),
  plays_like_delta_yd      integer,
  osm_geometry             jsonb,
  needs_city_confirmation  text[] NOT NULL DEFAULT '{}',
  provenance               jsonb NOT NULL DEFAULT '{}'::jsonb,
  UNIQUE (course_id, hole_number),
  UNIQUE (course_id, handicap),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, course_id) REFERENCES spokane_golf.spokane_courses(tenant_id, id),
  CHECK ((par IS NULL) = (par_source IS NULL)),
  CHECK ((handicap IS NULL) = (handicap_source IS NULL)),
  CHECK (osm_geometry IS NULL OR (osm_geometry->>'type') = 'LineString'),
  CHECK (elevation_delta_ft IS NULL OR elevation_delta_ft = green_elevation_ft - tee_elevation_ft),
  CHECK (plays_like_delta_yd IS NULL OR plays_like_delta_yd = round(elevation_delta_ft / 3.0)::integer)
);

-- Scorecard yardage per hole per tee. Empty until the City scorecard confirms each number.
CREATE TABLE spokane_golf.spokane_course_hole_yardages (
  tenant_id    uuid NOT NULL,
  hole_id      uuid NOT NULL,
  tee          text NOT NULL CHECK (tee IN ('blue', 'white', 'short-white', 'red')),
  yards        integer NOT NULL CHECK (yards BETWEEN 50 AND 700),
  source_url   text NOT NULL,
  PRIMARY KEY (hole_id, tee),
  FOREIGN KEY (tenant_id, hole_id) REFERENCES spokane_golf.spokane_course_holes(tenant_id, id)
);

-- ---------------------------------------------------------------- golfers
CREATE TABLE spokane_golf.golfer_profiles (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL REFERENCES spokane_golf.golf_tenants(id),
  auth_subject           text NOT NULL,
  display_name           text NOT NULL CHECK (length(display_name) BETWEEN 1 AND 80),
  handicap_index_tenths  integer CHECK (handicap_index_tenths BETWEEN -100 AND 540),
  course_pass_number     text,
  created_at             timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, auth_subject),
  UNIQUE (tenant_id, id)
);

-- A round is 'open' while it is being played and 'final' once the owner closes it. A final round is immutable.
CREATE TABLE spokane_golf.golfer_rounds (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL,
  course_id         uuid NOT NULL,
  owner_golfer_id   uuid NOT NULL,
  played_on         date NOT NULL,
  tee               text CHECK (tee IN ('blue', 'white', 'short-white', 'red')),
  competition_mode  boolean NOT NULL DEFAULT false,
  title             text NOT NULL DEFAULT '' CHECK (length(title) <= 120),
  status            text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'final')),
  finalized_at      timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  CHECK ((status = 'final') = (finalized_at IS NOT NULL)),
  FOREIGN KEY (tenant_id, course_id) REFERENCES spokane_golf.spokane_courses(tenant_id, id),
  FOREIGN KEY (tenant_id, owner_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- Who is playing in a round. Only the round owner adds, changes or removes players (see player_* policies).
CREATE TABLE spokane_golf.golfer_round_players (
  tenant_id            uuid NOT NULL,
  round_id             uuid NOT NULL,
  golfer_id            uuid NOT NULL,
  added_by_golfer_id   uuid NOT NULL,
  course_handicap      integer NOT NULL DEFAULT 0 CHECK (course_handicap BETWEEN -10 AND 54),
  PRIMARY KEY (round_id, golfer_id),
  -- Target for the composite "is a player in this round" foreign keys below.
  UNIQUE (tenant_id, round_id, golfer_id),
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id),
  FOREIGN KEY (tenant_id, added_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE TABLE spokane_golf.golfer_hole_scores (
  tenant_id            uuid NOT NULL,
  round_id             uuid NOT NULL,
  golfer_id            uuid NOT NULL,
  hole_number          integer NOT NULL CHECK (hole_number BETWEEN 1 AND 18),
  strokes              integer NOT NULL CHECK (strokes BETWEEN 1 AND 15),
  entered_by_golfer_id uuid NOT NULL,
  entered_at           timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (round_id, golfer_id, hole_number),
  FOREIGN KEY (tenant_id, round_id, golfer_id)
    REFERENCES spokane_golf.golfer_round_players(tenant_id, round_id, golfer_id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, entered_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- ---------------------------------------------------------------- 19th Hole games and the tab
-- Game status: 'open' while playing; 'final' and 'void' are terminal and immutable.
CREATE TABLE spokane_golf.nassau_matches (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL,
  round_id               uuid NOT NULL,
  created_by_golfer_id   uuid NOT NULL,
  -- Every side member must be a player in the round (validated by spokane_golf.nassau_matches_guard()).
  side_a_golfer_ids      uuid[] NOT NULL CHECK (cardinality(side_a_golfer_ids) BETWEEN 1 AND 2 AND array_ndims(side_a_golfer_ids) = 1),
  side_b_golfer_ids      uuid[] NOT NULL CHECK (cardinality(side_b_golfer_ids) BETWEEN 1 AND 2 AND array_ndims(side_b_golfer_ids) = 1),
  stake_cents            bigint NOT NULL CHECK (stake_cents BETWEEN 0 AND 100000),
  use_net                boolean NOT NULL DEFAULT true,
  auto_press             boolean NOT NULL DEFAULT false,
  status                 text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'final', 'void')),
  created_at             timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, round_id, created_by_golfer_id)
    REFERENCES spokane_golf.golfer_round_players(tenant_id, round_id, golfer_id)
);

-- Skins is played by every player in the round, so it has no participant list of its own.
CREATE TABLE spokane_golf.skins_games (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL,
  round_id               uuid NOT NULL,
  created_by_golfer_id   uuid NOT NULL,
  skin_value_cents       bigint NOT NULL CHECK (skin_value_cents BETWEEN 0 AND 100000),
  carryover              boolean NOT NULL DEFAULT true,
  use_net                boolean NOT NULL DEFAULT true,
  status                 text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'final', 'void')),
  created_at             timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, round_id, created_by_golfer_id)
    REFERENCES spokane_golf.golfer_round_players(tenant_id, round_id, golfer_id)
);

-- A tab line is between two players of the round. Once settled_at is set it can never change or be deleted.
CREATE TABLE spokane_golf.tab_settlements (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id          uuid NOT NULL,
  round_id           uuid NOT NULL,
  payer_golfer_id    uuid NOT NULL,
  payee_golfer_id    uuid NOT NULL,
  amount_cents       bigint NOT NULL CHECK (amount_cents > 0 AND amount_cents <= 10000000),
  source_game        text NOT NULL CHECK (source_game IN ('nassau', 'skins', 'other')),
  note               text NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  settled_at         timestamptz,
  created_at         timestamptz NOT NULL DEFAULT now(),
  CHECK (payer_golfer_id <> payee_golfer_id),
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, round_id, payer_golfer_id)
    REFERENCES spokane_golf.golfer_round_players(tenant_id, round_id, golfer_id),
  FOREIGN KEY (tenant_id, round_id, payee_golfer_id)
    REFERENCES spokane_golf.golfer_round_players(tenant_id, round_id, golfer_id)
);

CREATE INDEX ON spokane_golf.golfer_rounds (tenant_id, owner_golfer_id, played_on DESC);
CREATE INDEX ON spokane_golf.golfer_rounds (tenant_id, course_id);
CREATE INDEX ON spokane_golf.golfer_round_players (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.golfer_hole_scores (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.golfer_hole_scores (tenant_id, round_id, golfer_id);
CREATE INDEX ON spokane_golf.nassau_matches (tenant_id, round_id);
CREATE INDEX ON spokane_golf.skins_games (tenant_id, round_id);
CREATE INDEX ON spokane_golf.tab_settlements (tenant_id, round_id);
CREATE INDEX ON spokane_golf.tab_settlements (tenant_id, payer_golfer_id);
CREATE INDEX ON spokane_golf.tab_settlements (tenant_id, payee_golfer_id);

-- ---------------------------------------------------------------- RLS helpers (SECURITY DEFINER, no recursion)
-- Each answers only for the caller's own signed session context (app.tenant_id / app.golfer_id), so they cannot be
-- used to probe other golfers or tenants. NULL context means false (fail closed).
CREATE FUNCTION spokane_golf.is_round_owner(p_tenant_id uuid, p_round_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.golfer_rounds r
      WHERE r.id = p_round_id AND r.tenant_id = p_tenant_id
        AND r.tenant_id = spokane_golf.app_tenant_id()
        AND r.owner_golfer_id = spokane_golf.app_golfer_id())
  $fn$;

CREATE FUNCTION spokane_golf.is_round_participant(p_tenant_id uuid, p_round_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.golfer_round_players p
      WHERE p.round_id = p_round_id AND p.tenant_id = p_tenant_id
        AND p.tenant_id = spokane_golf.app_tenant_id()
        AND p.golfer_id = spokane_golf.app_golfer_id())
  $fn$;

-- True only for an open round the caller can see (owner or player) in the caller's tenant.
CREATE FUNCTION spokane_golf.is_round_open(p_tenant_id uuid, p_round_id uuid) RETURNS boolean
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$
    SELECT EXISTS (
      SELECT 1 FROM spokane_golf.golfer_rounds r
      WHERE r.id = p_round_id AND r.tenant_id = p_tenant_id
        AND r.tenant_id = spokane_golf.app_tenant_id()
        AND r.status = 'open'
        AND (r.owner_golfer_id = spokane_golf.app_golfer_id()
             OR EXISTS (SELECT 1 FROM spokane_golf.golfer_round_players p
                        WHERE p.round_id = r.id AND p.tenant_id = r.tenant_id
                          AND p.golfer_id = spokane_golf.app_golfer_id())))
  $fn$;

-- Internal, for triggers only (no EXECUTE for the app): a round's status regardless of session context.
-- NULL when the round row is gone (a cascade from deleting an open round) or never existed.
CREATE FUNCTION spokane_golf.round_status_for_guard(p_tenant_id uuid, p_round_id uuid) RETURNS text
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
  AS $fn$ SELECT r.status FROM spokane_golf.golfer_rounds r WHERE r.id = p_round_id AND r.tenant_id = p_tenant_id $fn$;

-- ---------------------------------------------------------------- immutability and participant triggers
-- These fire for every role (including the migration owner and anything that bypasses RLS).
CREATE FUNCTION spokane_golf.golfer_rounds_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF OLD.status = 'final' THEN
      RAISE EXCEPTION 'cannot modify or delete finalized round' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.owner_golfer_id IS DISTINCT FROM OLD.owner_golfer_id OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'round id, tenant, owner and created_at cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF NEW.status = 'final' THEN
      NEW.finalized_at := now();
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER golfer_rounds_guard BEFORE UPDATE OR DELETE ON spokane_golf.golfer_rounds
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.golfer_rounds_guard();

CREATE FUNCTION spokane_golf.golfer_round_players_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record; v_status text;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF TG_OP = 'UPDATE' AND (NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.round_id IS DISTINCT FROM OLD.round_id
       OR NEW.golfer_id IS DISTINCT FROM OLD.golfer_id OR NEW.added_by_golfer_id IS DISTINCT FROM OLD.added_by_golfer_id) THEN
      RAISE EXCEPTION 'round player tenant, round, golfer and added_by cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.round_status_for_guard(v_row.tenant_id, v_row.round_id);
    IF v_status IS NULL THEN
      -- INSERT: the round foreign key rejects it. DELETE: cascade from deleting an open round.
      IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
      RETURN NEW;
    END IF;
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot change players on a finalized round' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN
      IF EXISTS (SELECT 1 FROM spokane_golf.nassau_matches m
                 WHERE m.tenant_id = OLD.tenant_id AND m.round_id = OLD.round_id
                   AND OLD.golfer_id = ANY (m.side_a_golfer_ids || m.side_b_golfer_ids)) THEN
        RAISE EXCEPTION 'golfer % is on a Nassau side in this round; remove the match first', OLD.golfer_id
          USING ERRCODE = 'foreign_key_violation';
      END IF;
      RETURN OLD;
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER golfer_round_players_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.golfer_round_players
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.golfer_round_players_guard();

CREATE FUNCTION spokane_golf.golfer_hole_scores_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record; v_status text;
  BEGIN
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF TG_OP = 'UPDATE' AND (NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.round_id IS DISTINCT FROM OLD.round_id
       OR NEW.golfer_id IS DISTINCT FROM OLD.golfer_id OR NEW.hole_number IS DISTINCT FROM OLD.hole_number) THEN
      RAISE EXCEPTION 'score tenant, round, golfer and hole cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.round_status_for_guard(v_row.tenant_id, v_row.round_id);
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot modify scores on a finalized round' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER golfer_hole_scores_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.golfer_hole_scores
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.golfer_hole_scores_guard();

-- Shared by nassau_matches and skins_games: terminal games are immutable; games on a finalized round are frozen.
CREATE FUNCTION spokane_golf.game_status_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  DECLARE v_row record; v_status text;
  BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.status IN ('final', 'void') THEN
      RAISE EXCEPTION 'cannot modify or delete finalized game' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN v_row := OLD; ELSE v_row := NEW; END IF;
    IF TG_OP = 'UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.round_id IS DISTINCT FROM OLD.round_id OR NEW.created_by_golfer_id IS DISTINCT FROM OLD.created_by_golfer_id) THEN
      RAISE EXCEPTION 'game id, tenant, round and creator cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    v_status := spokane_golf.round_status_for_guard(v_row.tenant_id, v_row.round_id);
    IF v_status = 'final' THEN
      RAISE EXCEPTION 'cannot create, modify or delete games on a finalized round' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END
  $fn$;

-- Nassau sides: no NULLs, no golfer twice (within or across sides), and every golfer is a player in the round.
CREATE FUNCTION spokane_golf.nassau_sides_guard() RETURNS trigger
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

CREATE TRIGGER nassau_matches_status_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.nassau_matches
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.game_status_guard();
CREATE TRIGGER nassau_matches_sides_guard BEFORE INSERT OR UPDATE ON spokane_golf.nassau_matches
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.nassau_sides_guard();
CREATE TRIGGER skins_games_status_guard BEFORE INSERT OR UPDATE OR DELETE ON spokane_golf.skins_games
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.game_status_guard();

-- Tab lines: settled lines are immutable; on an unsettled line only the note and settled_at may change
-- (to fix an amount or parties, delete the unsettled line and enter a new one).
CREATE FUNCTION spokane_golf.tab_settlements_guard() RETURNS trigger
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
  AS $fn$
  BEGIN
    IF OLD.settled_at IS NOT NULL THEN
      RAISE EXCEPTION 'cannot modify or delete settled tab' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.round_id IS DISTINCT FROM OLD.round_id OR NEW.payer_golfer_id IS DISTINCT FROM OLD.payer_golfer_id
       OR NEW.payee_golfer_id IS DISTINCT FROM OLD.payee_golfer_id OR NEW.amount_cents IS DISTINCT FROM OLD.amount_cents
       OR NEW.source_game IS DISTINCT FROM OLD.source_game OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'tab line amount, parties and round cannot change' USING ERRCODE = 'object_not_in_prerequisite_state';
    END IF;
    RETURN NEW;
  END
  $fn$;
CREATE TRIGGER tab_settlements_guard BEFORE UPDATE OR DELETE ON spokane_golf.tab_settlements
  FOR EACH ROW EXECUTE FUNCTION spokane_golf.tab_settlements_guard();

-- ---------------------------------------------------------------- privileges
REVOKE ALL ON SCHEMA spokane_golf FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA spokane_golf FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA spokane_golf FROM PUBLIC;
GRANT USAGE ON SCHEMA spokane_golf TO spokane_golf_app;
-- The app may call only the session-context helpers and the three policy helpers. Trigger functions and
-- round_status_for_guard() are not callable by the app.
GRANT EXECUTE ON FUNCTION spokane_golf.app_tenant_id(), spokane_golf.app_golfer_id(),
  spokane_golf.is_round_owner(uuid, uuid), spokane_golf.is_round_participant(uuid, uuid),
  spokane_golf.is_round_open(uuid, uuid) TO spokane_golf_app;
-- Course reference data is written only by migrations.
GRANT SELECT ON spokane_golf.golf_tenants, spokane_golf.spokane_courses, spokane_golf.spokane_course_tees,
  spokane_golf.spokane_course_holes, spokane_golf.spokane_course_hole_yardages TO spokane_golf_app;
GRANT SELECT, INSERT, UPDATE ON spokane_golf.golfer_profiles TO spokane_golf_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON spokane_golf.golfer_rounds, spokane_golf.golfer_round_players,
  spokane_golf.golfer_hole_scores, spokane_golf.nassau_matches, spokane_golf.skins_games,
  spokane_golf.tab_settlements TO spokane_golf_app;

-- ---------------------------------------------------------------- row level security (ENABLE + FORCE on every table)
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'spokane_golf' AND c.relkind = 'r'
  LOOP
    EXECUTE format('ALTER TABLE spokane_golf.%I ENABLE ROW LEVEL SECURITY', r.relname);
    EXECUTE format('ALTER TABLE spokane_golf.%I FORCE ROW LEVEL SECURITY', r.relname);
  END LOOP;
END $$;

-- Tenants and course reference data: read your own tenant. Writes need the migration session's tenant context.
CREATE POLICY tenant_read ON spokane_golf.golf_tenants FOR SELECT USING (id = spokane_golf.app_tenant_id());
CREATE POLICY tenant_seed ON spokane_golf.golf_tenants FOR ALL TO CURRENT_USER
  USING (id = spokane_golf.app_tenant_id()) WITH CHECK (id = spokane_golf.app_tenant_id());

CREATE POLICY course_read ON spokane_golf.spokane_courses FOR SELECT USING (tenant_id = spokane_golf.app_tenant_id());
CREATE POLICY course_seed ON spokane_golf.spokane_courses FOR ALL TO CURRENT_USER
  USING (tenant_id = spokane_golf.app_tenant_id()) WITH CHECK (tenant_id = spokane_golf.app_tenant_id());

CREATE POLICY tee_read ON spokane_golf.spokane_course_tees FOR SELECT USING (tenant_id = spokane_golf.app_tenant_id());
CREATE POLICY tee_seed ON spokane_golf.spokane_course_tees FOR ALL TO CURRENT_USER
  USING (tenant_id = spokane_golf.app_tenant_id()) WITH CHECK (tenant_id = spokane_golf.app_tenant_id());

CREATE POLICY hole_read ON spokane_golf.spokane_course_holes FOR SELECT USING (tenant_id = spokane_golf.app_tenant_id());
CREATE POLICY hole_seed ON spokane_golf.spokane_course_holes FOR ALL TO CURRENT_USER
  USING (tenant_id = spokane_golf.app_tenant_id()) WITH CHECK (tenant_id = spokane_golf.app_tenant_id());

CREATE POLICY yardage_read ON spokane_golf.spokane_course_hole_yardages FOR SELECT USING (tenant_id = spokane_golf.app_tenant_id());
CREATE POLICY yardage_seed ON spokane_golf.spokane_course_hole_yardages FOR ALL TO CURRENT_USER
  USING (tenant_id = spokane_golf.app_tenant_id()) WITH CHECK (tenant_id = spokane_golf.app_tenant_id());

-- Golfer profiles: anyone in the tenant can read names (for group games); only you can create or change your row.
CREATE POLICY profile_read ON spokane_golf.golfer_profiles FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id() AND spokane_golf.app_golfer_id() IS NOT NULL);
CREATE POLICY profile_insert ON spokane_golf.golfer_profiles FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND id = spokane_golf.app_golfer_id());
CREATE POLICY profile_update ON spokane_golf.golfer_profiles FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND id = spokane_golf.app_golfer_id());

-- Rounds: the owner or a listed player reads; only the owner writes, and only while the round is open.
CREATE POLICY round_read ON spokane_golf.golfer_rounds FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (owner_golfer_id = spokane_golf.app_golfer_id()
              OR spokane_golf.is_round_participant(tenant_id, id)));
CREATE POLICY round_insert ON spokane_golf.golfer_rounds FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id()
              AND status = 'open');
CREATE POLICY round_update ON spokane_golf.golfer_rounds FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id() AND status = 'open')
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY round_delete ON spokane_golf.golfer_rounds FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id() AND status = 'open');

-- Round players: you see your own row, and every row of a round you own or play in.
-- Only the round owner adds, changes or removes players, and only while the round is open (S1-1: no self-enrollment).
CREATE POLICY player_read ON spokane_golf.golfer_round_players FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (golfer_id = spokane_golf.app_golfer_id()
              OR spokane_golf.is_round_owner(tenant_id, round_id)
              OR spokane_golf.is_round_participant(tenant_id, round_id)));
CREATE POLICY player_insert ON spokane_golf.golfer_round_players FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND added_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_round_owner(tenant_id, round_id)
              AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY player_update ON spokane_golf.golfer_round_players FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND spokane_golf.is_round_owner(tenant_id, round_id)
         AND spokane_golf.is_round_open(tenant_id, round_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND spokane_golf.is_round_owner(tenant_id, round_id)
              AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY player_delete ON spokane_golf.golfer_round_players FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND spokane_golf.is_round_owner(tenant_id, round_id)
         AND spokane_golf.is_round_open(tenant_id, round_id));

-- Hole scores: every player (and the owner) of the round reads them. A golfer writes only their own score and the
-- owner may correct anyone's; entered_by is always the caller; nothing changes once the round is final (S1-2).
CREATE POLICY score_read ON spokane_golf.golfer_hole_scores FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_round_owner(tenant_id, round_id)
              OR spokane_golf.is_round_participant(tenant_id, round_id)));
CREATE POLICY score_insert ON spokane_golf.golfer_hole_scores FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND entered_by_golfer_id = spokane_golf.app_golfer_id()
              AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_round_participant(tenant_id, round_id))
                   OR spokane_golf.is_round_owner(tenant_id, round_id))
              AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY score_update ON spokane_golf.golfer_hole_scores FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_round_participant(tenant_id, round_id))
              OR spokane_golf.is_round_owner(tenant_id, round_id))
         AND spokane_golf.is_round_open(tenant_id, round_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND entered_by_golfer_id = spokane_golf.app_golfer_id()
              AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_round_participant(tenant_id, round_id))
                   OR spokane_golf.is_round_owner(tenant_id, round_id))
              AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY score_delete ON spokane_golf.golfer_hole_scores FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND ((golfer_id = spokane_golf.app_golfer_id() AND spokane_golf.is_round_participant(tenant_id, round_id))
              OR spokane_golf.is_round_owner(tenant_id, round_id))
         AND spokane_golf.is_round_open(tenant_id, round_id));

-- Games: round players read; the creator (a round player) writes only while the game and the round are open (S1-3).
CREATE POLICY nassau_read ON spokane_golf.nassau_matches FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_round_owner(tenant_id, round_id)
              OR spokane_golf.is_round_participant(tenant_id, round_id)));
CREATE POLICY nassau_insert ON spokane_golf.nassau_matches FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND status = 'open' AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY nassau_update ON spokane_golf.nassau_matches FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
         AND status = 'open' AND spokane_golf.is_round_open(tenant_id, round_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY nassau_delete ON spokane_golf.nassau_matches FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
         AND status = 'open' AND spokane_golf.is_round_open(tenant_id, round_id));

CREATE POLICY skins_read ON spokane_golf.skins_games FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (spokane_golf.is_round_owner(tenant_id, round_id)
              OR spokane_golf.is_round_participant(tenant_id, round_id)));
CREATE POLICY skins_insert ON spokane_golf.skins_games FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND status = 'open' AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY skins_update ON spokane_golf.skins_games FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
         AND status = 'open' AND spokane_golf.is_round_open(tenant_id, round_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND spokane_golf.is_round_open(tenant_id, round_id));
CREATE POLICY skins_delete ON spokane_golf.skins_games FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
         AND status = 'open' AND spokane_golf.is_round_open(tenant_id, round_id));

-- The tab: round players read the round's tab. Payer or payee enters a line (both must be round players, by FK) and
-- either may settle it; a settled line can never be changed, un-settled or deleted (S1-3). Lines may be entered after
-- the round is final, because settling up happens at the 19th hole.
CREATE POLICY tab_read ON spokane_golf.tab_settlements FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id()
              OR spokane_golf.is_round_owner(tenant_id, round_id)
              OR spokane_golf.is_round_participant(tenant_id, round_id)));
CREATE POLICY tab_insert ON spokane_golf.tab_settlements FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id())
              AND spokane_golf.is_round_participant(tenant_id, round_id));
CREATE POLICY tab_update ON spokane_golf.tab_settlements FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id())
         AND settled_at IS NULL)
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id())
              AND spokane_golf.is_round_participant(tenant_id, round_id));
CREATE POLICY tab_delete ON spokane_golf.tab_settlements FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id())
         AND settled_at IS NULL);

COMMIT;
