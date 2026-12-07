# Toyota Yaris engine-load experiment

The experiment branch uses the app's engine-load profile (OBD-II PID 04) for
new Toyota Yaris references. The model inputs are RPM, vehicle speed, throttle
position and acceleration from recent speed readings. The observed engine load
and MAF are excluded from the predictor vector. Existing frozen app references
retain their original model version.

## Full Supabase archive rerun

The archive contained 22 completed recordings from 15 recording dates,
totaling 10 hours 39 minutes and 165,873 raw OBD readings. This includes the six
legacy SQL recordings and all 16 compressed recordings. All 165 compressed
chunks matched their manifest byte counts and SHA-256 hashes. The replay
verified complete sample counts and disjoint recording times.

The same context ridge used the earlier qualifying drives for fitting and held
out the four latest eligible dates, 18, 23, 24 and 25 November 2026 (UTC). Four
very short recordings were below the 30 usable windows required per drive.

| Split | Drives | Recording time | Raw OBD readings | Five-second windows used |
| --- | ---: | ---: | ---: | ---: |
| Fitting | 13 | 8 h 03 min | 125,554 | 5,310 |
| Held-out test | 5 | 2 h 35 min | 40,173 | 1,709 |
| Below minimum | 4 | 39 sec | 146 | 0 |

| Held-out metric | Result |
| --- | ---: |
| Mean absolute error | 12.45 percentage points |
| Root mean squared error | 16.32 percentage points |
| 95th-percentile absolute error | 34.87 percentage points |
| Mean signed error (predicted minus measured) | −1.41 percentage points |
| R² | 0.627 |
| Predictions within ±5 percentage points | 25.6% |
| Predictions within ±10 percentage points | 46.0% |
| Prediction coverage | 1,709 of 1,863 windows (91.7%) |

| Driving context | Predicted windows | Mean absolute error |
| --- | ---: | ---: |
| Idle | 72 | 4.13 percentage points |
| City | 1,459 | 13.23 percentage points |
| Highway | 178 | 9.50 percentage points |

The model predicted every usable held-out window. The remaining 154 windows
failed feature or target quality requirements. This run measures engine-load
prediction on one Yaris and uses the ridge candidate without production model
selection or diagnostic thresholds.

## Initial legacy-only run

Six completed legacy Yaris recordings from the project archive were replayed
with the app's CSV parser and five-second feature windows. Two recordings met
the minimum of 30 usable windows. The 7 October 2026 drive supplied 150 usable
windows. The prespecified context ridge fitted only the city group, using
122 of those windows. The entire 21 October 2026 drive was held out.

| Held-out metric | Result |
| --- | ---: |
| Mean absolute error | 16.84 percentage points |
| Root mean squared error | 19.85 percentage points |
| 95th percentile absolute error | 33.82 percentage points |
| Mean signed error (predicted minus measured) | +8.47 percentage points |
| R² | 0.528 |
| Predictions within ±5 percentage points | 15.3% |
| Predictions within ±10 percentage points | 31.6% |
| Prediction coverage | 275 of 344 windows (79.9%) |

Of the 69 windows without a prediction, 51 usable highway windows and 5 usable
idle windows had no fitted group. The other 13 failed feature or target quality
requirements. The error metrics apply to the 275 predicted city windows.

This is a one-drive regression result for the ridge candidate. The evaluation
did not include the newer compressed recordings or an independent checking day
for production model selection and thresholds. The normal app calibration
requires at least three qualifying dates. Mechanical-fault detection was
outside this experiment.

## Reproduce

Put one CSV per recording from the same Yaris in the input folder. Run from the
repository root in PowerShell.

```powershell
$env:YARIS_LOAD_CSV_DIR = 'ml/data/yaris-full'
$env:YARIS_LOAD_TEST_DAYS = '4'
flutter test --no-pub tool/validation/yaris_engine_load_test.dart --reporter expanded
```

The runner holds out the requested number of latest eligible UTC recording days
and writes metrics to `ml/output/yaris-engine-load/metrics.json`. Raw telemetry
is kept in the ignored input directory. Use the legacy-only input folder and
set `YARIS_LOAD_TEST_DAYS` to `1` to reproduce the initial run.
