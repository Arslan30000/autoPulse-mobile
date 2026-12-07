# Toyota Yaris engine-load experiment

New and rebuilt Toyota Yaris references on the experiment branch predict
engine load (OBD-II PID 04) from all eight other signals in the archive. The
inputs are RPM, vehicle speed, throttle position, MAF, coolant temperature,
intake air temperature, and short- and long-term fuel trims. Acceleration is
derived from speed. The measured engine load is the training label. Earlier
frozen references use their recorded feature version.

## All recorded sensors

The same four November dates and five test drives used below were held out.
The all-sensor profile had 5,300 usable fitting windows and generated predictions
for all 1,709 usable test windows, out of 1,863 total windows. A window needs
valid, fresh sensor readings for the extra inputs.

| Held-out metric | Earlier four-input ridge | All-sensor ridge |
| --- | ---: | ---: |
| Mean absolute error | 12.45 pp | 12.27 pp |
| Root mean squared error | 16.32 pp | 16.23 pp |
| 95th-percentile absolute error | 34.87 pp | 35.02 pp |
| R² | 0.627 | 0.632 |
| Predictions within ±5 percentage points | 438 (25.6%) | 470 (27.5%) |
| Predictions within ±10 percentage points | 786 (46.0%) | 840 (49.2%) |
| Prediction coverage | 91.7% | 91.7% |

All-sensor mean absolute error by context was 3.65 pp at idle, 13.03 pp in
city driving and 9.51 pp on the highway. The results measure prediction of
the Yaris's recorded load with contemporaneous sensor readings. The ridge
benchmark uses the app's feature extraction and ridge candidate. Production
selection, thresholds and mechanical-fault detection are separate checks.

In an offline comparison on the same 1,709 windows, boosted trees using all
eight sensors achieved 8.43 pp MAE, with 1,295 predictions within 10 pp. Adding
short-term sensor changes, sensor age, and MAF per engine revolution achieved
7.83 pp MAE and 1,304 predictions within 10 pp (76.3%). The earlier boosted
model with fewer sensors reached 7.91 pp and 1,300 predictions within 10 pp.
The boosted candidates were ranked on rolling validation days before the
historical test split. In-app prediction uses the existing calibration
and scoring algorithms.

## Earlier four-input Supabase archive rerun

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
$env:YARIS_LOAD_ALL_SENSORS = '1'
flutter test --no-pub tool/validation/yaris_engine_load_test.dart --reporter expanded
```

The runner holds out the requested number of latest eligible UTC recording days.
The all-sensor run writes `ml/output/yaris-engine-load/all-sensor-metrics.json`.
For the prior ridge runs, set `YARIS_LOAD_ALL_SENSORS` to `0`. The output is
`ml/output/yaris-engine-load/metrics.json`. Use the legacy-only input folder and
hold out one day to reproduce the initial run.
