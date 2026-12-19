# Swing Analysis • mobile review brief

**Brief for** the Spokane mobile app. Start at the Swing tab on both platforms or the existing Home shortcut.

**Role** Native product engineering, followed by independent mobile, coaching and accessibility review.

**Goal** Let the golfer record or import immediately. Review four motion checkpoints, see one suggested exercise, inspect the measurements, then compare with a saved swing. The example is an explicit choice.

**Context** The session model owns the review. The existing on-device pose extractors, event detector, local history and competition gate remain in use. The analysis presented in the studio comes from SwingStudy. The old report stays in the history format for compatibility. Its scoring and fault list do not drive this interface. The JSON export in the iOS history menu still includes legacy report data. Treat it as diagnostic material.

The studio measures projected angles and playback intervals. The rhythm display divides address-to-top time by top-to-return time. Step through actual pose observations with the playback arrows. A comparison can align two compatible traces at address, scale by observed torso size, level the axes, then adjust horizontal motion by at most eight percent using relative projected shoulder span. This is a visual guide only. It cannot recover an unseen view or prove a fault. It estimates camera roll from long, consistent background lines on both sides of the golfer. An unclear scene keeps the original axes. An uncertain view or unstable stance reference limits measurements and comparisons. The projection candidate in core is a geometry experiment. No validated model for reconstructing the centered view from an off-axis clip is included. Do not use that candidate in the interface or coaching until paired, independent recordings establish its error and coverage.

**Done when** both native builds pass the following checks on hardware. Attach evidence before marking the change ready for release.

1. Verify a fresh session offers record, import and files without camera permission prompts. Open the explicit sample and select each phase. Switch panels, rotate and fold. Confirm the phase survives and controls avoid the fold.
2. Record with permission granted, denied and interrupted. Confirm silent capture, a cancellable countdown and a duration cap. On Duo, check subject-facing countdown availability and withdrawal without losing the recording.
3. Review a standard clip and a longer video. Mark a second swing with Set start and Set end, rerun, and verify absolute clip timestamps. Scrub, slow playback, and verify original versus leveled marks. An incomplete video should retain manual review with no sample poses. Verify a corrupt file can be dismissed.
4. Try a clean vertical scene at ±7°, an empty background, a side view with one vertical, an open stance and a moving camera. Check unresolved geometry and mixed-view comparisons never invent new faults.
5. Compare two saved swings, toggle overlays and change the selected camera. Reopen old history. Delete one record with confirmation. Cancel during import and verify Competition Mode clears the session and blocks capture.
6. Test large text, screen readers, short displays, foreground recovery, storage pressure and local-only operation. Check that a temporary recording can be replayed before leaving the review and that starting over removes the working file. Gallery originals must remain intact.

**Do not** upload any clip or enable unvalidated physical estimates. Keep release and demo approvals separate. A single pass finds a primary swing. Other swings are selectable by time range. Automatic multi-golfer identity tracking and separate short-game classifiers need further validation.

**Return** the change set, build and test results, an implementation review, native UI recordings, and the outstanding validation list. Use the existing package tests, the Android core and app tests, the app debug build, the guardrail scan and the Xcode-generated simulator scheme.
