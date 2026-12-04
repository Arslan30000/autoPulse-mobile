# Clean health screen — 1.1.8+11

This build supersedes the 1.1.7 demo presentation. It removes the illustrative
100 fallback and all corresponding Demo/illustrative labels and build flags.
Missing data no longer produces a placeholder number.

The main health card shows the selected run's baseline-consistency score and
date. The vehicle stays visible in the existing car selector. A saved-run
selector updates the score and diagnostic graph together; latest is the default.
Daily history retains date navigation and its original qualified daily scores.

Limited-evidence calculated scores retain a compact **Preview** source badge.
Its tooltip identifies reference replay or a limited-data comparison. Full
provenance remains under **Assessment details**. Reference replays are not
independent assessments; preview scores do not replace qualified daily results.

Coverage, compared duration and sensor names are no longer displayed on the
main card. Run metrics live under **Assessment details**; daily metrics under
**Day details**. Baseline explanations remain collapsed under **Baseline details**.
No scoring formula, calibration gate, measurement, cloud schema or saved result
was modified by this UI refinement.

Run assessments are generated from the same owner/car-scoped recording query
as latest-run assessment. A pending or unassessable selected run never inherits
another run's score or graph. Changing accounts resets run selection.

Verification covers selector/graph agreement, no illustrative scores when data
is absent, collapsed metrics, preview provenance, daily date navigation, cloud
reference reconstruction, and small-screen/large-text layouts. Phone and tablet
widget captures were inspected. Authenticated cloud and physical-phone checks
were not performed in this task.

Results: full regression **290 passed, two optional tests skipped**. The final
three health-presentation tests also pass, including the additional doubled-text
320/390/800 pixel check. Dart analysis reports no issues.

Build: `flutter build apk --debug --no-pub`.
Install as an in-place update over the previous same-signed APK, without
uninstalling. Changes remain local on `feature/health-preview-and-sync-ui`.
