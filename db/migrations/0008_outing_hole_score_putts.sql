-- 0008: putts on the shared scorecard.
-- Forward-only. Adds a nullable putts column to spokane_golf.outing_hole_scores. Existing rows keep NULL putts.
-- Row-level security on the table is unchanged: policies are row-based and apply to the new column as they do to strokes.

ALTER TABLE spokane_golf.outing_hole_scores
  ADD COLUMN IF NOT EXISTS putts integer NULL
  CHECK (putts IS NULL OR putts BETWEEN 0 AND 10);

COMMENT ON COLUMN spokane_golf.outing_hole_scores.putts IS
  'Putts on this hole, when recorded. NULL when not recorded.';
