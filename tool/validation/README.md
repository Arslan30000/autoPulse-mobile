# Recorded-CSV synthetic validation

This explicit offline runner uses the **production Dart parser, feature replay,
calibrator, scorer and score aggregation**. It does not connect to Supabase,
alter a recording, inject into an ECU, or train on injected observations.

From the project root in PowerShell:

```powershell
$env:FYP_VALIDATION_DATA_ROOT = 'D:\FYP\autoPulse-mobile\data'
$env:FYP_VALIDATION_OUTPUT = 'ml/output/fyp1-validation-2026-12-03'
flutter test --no-pub tool/validation/recording_injection_test.dart --reporter expanded
```

The input root must contain `Honda_Fit` and `honda civic` CSV directories. Private
raw data is deliberately not committed. The regular CI suite runs public
synthetic fixtures; this private-data runner is invoked separately and fails
clearly if its input folders or a production-qualified reference are missing.

## Fixed protocol

1. Deduplicate byte-identical files in memory. Parse original timestamps,
   quality and sensor values. Replay runs chronologically.
2. Stop reference construction at the first prefix that meets the unchanged
   production gates. Earlier qualifying dates fit, later checking dates select
   models and tolerances. Freeze before testing any intervention.
3. Run the untouched control for every original recording. Strictly later,
   unused runs are `independent_later_run`. Other runs are explicitly
   `reference_period_replay`: valid software checks, **not independent accuracy**.
4. Define 42 cases per recording at offsets 120, 600 and 900 seconds: load steps
   of +/-10 and +/-20 percentage points for 5 or 60 seconds; +/-20 pp ramps over
   120 seconds; and 60-second dropout, stuck, 1% and 99% saturation cases.
5. Skip intervals outside the recording, unchanged interventions, and any shift
   producing a load outside 0..100. Never clip or replace missing values with zero.
6. Replay each modified **in-memory raw** recording through the same production
   functions. Numeric target interventions must preserve predictors and groups.
   Dropouts can invalidate snapshots and reduce coverage.
7. Record supported windows, existing overlapping control events, new events,
   detection delay, coverage and hypothetical replay score. Count only new
   events starting during the intervention and detected before its end plus one
   five-second window; a control event in the interval prevents detection credit.
8. Assert original source hashes and frozen model hashes are unchanged. Output
   full `results.json` and aggregate `summary.json` to the ignored output folder.

`deployed_score` is always null for reused reference/history recordings. Their
`assessment` is an explicitly hypothetical replay diagnostic, not an app result.
The score requires at least 300 assessed seconds and 80% coverage. Do not report
the number of successful assertions, all-case detection fraction, or checking
coverage as real mechanical-fault accuracy. Report each perturbation family and
independent/reused-data stratum separately, including unsupported and skipped cases.

Curated measured results and panel instructions:
[FYP-1 validation, 3 December](../../docs/ml/fyp1-validation-2026-12-03.md).

## Per-sensor regression experiments

`sensor_regression.py` trains a separate reference model for each recorded
signal. It uses the project’s original chronological splits, sets thresholds
on separate checking days, and reports prediction errors, alerts on untouched
drives and detections in paired synthetic replays. It requires NumPy, pandas
and scikit-learn. Run from the repository root.

```powershell
python tool/validation/sensor_regression.py --model ridge `
  --yaris-full ml/data/yaris-full `
  --honda-fit D:/FYP/autoPulse-mobile/ml/data/honda-fit `
  --honda-civic D:/FYP/autoPulse-mobile/ml/data/honda-civic `
  --out ml/output/direct-sensor-ridge
```

Use `--model boosted` for the histogram gradient-boosted reference. The other
choices are `polynomial-ridge`, `random-forest`, `xgboost`, `extra-trees`,
`svr`, and `huber`. Use a different output folder per model. The XGBoost
option also requires the `xgboost` module. The CPU-only package is sufficient.

All models use the same inputs and dates with fixed settings. Each calibrates
its own alert bands on the same checking drives. Supply `--intake-leak-cases`
with the earlier fault-informed CSV to include those two additional Civic
replays. Recordings and generated outputs remain local.

### Results on the Yaris, Fit and Civic

The eight models were compared on the same 10 held-out drives, 21
car-and-signal checks and 292 scorable synthetic bias cases. Mean error rank
is averaged across the 21 checks, with 1 as best, to avoid mixing different
units. Untouched drives were used as controls and had no confirmed fault
labels.

| Model | Lowest MAE checks | Mean MAE rank | Synthetic bias cases flagged | Untouched-drive alerts |
| --- | ---: | ---: | ---: | ---: |
| XGBoost | 9 | 2.19 | 71 | 23 |
| Histogram boosted trees | 7 | 2.48 | 73 | 34 |
| Extra Trees | 2 | 3.57 | 78 | 24 |
| Random Forest | 0 | 3.76 | 71 | 30 |
| Support Vector Regression | 1 | 5.00 | 61 | 69 |
| Huber Regression | 0 | 6.05 | 60 | 44 |
| Polynomial Ridge | 0 | 6.14 | 69 | 58 |
| Linear Ridge | 2 | 6.81 | 65 | 49 |

Histogram boosted trees had the lowest engine-load MAE on the Yaris, Fit,
and Civic at 8.16, 13.63, and 6.22 percentage points, respectively. XGBoost
was the only candidate to report new alerts for both simulated slow-warm-up
profiles on the Fit. Both profiles used the same held-out drive. XGBoost's
Fit coolant MAE was 2.70 °C and it generated zero coolant alerts on the
untouched Fit drives. The offline results establish response to the tested
sensor changes. The production alert policy and mechanical diagnosis were
outside this benchmark.
