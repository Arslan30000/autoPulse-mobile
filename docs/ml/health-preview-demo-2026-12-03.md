# Health screen demo build — 3 December 2026

**Historical build:** superseded by [1.1.8+11](health-screen-2026-12-03.md),
which removes the illustrative fallback. The following records version 1.1.7.

Version **1.1.7+10**, branch `feature/health-preview-and-sync-ui`.

## What the number means

The main health card uses this order:

1. A qualified latest-run baseline-consistency score, when available.
2. An **Experimental preview** calculated from the latest run's available
   comparisons. This bypasses duration, coverage and model reliability gates for
   exploratory display. Reference drives explicitly say **reference replay**.
3. Only in builds made with `--dart-define=HEALTH_DEMO=true`, an illustrative
   **100**, visibly labelled **Demo · illustrative value**. This also appears
   while restoring, calibrating, loading, or when no car/data is selected.

The demo fallback does not write a result, train a model, complete calibration,
change the reference or alter the raw recordings. It is a UI demonstration, not
evidence of health or detection performance. Standard builds omit the fallback.
Daily history continues to show qualified results separately.

## Why Honda's score was unavailable

This was not simply a rendering defect or a short-run limit. Civic's available
drives were used for the reference; its load models also failed the configured
resolution gates. Fit's qualified comparisons covered too little of the latest
drive. A trustworthy qualified score remains unavailable in these cases.

Local replay of the existing CSVs produced exploratory scores of **100** for
both cars: Fit compared approximately 44 minutes / 93% of its latest run;
Civic approximately 12 minutes / 82%, using reference replay. Both use uncertain
load models. These are relaxed comparisons, not new accuracy measurements or
independent fault-detection successes. Raw input files were unchanged.

The prior injection results and their limitations remain unchanged in
[the validation report](fyp1-validation-2026-12-03.md).

## Restoration and readability

- Fetch the complete account recording manifest before building references.
- Restore the selected car's complete chronological history before other cars.
  Publish its reconstructed baseline without waiting for every car to finish.
- Verify cached car, sample count and recording times. Retain local measurements
  and surface mismatches rather than silently accepting a different cloud copy.
- Block reference training past a missing earlier drive for the same car.
- Retain account ownership checks; clear prior-account progress on account change.
- Handle authentication stream errors without unhandled exceptions.
- Show restoration progress separately from calibration readiness.
- Collapse long explanations; keep learned conditional bands available under
  **Learned baseline**. Preview and demo labels remain visible beside the number.
- Add horizontal pinch/pan, zoom buttons and reset to diagnostic graphs. Keep
  axis labels readable, selector labels clear and measured gaps intact.

No Supabase schema change or authenticated live cloud test was performed. Account
restoration was checked using automated local fixtures; a real account/network
check remains a device verification step.

## Verification

- Dart analysis: no issues.
- Demo-specific widget tests: unavailable states retain a labelled number;
  calculated values take priority; a missing account/car is handled.
- Normal regression suite: **288 passed, five optional tests skipped** before
  the final ring-sizing adjustment. Focused normal UI tests were repeated after
  that adjustment. Strict scoring and ownership checks remain unchanged.
- Demo-specific tests: **four passed**, including 320/390/800 pixel layouts
  with doubled text. A discovered score-ring overflow was fixed by fitting the
  complete number and caption inside the ring.
- Graph tests cover 320, 390 and 800 pixel widths, 2× text, two-finger pinch,
  button zoom/reset and measurement/gap preservation.
- Calibration and experimental-preview layouts were captured and inspected.
- Cloud reconstruction tests cover a missing earlier recording, fresh-device
  reconstruction and account isolation.
- Local Fit/Civic CSV integration replay verifies an experimental result without
  changing raw inputs or manufacturing a qualified daily score.

Install this APK as an update over the existing app. Keep the same package and
debug signing key; do not uninstall if you want to retain local recordings.

For a panel demonstration, say: **“This is the health-screen presentation. A
Demo label means an illustrative value; Experimental preview means a limited
comparison. Neither is a validated mechanical-health or accuracy result.”**
