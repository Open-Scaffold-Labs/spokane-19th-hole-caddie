-- 0005_check_final_outings_have_snapshot.sql
-- CTO STD-63 approval follow-up (non-blocking S3): 0004 added a trigger so an outing cannot become 'final' without a
-- settlement snapshot, but a trigger only checks new inserts and updates. A row that was already 'final' without a
-- snapshot under 0003 would stay. This forward-only migration checks the rows that already exist and fails clearly,
-- naming how many and which outings, so an operator can fix them before going on. It changes no table and no data.
-- Not re-runnable in the sense that a second apply is harmless (it only re-checks); it is safe to apply once.

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls)) THEN
    RAISE EXCEPTION 'spokane_golf migrations must run as a superuser or BYPASSRLS role (current_user %)', current_user;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'spokane_golf'::regnamespace AND proname = 'finalize_outing') THEN
    RAISE EXCEPTION 'apply 0004 first';
  END IF;
END $$;

DO $$
DECLARE
  v_count integer;
  v_ids   text;
BEGIN
  SELECT count(*), string_agg(o.outing_code || ' (' || o.id || ')', ', ' ORDER BY o.outing_code)
    INTO v_count, v_ids
    FROM spokane_golf.outings o
   WHERE o.status = 'final'
     AND NOT EXISTS (SELECT 1 FROM spokane_golf.outing_settlement_snapshots s
                      WHERE s.tenant_id = o.tenant_id AND s.outing_id = o.id);
  IF v_count > 0 THEN
    RAISE EXCEPTION 'migration 0005 refused: % finalized outing(s) have no settlement snapshot: %. Repair or remove them, then apply 0005 again', v_count, v_ids
      USING ERRCODE = 'check_violation';
  END IF;
END $$;

COMMIT;
