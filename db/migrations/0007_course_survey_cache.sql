-- 0007: course survey session cache and provider spend ledger (phase 8).
--
-- The survey provider's license allows real-time display with a session cache of up to 24 hours. We hold 20 for
-- margin, then purge. Payloads live only here and only until expires_at; the provider's responses are never written
-- to logs, never indexed, and never feed settlement math. course_survey_spend records what charged calls cost so the
-- monthly budget cap survives restarts. Cache misses cost nothing and are not recorded here.
--
-- Idempotent: safe to run again (same standard as 0006).

BEGIN;

CREATE TABLE IF NOT EXISTS spokane_golf.course_survey_cache (
  cache_key text PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES spokane_golf.golf_tenants(id) ON DELETE CASCADE,
  payload jsonb NOT NULL,
  attribution text NOT NULL DEFAULT '',
  cost_micros bigint NOT NULL DEFAULT 0 CHECK (cost_micros >= 0),
  fetched_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  CHECK (expires_at > fetched_at)
);
CREATE INDEX IF NOT EXISTS course_survey_cache_expiry ON spokane_golf.course_survey_cache (expires_at);

ALTER TABLE spokane_golf.course_survey_cache ENABLE ROW LEVEL SECURITY;
ALTER TABLE spokane_golf.course_survey_cache FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS course_survey_cache_tenant ON spokane_golf.course_survey_cache;
CREATE POLICY course_survey_cache_tenant ON spokane_golf.course_survey_cache
  USING (tenant_id = spokane_golf.app_tenant_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id());
GRANT SELECT, INSERT, UPDATE, DELETE ON spokane_golf.course_survey_cache TO spokane_golf_app;

CREATE TABLE IF NOT EXISTS spokane_golf.course_survey_spend (
  tenant_id uuid NOT NULL REFERENCES spokane_golf.golf_tenants(id) ON DELETE CASCADE,
  -- First day of the calendar month the spend belongs to.
  period date NOT NULL,
  spent_micros bigint NOT NULL DEFAULT 0 CHECK (spent_micros >= 0),
  PRIMARY KEY (tenant_id, period)
);

ALTER TABLE spokane_golf.course_survey_spend ENABLE ROW LEVEL SECURITY;
ALTER TABLE spokane_golf.course_survey_spend FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS course_survey_spend_tenant ON spokane_golf.course_survey_spend;
CREATE POLICY course_survey_spend_tenant ON spokane_golf.course_survey_spend
  USING (tenant_id = spokane_golf.app_tenant_id())
  WITH CHECK (tenant_id = spokane_golf.app_tenant_id());
GRANT SELECT, INSERT, UPDATE ON spokane_golf.course_survey_spend TO spokane_golf_app;

COMMIT;
