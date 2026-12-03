# FYP-1 validation and latest-run assessment — 3 December 2026

Release: **1.1.6+9**. Author: **MasabTahir732**. This supplements the
[2 December finalization record](fyp1-finalization.md); it does not erase earlier
failed experiments or establish real mechanical-fault accuracy.

## Changes completed

- The Vehicle Health screen now explicitly shows **Latest saved run**, its
  recording date/time, consistency score when justified, assessed duration,
  coverage and a link to its report. Recording time, not import/database ID,
  determines the latest run.
- A newer unavailable/pending result never inherits an older 100. Reference
  recordings show **Reference drive**, not a score against themselves.
- The daily card defaults to the latest day with a saved assessment, including
  an insufficient result. Earlier days remain available through history arrows.
  Daily aggregation and a single-run score are separately labelled.
- A whole-run assessment across midnight uses the same duration and coverage
  gates as daily scoring, rather than requiring each partial calendar day to
  qualify separately. Future observations do not contribute.
- The prior finalization's generic load baseline, archived rebuild, atomic
  snapshots, deterministic CSV identity and import chronology are included.
  Existing frozen Yaris references remain versioned and unchanged.
- A reusable private CSV injection runner is now repository source under
  `tool/validation/`. It produces machine-readable case results, skip reasons,
  source/model hashes and independent-versus-reused-data summaries.

## Actual Honda results

The unchanged policy predicts engine load from RPM, speed, throttle and
acceleration. Checking MAE selects ridge, context median or nearest-neighbour
median. Tolerances are the checking 99th percentile absolute error (minimum
10 percentage points). Three consecutive same-direction five-second exceedances
are required. Load comparisons with checking MAE >10 pp or tolerance >25 pp
cannot score or create events. These are provisional engineering gates, not
clinically/statistically established fault limits.

| Evidence stratum | Defined cases | Executed valid cases | New detections |
| --- | ---: | ---: | ---: |
| Fit: one unused later run | 42 | 34 | 4 |
| Fit: seven reference-period replays | 294 | 140 | 18 |
| Civic: six reference-period replays | 252 | 164 | 0 |
| Civic: unused later run | 0 | 0 | Not available |

Across both cars: **588 predefined cases, 338 executed, 250 skipped**.
Skips: 166 intervals outside their run, 82 interventions outside the legal
load range, and 2 interventions that changed no reading. These cases were not
silently clipped, counted as passes or omitted from the denominators.

The 34 valid cases on the unused Fit run comprise:

| Perturbation | Valid cases | New detections |
| --- | ---: | ---: |
| +/-10/20 pp steps, 5/60 seconds | 18 | 2 |
| +/-20 pp ramps, 120 seconds | 4 | 0 |
| Dropout, 60 seconds | 3 | 0 |
| Stuck reading, 60 seconds | 3 | 0 |
| Saturation to 1%, 60 seconds | 3 | 1 |
| Saturation to 99%, 60 seconds | 3 | 1 |

These are repeated interventions on **one** held-out recording, not 34
independent cars/drives. Dropout is a quality/coverage test, not a positive
mechanical-fault label. A stuck reading near the expected value need not cause
a residual event. No overall real-fault accuracy is available.

Fit's reliable comparison is idling: checking MAE **2.08 pp**, tolerance **10 pp**.
Its moving comparison has MAE **13.60 pp**, tolerance **55.69 pp**, and is withheld.
The untouched unused Fit run has **0 events**, **200.565 assessed seconds** out
of **2,855.565 seconds**, **7.02% coverage**, and **no numerical health score**.
125 of 174 executed Fit cases have no supported intervention windows; that
limitation remains in the results. At least three consecutive supported windows
exist in 33 Fit cases, including 9 on its unused run; support does not guarantee
that the specified change crosses the learned tolerance.

Civic's city/highway tolerances are **53.33/47.45 pp** with checking MAE
**7.96/13.77 pp**. Both comparisons fail the reliability gate. All **164 valid
Civic replay cases have zero supported scoring windows and zero detections**.
This verifies abstention and data flow; it does **not** validate Civic anomaly
detection. Its latest existing run helped establish the reference, so the app
shows **Reference drive**. No independent later Civic result was invented.

The compact numerical evidence is
[`fyp1-validation-results-2026-12-03.json`](fyp1-validation-results-2026-12-03.json).
Full case details remain under ignored `ml/output/fyp1-validation-2026-12-03/`.

## Yaris evidence preserved

The final private regression replays the three previously assessed Yaris runs
against the original frozen reference, checking all five targets' predictions,
coverage and events for exact equality. The existing model was not tuned using
the new Honda injections.

Historical MAF step results for 60-second injections were +2 g/s: **0/9**,
+4: **0/9**, +8: **3/9**, +12: **8/9**. These demonstrate sensitivity to some
larger sustained changes, not a general fault-detection success rate. The
previous 270 valid five-second multisignal spike checks produced no new target
events. Temperature/fuel-trim comparisons remain separate from the primary
airflow consistency score.

## Software checks

- Full Flutter regression suite: **282 passed; 2 optional tests skipped**.
- Final CSV replay, Yaris preservation, latest-run aggregation, rebuild and
  themed UI capture checks: **13 passed** (overlap with the full suite).
- Latest-run regressions cover chronology versus import ID, pending/corrupt/
  foreign/stale-reference reports, midnight, future data, reference exclusion
  and account/car scope. Integration confirms an injected later drive scores
  below 100 without entering training, including after an archived rebuild.
- UI checks cover 320/390/800 widths, 1.6x text scaling, calibration/ready/
  insufficient/uncertain states, history navigation and an older 100 with a
  newer unavailable result. Final screenshots use illustrative, labelled fixtures.
- Repository-wide analysis and APK metadata/signature checks are recorded in
  the delivery manifest. No connected-phone road acceptance was performed.

## Panel explanation and demonstration

> We built a per-vehicle reference-deviation system, not a fault classifier.
> It learns relationships between sensors under comparable operating conditions,
> preserves measurement quality, separates fitting/checking/later assessment,
> and requires persistent residuals. Yaris demonstrates some larger sustained
> deviations. The Honda experiment exposed unreliable moving-condition
> relationships, so the system refuses misleading scores. This negative result
> bounds the claim instead of being hidden.

1. Show the account, selected car, reference version, supported comparisons and
   actual latest saved run. Explain the score as baseline consistency, not wear.
2. On the laptop show the command in `tool/validation/README.md`, original/source
   hashes, frozen model hash and untouched versus injected case results.
3. Label the video **Recorded replay — synthetic injection**. Show both a
   detected sustained case and a missed/unsupported case. A raw shift does not
   identify a mechanical fault. Do not stage an intake obstruction as its cause.
4. Show Fit's limited coverage and Civic's reference/review state. Do not imply
   both Hondas have independently validated positive fault detection.
5. End with the tested boundary: a working end-to-end prototype with explicit
   uncertainty, limited cross-car detection evidence and no measured fault
   precision/recall. A panel can reasonably ask for stronger validation later.

## Remaining scientific and acceptance limits

No code change can reconstruct missing per-PID acquisition times, obtain
independent Civic holdout data, label a real fault, or remove unobserved gear,
road grade, AC and seasonal effects. They are not claimed solved. The supplied
Honda data does not justify reliable moving-condition health scoring. Supporting
that claim would require better evidence or a separately validated sensing/model
approach. This release does not relax gates to manufacture a desired percentage.

Android update preserves existing private data only with the same application
ID and signing certificate. Install the delivered APK **without uninstalling**;
check the selected account/car. Existing airflow users do not need a rebuild.
Old temperature-only references can explicitly rebuild; prior reference/history
is archived and later assessment drives remain outside training.

No raw CSV, credentials, Supabase schema changes, or private case-output folder
are part of the source publication. Commit history records publication status.
