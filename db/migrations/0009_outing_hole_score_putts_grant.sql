-- 0009: let the API role write putts on the shared scorecard.
-- Forward-only. 0003 and 0006 grant UPDATE on spokane_golf.outing_hole_scores column by column, so the new putts
-- column from 0008 was not writable by spokane_golf_app and every score write failed with permission denied.
-- Row-level security is unchanged.

GRANT UPDATE (putts) ON spokane_golf.outing_hole_scores TO spokane_golf_app;
