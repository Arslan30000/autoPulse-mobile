# Toyota Yaris engine-load experiment

The experiment branch uses the app's engine-load profile (OBD-II PID 04) for
new Toyota Yaris references. The model inputs are RPM, vehicle speed, throttle
position and acceleration from recent speed readings. The observed engine load
and MAF are excluded from the predictor vector. Existing frozen app references
retain their original model version.

## Held-out prediction results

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
$env:YARIS_LOAD_CSV_DIR = 'ml/data/yaris-legacy'
flutter test --no-pub tool/validation/yaris_engine_load_test.dart --reporter expanded
```

The runner holds out the latest eligible UTC recording day and writes metrics to
`ml/output/yaris-engine-load/metrics.json`. Raw telemetry is kept in the ignored
input directory.
