# FYP-1 finalization

**Health-screen update — 1.1.10+13:** the consistency card, live driving context and diagnostic
graphs remain, with car/run selection. A score of 100 is green. The four detail
menus are removed and background refresh retains graph selection/zoom. See
[the current health-screen notes](health-final-2026-12-03.md).

**Current update — 3 December 2026, 1.1.6+9:** the latest saved run is explicitly
shown without falling back to an older score. Expanded offline Fit/Civic
injections and their limitations are documented in
[the current validation report](fyp1-validation-2026-12-03.md). The current
[panel script](fyp1-panel-script.txt) discloses unsupported comparisons and
synthetic interventions. The record below describes the earlier local delivery;
Git history records the subsequent authorized publication.

## Earlier local delivery — 2 December 2026

Application: **1.1.5+8**, local changes on top of `ac3cf7d`.
No GitHub push, Supabase connection or Supabase schema change was performed.
The deliverable is a baseline-consistency prototype, not certified mechanical
diagnosis or an engine-wear estimator.

## Shortcomings and their disposition

| Earlier shortcoming | Implemented response | Verification / remaining boundary |
| --- | --- | --- |
| Mixed CRLF/LF native exports failed import | Normalize line endings in the importer; preserve original files | Mixed-newline regression and all existing raw CSV replays |
| Same snapshot measurements produced different contexts when PID order changed | Versioned atomic snapshot replay after all same-timestamp PIDs arrive | Reversed-PID snapshot test; legacy references remain explicitly versioned |
| Re-importing the same CSV created another run | Canonical measurement fingerprint, stable account/car-scoped UUID, comparison against existing legacy/cloud copies | Reordered-column and numeric-format imports resolve to one recording; another car stays separate |
| Model policy depended on a vehicle make/model name | New references choose MAF or engine-load capability from available readings | No vehicle-name branch in the new policy; frozen legacy evaluators retained by version |
| A very short first trace could hide MAF capability | Valid MAF presence selects capability while collection can still change policy; readiness remains independently gated | One-reading MAF regression confirms collecting, never false completion |
| Missing MAF was replaced by a weak temperature-only score | New engine-load regression from RPM, speed, throttle and acceleration | Real Fit/Civic replay; no fabricated MAF or forced temperature health score |
| Engine load could define its own comparison context | Load-model groups depend on speed; model predictors exclude observed load | Injection test proves load changes do not change their own predictors/groups |
| One linear model was assumed best | Compare ridge, context median and bounded nearest-neighbour median using checking MAE | Per-group selected method and errors are saved; no GPU required |
| Neighbour ties could depend on source ordering | Include all equal-distance neighbours at the 15-neighbour boundary | Reversed-prototype order test |
| Broad tolerances could produce a reassuring 100 | New load comparisons require checking MAE <=10 pp and tolerance <=25 pp to contribute to scores | Uncertain comparisons are explicitly unassessed; these are engineering resolution limits, not validated fault thresholds |
| New model could silently replace an existing reference | Explicit in-app rebuild; archive old state, coefficients and reports in existing local JSON storage | Rebuild integration test retains every raw row and keeps later drives out of training |
| Import order affected reference selection | Analyze the saved backlog chronologically by recording time | Reverse-imported four-day integration test |
| Processing historical CSVs used the installation date as the reference boundary | Freeze at the last reference sample time for imported/restored history | Earlier imported fitting/checking dates and a later assessment day produce separate reports |
| A failed rebuild could block the diagnostics queue | Preserve the original error while recovering the work queue | Rejected cross-account rebuild followed by successful analysis |
| Uncertain or unsupported data could be mistaken for healthy | Clear limited-monitoring state, coverage and score withholding | Daily minimum remains 300 assessed seconds and 80% coverage |

## Models and numerical policies

Existing frozen airflow references retain their previous evaluator, inputs,
coefficients, thresholds and persistence. The three previously assessed Nov 14
Yaris drives reproduce identical predictions, coverage and events.

New references use `BaselineContextEvaluator` with a versioned policy identifier.
MAF-present histories use an airflow reference; missing-MAF histories use engine
load. Missing values are unavailable, never substituted with zero. New load
comparisons use coarse idle/city/highway groups independent of their target.
The input vector is intercept, RPM/3000, speed/120, throttle/100 and acceleration.

Load candidates are regularized linear regression (ridge, 0.2), a group median,
and a local median over at least 15 nearest reference observations. Equal-distance
ties are included. Feature scales are learned from fitting observations with
numerical floors. Up to 1,000 chronological prototypes per group bound memory.
Selection uses checking-day MAE. Thresholds use the checking absolute-residual
99th percentile with a 10 pp floor; three consecutive same-direction five-second
windows are required. A model with checking MAE >10 pp or threshold >25 pp is
retained for provenance but cannot contribute to an event or a daily score.

These policies describe a prototype's resolution and conservatism. They do not
establish a statistical confidence level, a false-positive guarantee or diagnostic
accuracy. Regression uses measured sensor targets, but no mechanical-fault class
labels are used. Nearest-neighbour median aggregation is our Dart implementation,
not scikit-learn's default mean regressor.

## What existing users should do

Install the final APK as an update without uninstalling. App identity and local
SQLite tables are preserved. Android requires the same signing certificate.
Never uninstall to get around a signature mismatch without first exporting data.

An existing frozen Yaris/airflow reference continues unchanged. Users with an old
temperature-only reference can open Vehicle Health and choose **Rebuild with
updated model**. The dialog explains the scope. Their previous reference and
reports are archived locally; only the earlier reference history can train the
replacement. New references use the new policy automatically. A new phone must
still sign in to the same account, select the same car and restore its recordings.

CSV imports can calibrate locally before cloud upload. They stay account/car
scoped and pending upload, with historical ECU evidence explicitly unverified.
Known ECU fault evidence still excludes training. No Supabase migration is needed.

## What cannot be resolved by changing software

- The existing Civic subset has no unused later drive after the production
  calibration gate completes. It demonstrates calibration and abstention, not
  independently validated future-drive detection.
- Fit moving-condition and Civic load comparisons remain too broad in these
  exports. The safeguard withholds them instead of relaxing thresholds or
  certifying a car as healthy. A completed reference does not guarantee a score.
- iOS snapshot timestamps do not reveal each PID's actual acquisition time.
  Stored zero latency is a placeholder. Software cannot recover missing timing.
- Suspect source values and unrecorded gear, AC, gradient, temperature and driver
  effects limit interpretation. No independent healthy inspection or fault labels
  were supplied. All-season generalization and mechanical relevance are unproven.
- A synthetic offset demonstrates response to a specified signal intervention.
  It is not a real fault, a measured wear percentage or independent repeated-car
  evidence. Do not stage a physical obstruction as its cause.
- No connected phone or authenticated live-backend workflow was available for
  this final pass. Unit/integration tests and an APK build do not replace them.

These are documented evidence boundaries; they are not reported as solved or
passed. The justified FYP-1 claim is demonstrated personal-reference deviation
detection for tested Yaris conditions, generic sensor-dependent infrastructure,
and explicit refusal to score unsupported or unreliable comparisons.

## Reproducible evidence

- Full test log: `D:/FYP/.task-cache/fyp1-finalize-full-tests.log`.
- Final replay/UI log: `D:/FYP/.task-cache/fyp1-finalized-policy-final.log`.
- Analysis: `D:/FYP/.task-cache/fyp1-finalize-analysis.log`.
- APK build: `D:/FYP/.task-cache/fyp1-final-debug-build.log`.
- Detailed private replay results: `ml/output/fyp1-final-audit-2026-12-02/finalized-policy-results.json`.
- Final PDF, APK, hashes and delivery manifest:
  `D:/FYP/artifacts/fyp1-finalized-2026-12-02/`.

The local experiment harness and its source hash records are retained alongside
the results. The repository's normal `flutter test` suite covers synthetic fixtures;
the private real-recording harness is separate. See the final PDF/manifest for
completed counts rather than treating optional skipped checks as passes.

Nearest-neighbour regression background:
https://scikit-learn.org/stable/modules/neighbors.html#regression

Chronological evaluation and leakage:
https://scikit-learn.org/stable/common_pitfalls.html
