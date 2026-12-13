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

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS spokane_golf;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'spokane_golf_app') THEN
    CREATE ROLE spokane_golf_app NOLOGIN NOINHERIT NOBYPASSRLS;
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

CREATE TABLE spokane_golf.golfer_rounds (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL,
  course_id         uuid NOT NULL,
  owner_golfer_id   uuid NOT NULL,
  played_on         date NOT NULL,
  tee               text CHECK (tee IN ('blue', 'white', 'short-white', 'red')),
  competition_mode  boolean NOT NULL DEFAULT false,
  title             text NOT NULL DEFAULT '' CHECK (length(title) <= 120),
  created_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, course_id) REFERENCES spokane_golf.spokane_courses(tenant_id, id),
  FOREIGN KEY (tenant_id, owner_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

-- Who is playing in a round. Its policy never reads golfer_rounds, so policies cannot recurse.
CREATE TABLE spokane_golf.golfer_round_players (
  tenant_id            uuid NOT NULL,
  round_id             uuid NOT NULL,
  golfer_id            uuid NOT NULL,
  added_by_golfer_id   uuid NOT NULL,
  course_handicap      integer NOT NULL DEFAULT 0 CHECK (course_handicap BETWEEN -10 AND 54),
  PRIMARY KEY (round_id, golfer_id),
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
  FOREIGN KEY (round_id, golfer_id) REFERENCES spokane_golf.golfer_round_players(round_id, golfer_id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE
);

-- ---------------------------------------------------------------- 19th Hole games and the tab
CREATE TABLE spokane_golf.nassau_matches (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id              uuid NOT NULL,
  round_id               uuid NOT NULL,
  created_by_golfer_id   uuid NOT NULL,
  side_a_golfer_ids      uuid[] NOT NULL CHECK (cardinality(side_a_golfer_ids) BETWEEN 1 AND 2),
  side_b_golfer_ids      uuid[] NOT NULL CHECK (cardinality(side_b_golfer_ids) BETWEEN 1 AND 2),
  stake_cents            bigint NOT NULL CHECK (stake_cents BETWEEN 0 AND 100000),
  use_net                boolean NOT NULL DEFAULT true,
  auto_press             boolean NOT NULL DEFAULT false,
  status                 text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'final', 'void')),
  created_at             timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, round_id) REFERENCES spokane_golf.golfer_rounds(tenant_id, id) ON DELETE CASCADE,
  FOREIGN KEY (tenant_id, created_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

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
  FOREIGN KEY (tenant_id, created_by_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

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
  FOREIGN KEY (tenant_id, payer_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id),
  FOREIGN KEY (tenant_id, payee_golfer_id) REFERENCES spokane_golf.golfer_profiles(tenant_id, id)
);

CREATE INDEX ON spokane_golf.golfer_rounds (tenant_id, owner_golfer_id, played_on DESC);
CREATE INDEX ON spokane_golf.golfer_round_players (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.golfer_hole_scores (tenant_id, golfer_id);
CREATE INDEX ON spokane_golf.tab_settlements (tenant_id, payer_golfer_id);
CREATE INDEX ON spokane_golf.tab_settlements (tenant_id, payee_golfer_id);

-- ---------------------------------------------------------------- privileges
REVOKE ALL ON SCHEMA spokane_golf FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA spokane_golf FROM PUBLIC;
GRANT USAGE ON SCHEMA spokane_golf TO spokane_golf_app;
GRANT EXECUTE ON FUNCTION spokane_golf.app_tenant_id(), spokane_golf.app_golfer_id() TO spokane_golf_app;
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

-- Round players: you see rows for yourself or rows you added. (Self-contained: reads no other RLS table.)
CREATE POLICY player_read ON spokane_golf.golfer_round_players FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (golfer_id = spokane_golf.app_golfer_id() OR added_by_golfer_id = spokane_golf.app_golfer_id()));
CREATE POLICY player_write ON spokane_golf.golfer_round_players FOR ALL
  USING (tenant_id = spokane_golf.app_tenant_id() AND added_by_golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND added_by_golfer_id = spokane_golf.app_golfer_id());

-- Rounds: the owner, or any golfer listed as a player in the round.
CREATE POLICY round_read ON spokane_golf.golfer_rounds FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (owner_golfer_id = spokane_golf.app_golfer_id()
              OR EXISTS (SELECT 1 FROM spokane_golf.golfer_round_players p
                         WHERE p.round_id = golfer_rounds.id AND p.golfer_id = spokane_golf.app_golfer_id())));
CREATE POLICY round_insert ON spokane_golf.golfer_rounds FOR INSERT
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY round_update ON spokane_golf.golfer_rounds FOR UPDATE
  USING (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id());
CREATE POLICY round_delete ON spokane_golf.golfer_rounds FOR DELETE
  USING (tenant_id = spokane_golf.app_tenant_id() AND owner_golfer_id = spokane_golf.app_golfer_id());

-- Hole scores: visible and writable for anyone who can see the round (rounds policy applies inside EXISTS).
CREATE POLICY score_all ON spokane_golf.golfer_hole_scores FOR ALL
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = golfer_hole_scores.round_id))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND entered_by_golfer_id = spokane_golf.app_golfer_id()
              AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = golfer_hole_scores.round_id));

CREATE POLICY nassau_read ON spokane_golf.nassau_matches FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = nassau_matches.round_id));
CREATE POLICY nassau_write ON spokane_golf.nassau_matches FOR ALL
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = nassau_matches.round_id));

CREATE POLICY skins_read ON spokane_golf.skins_games FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = skins_games.round_id));
CREATE POLICY skins_write ON spokane_golf.skins_games FOR ALL
  USING (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id() AND created_by_golfer_id = spokane_golf.app_golfer_id()
              AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = skins_games.round_id));

-- The tab: payer and payee see and settle their own lines; round players can read the round's tab.
CREATE POLICY tab_read ON spokane_golf.tab_settlements FOR SELECT
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id()
              OR EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = tab_settlements.round_id)));
CREATE POLICY tab_write ON spokane_golf.tab_settlements FOR ALL
  USING (tenant_id = spokane_golf.app_tenant_id()
         AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id()))
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id()
              AND (payer_golfer_id = spokane_golf.app_golfer_id() OR payee_golfer_id = spokane_golf.app_golfer_id())
              AND EXISTS (SELECT 1 FROM spokane_golf.golfer_rounds r WHERE r.id = tab_settlements.round_id));

COMMIT;
