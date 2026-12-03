# Vehicle baseline calibration implementation plan

**Current validation, 3 December 2026:** see
[Fit/Civic injection results and latest-run assessment](fyp1-validation-2026-12-03.md).
This evidence supersedes earlier plans and makes no independent Civic detection claim.

**Finalization update, 2 December 2026:** application 1.1.5+8 adds versioned
snapshot replay, robust CSV identity/import, generic MAF/load selection,
checking-based candidate selection, uncertainty abstention and archived reference
rebuilds. Read [the finalization record](fyp1-finalization.md) for actual behavior,
tests and evidence limits; the dated plan below preserves earlier design history.

21 November 2026. Branch: `feature/vehicle-baseline-calibration`.

## Implementation update — 22 November 2026

The mobile lifecycle is now implemented locally. The original plan below remains
the research roadmap; this section describes the current phone behaviour.

- Each account/car has separate calibration records in SQLite schema version 5.
  New users/cars start at zero; Yaris coefficients are not copied to another car.
  Existing version 4 databases migrate without deleting recordings.
- New phone recordings use complete, non-blocked ECU scan evidence. Historical
  uploaded runs can also calibrate after authenticated account restoration and
  full manifest validation. Their unavailable scans stay explicitly unknown;
  the card identifies this as an unverified historical reference. Known local
  fault evidence still excludes a run. Laptop CSVs are not bundled into the APK.
- Engineering gates: 30 minutes of usable MAF observations, three qualifying
  drives on three recording days, idle and moving coverage in fitting data, and
  at least 80% usable context/MAF windows per run. These collection minima are
  not demonstrated accuracy guarantees or a universal calibration duration.
- The first two qualifying UTC recording days fit context ridge models (30 windows minimum
  per group). Later days independently calibrate thresholds (20 windows minimum
  per retained group). At least 80% of usable checking windows must have a
  supported MAF group. Overlapping runs and future timestamps cannot qualify.
- Percentage is a readiness index: 60 points for usable duration toward 30
  minutes, 20 for two fitting days, 10 for a later checking day and 10 for
  supported checking coverage. It stays below 100 until all gates pass. Progress
  updates after completed recordings are analyzed, not on each live PID poll.
- Completion atomically saves the reference and source sessions. Later drives
  do not fit, adapt or change it. Observations made with a different context
  evaluator version are unscored rather than compared with incompatible inputs.
- Cloud restoration finishes before historical fitting starts. Runs are checked
  by owner, exact saved vehicle ID, completed-upload state, timestamps and row
  count. Newest-first or resumed downloads cannot fit a partial history. Fitting
  walks the restored runs chronologically and freezes at the first qualifying
  prefix; later history is assessment data. The boundary is the final reference
  recording's sample time, not the date on which a new phone downloaded it.
  Stable cloud session IDs and policy/model versions identify the reference.
  Identical uploaded data/configuration reproduces the same reference on fresh
  phones despite different local row IDs. Existing frozen references are kept.
- Vehicle Health shows the persistent percentage banner until completion, then
  daily **Baseline consistency** with date navigation. The MAF index is
  `round(100 * (1 - persistent deviation seconds / assessed seconds))`.
  At least 300 assessed seconds and 80% daily coverage are needed. Insufficient
  evidence has no numerical score; brief outliers are not persistent events.
  Overlapping time is unioned and observations split at local midnight.
- Calibration and pre-freeze drives do not contribute daily scores. The index
  does not measure percent mechanical health or verified wear and has no forced
  decline. Other signals and ECU codes remain separate supporting evidence.
- APK updates preserve SQLite, recordings, progress and the frozen reference
  when package ID and signing certificate match. Install as an update. Clearing
  storage or uninstalling removes local state; a higher version does not repair
  a signing-key mismatch. Keep the same signing key for all later builds.
- Recordings remain authoritative in SQLite; no startup CSV folder scan is
  required. Export retains the long-format CSV header, UTC, quality and blanks,
  uses consistent CRLF, and stores app-private
  `recording_exports/obd-<UUID>.csv` plus `.metadata.json`. Both files are shared.
  Metadata includes SHA-256, units, quality counts and report/model provenance.
- **No Supabase schema changes are required or planned for this lifecycle.**
  Existing raw-trip sync remains intact. A new phone signed into the same account
  can reconstruct a reference from that car's complete uploaded history without
  new collection. Model artifacts themselves are not uploaded. Reconstruction
  needs internet, available raw history and a compatible app/model configuration;
  it is not a byte-for-byte backup/import of an older device's frozen artifact.
  Selecting a newly created car with the same make/model does not grant access
  to the original vehicle's history. Separate accounts remain separate.

### Verified Yaris replay

The eight local Yaris CSVs (86,252 attempts) were replayed through the real SQLite
cloud-restore interface and the packaged `context-weak-yaris-v1-forest-40-depth6`
evaluator. The updated pipeline froze at 100%, using three qualifying drives
across three days, 7,404 usable seconds and 96.303% supported checking coverage.
These are readiness/coverage results, not fault accuracy. Subsequent recorded
days produced daily assessments; today with no new drive remained unscored.
This private replay does not establish that the current remote dataset is
identical: live Supabase access was unavailable through the agent connector.

Keep the adapter connected at recording start/stop and save normal drives on
multiple days. Software checks verify lifecycle and scoring behaviour; a later
real-car drive must still evaluate the exact frozen phone reference.

Build a versioned reference for each vehicle, compare later drives under
comparable operating conditions, and explain persistent deviations using actual
readings and model predictions. Use the existing context-conditioned ridge
implementation as the starting point. The FYP claim is persistent telemetry
deviation monitoring; a reference does not certify mechanical health or measure
remaining engine life.

## Current state

The branch starts at `b6e6a61`, incorporating both the driving-context feature
and the newer local diagnostic implementation. No GitHub push or merge is part
of this planning step.

Eight Yaris CSVs contain 86,252 individual PID attempts over 5.5073 recording
hours on November 10, 11, 12 and 14. There are 81,758 valid readings, 3,841
`noData` readings and 653 invalid readings. They are asynchronous measurements,
not 86,252 complete simultaneous sensor snapshots. The CSVs contain no recorded
DTC scan evidence or independently confirmed fault labels.

The existing phone code fits groups after 30 usable five-second windows and can
adapt references on later eligible drives. Research training and phone training
currently produce separate references. There is no explicit multi-trip
calibration completion policy, frozen longitudinal experiment or daily
100-point consistency score. Live context works during collection; diagnostic
analysis currently runs on completed recordings.

## Deliverables prepared now

- A separate local feature branch with existing application work preserved.
- Eight validated, canonical CSV copies with original measurements and identities.
- Dataset and session manifests, input/output checksums and a system-reader audit.
- This implementation plan. Runtime baseline changes remain planned work.

Local generated files are under
`ml/output/vehicle_baseline/datasets/yaris-2026-11-21-v1/`. The `recordings/`
subdirectory contains only app-compatible recording CSVs. Metadata stays outside
that directory because existing readers glob every CSV as a recording.

Reproduce the prepared copies from the repository root:

```powershell
python ml/output/vehicle_baseline/prepare_yaris_csv.py
python -m ml.diagnostics audit --csv-dir ml/output/vehicle_baseline/datasets/yaris-2026-11-21-v1/recordings --out ml/output/vehicle_baseline/datasets/yaris-2026-11-21-v1/system-audit.json
```

The preparation utility and generated datasets are local, ignored artifacts.
Promote the validated preparation logic into the production package during
phase one; do not depend on ignored scripts in CI.

## Recording CSV contract

Keep the current app export header exactly:

```csv
session_id,sample_id,vehicle,adapter,pid,label,value,unit,quality,requested_at_utc,received_at_utc,latency_ms,ecu_source
```

| Fields | Required interpretation |
| --- | --- |
| `session_id`, `sample_id` | Preserve the session UUID and original positive sample identity. The pair is the identity; never renumber to conceal gaps. |
| `vehicle`, `adapter`, `label` | Preserve source text. `label` names a PID; it is not an anomaly or driving-context label. |
| `pid` | Two uppercase hexadecimal characters. `10` means hexadecimal 0x10, the MAF PID, not decimal ten. |
| `value` | Preserve decoded numeric text and precision. Blank means absent. Zero remains a valid measurement where the PID permits it. |
| `unit` | Use existing app units: `rpm`, `km/h`, `C`, `%`, `g/s`, `kPa`. No silent conversions. |
| `quality` | Exactly `valid`, `unsupported`, `noData`, `invalid` or `timeout`. Failed attempts remain in the recording. |
| UTC timestamps | Timezone-aware ISO 8601. Canonical copies use UTC `Z` and microseconds. Preserve the instant and distinguish request from receipt. |
| `latency_ms`, `ecu_source` | Preserve nonnegative measured latency and ECU source. Empty source stays empty. |

Use UTF-8 and a CSV parser/writer with proper quoting. Reject ambiguous units,
duplicate identities, mixed vehicles in a session, impossible valid values and
clock discontinuities for review; do not silently repair measurements or delete
failed attempts. Never interpolate across failures or use future readings to
fill earlier observations. Avoid saving the authoritative files through Excel,
which can reinterpret PIDs, IDs and timestamps.

Canonical copies are reader-compatible recording exports, not a new in-app CSV
import feature. These copies do not automatically become a phone reference.

The session manifest records research split, source hash, generated hash, row
counts, quality counts, review state and DTC evidence availability. Schema
validation and permission to use a run as a reference are separate checks.

## Phase one Validate and version datasets

Create `ml/vehicle_baseline/` for dataset validation, preparation and experiment
commands. Keep `ml/diagnostics.py` working as a compatibility entry point while
sharing the implementation; avoid maintaining competing scoring definitions.

Separate three data products:

1. Immutable source exports in `data/Toyota_Yaris_Data/`.
2. Reader-compatible copies and manifests under ignored
   `ml/output/vehicle_baseline/datasets/<dataset-version>/`.
3. Derived five-second observations, reports and candidate artifacts under
   ignored `ml/output/vehicle_baseline/experiments/<experiment-version>/`.

The derived window CSV will include session ID, decision timestamp, context and
context-model version, feature values, target values, per-signal measurement
time, age, quality and exclusion reason. It is a separate research format, not
an input for the existing recording reader. Preserve causal received-time
semantics and allow a target to be unscorable independently of other targets.

Acceptance: the validator round-trips all original measurements; the existing
recording reader accepts all prepared files; source checksums remain unchanged;
repeated preparation has the same contents; provenance identifies every run.

## Phase two Define calibration and freeze references

Introduce explicit states: `collecting`, `provisional`, `ready`, `frozen` and
`needs_review`. Show operating-condition coverage and a reason when readiness
cannot be established. Do not use a five-hour timer as the scientific criterion.

Start from the existing recordings rather than waiting for another five hours.
Review their suitability, quality and available scan history first. Missing DTC
evidence stays unknown. A successful no-code scan lowers one source of concern;
it does not certify a healthy engine. Keep unverified research references
explicitly provisional and do not silently bypass the phone's scan gate.

Initial engineering readiness gates are multiple trips over at least three
recording days, at least two fitting days, a separate threshold-calibration day,
and supported coverage for the conditions being assessed. Existing 30-window
group support is a computational minimum. Compare a stricter support gate on
calibration data and report the coverage it removes. A reliable 99th-percentile
tail cannot be inferred precisely from a handful of correlated observations.

Store training IDs/hashes, thresholds, coefficients, supported contexts,
context-model version, review status and calibration results with the reference.
Unsupported conditions should produce `outside baseline coverage`, not a fault
or an automatic perfect score.

Freeze the accepted reference for the prospective experiment. Disable automatic
intercept updates for this experiment. Keep the existing reference for rollback;
updates create an explicitly reviewed candidate with a new version. Historical
reports retain their original version. Define an explicit export/import contract
for a reviewed research reference if it is to be installed on the phone; do not
claim research metrics describe an independently fitted phone reference.

Acceptance: adding a new drive cannot alter a frozen model; accounts and cars
remain separate; data and model versions reproduce a report; the UI distinguishes
provisional readiness from demonstrated validation.

## Phase three Select and calibrate the detector

Use MAF as the primary initial target. Compare context median, pooled ridge and
context ridge. Ridge learns expected numeric measurements without manually
assigned fault classes. The anomaly rule evaluates the residual from that
prediction; this is distinct from supervised fault classification.

On November 12 calibration data the existing candidates produced MAF MAE of
3.6495, 1.8469 and 1.8122 g/s respectively. Context ridge is the initial candidate,
not a guaranteed best model for every target or car. Consider a small documented
regularization/feature comparison, including causal acceleration or an RPM and
throttle interaction, only when it improves the calibration trade-off. Exclude
the target from its own inputs. Avoid using derived load to explain away a MAF
change without checking how the ECU calculates load.

Compare candidates on matched supported windows, then separately report overall
coverage. Measure prediction MAE, signed residual bias, unexplained persistent
events per scored hour, and simulated-change detection and delay. Do not select
the quietest model without checking sensitivity. Predeclare a limited comparison
and prefer the simpler model when differences are small. No large neural network
or new mobile regression runtime is needed for the first deliverable.

Fit equations on November 10-11 and calibrate thresholds on November 12 for the
historical reproduction. November 14 was already inspected in the November 21
review: label it historical validation. New trips collected after configuration
is frozen supply prospective evaluation; never repeatedly tune on them and
continue calling them untouched tests.

Current MAF thresholds span about 6.76-13.74 g/s. A review simulation detected
eight of nine +12 g/s 60-second changes, two of nine +8 g/s changes and none of
the +2/+4 g/s changes; all tested five-second MAF spikes produced no new events.
These offsets test software sensitivity, not engine wear. Context transitions
also reset persistence. Retain the misses when reporting results.

Improve sensitivity by investigating residual spread in comparable conditions,
support, timing and model bias before changing thresholds. Calibrate any
normalized residual or separate steady-operation rule on the calibration split.
Evaluate event sensitivity alongside ordinary-drive alert burden. Sensor checks
need separate thresholds and validation rather than one threshold for all units.

Treat intake-temperature and coolant findings as experimental while reviewing
thermal confounding. Recording age is not engine runtime. The held-out review
produced three unconfirmed intake-temperature events. Fuel trims additionally
need operating-state interpretation; the present recordings do not establish
closed-loop status. DTC evidence remains a separate ECU result.

Acceptance: one selected configuration is locked before new evaluation trips;
threshold provenance and support are visible; failures and uncovered intervals
remain measurable; the small reference can be evaluated by the Dart scorer.

## Phase four Integrate results and daily summaries

First preserve the existing completed-trip analysis in a background isolate.
Show expected and observed values, deviation direction, context, threshold,
persistence, reference version and coverage in the existing diagnostic screens.
Use the current Flutter theme and widgets. A live anomaly evaluator is a second
step using the same causal scorer and frozen reference, with no extra PID polls.
Do not delay recorded-trip validation while adding live presentation.

Keep the current signal-specific persistence as the initial policy: three
five-second checks for MAF, four for short fuel trim, and six for temperature
and long fuel trim. Missing data, gaps and direction changes break persistence.
Measure actual onset-to-detection delay rather than equating check count with
an exact guaranteed delay.

Daily summaries aggregate multiple trips by the user's day and reference version.
Report assessed duration, coverage, persistent event duration, affected signals
and direction. Show insufficient evidence for very short/uncovered drives.
Never mark unsupported or missing observations as normal.

A meter, if retained, is labelled `Baseline consistency` and is explicitly a
documented index, not percent engine health. Derive it from supported event
duration/severity with weights fixed on calibration data. Validate trip
partitioning, duration normalization and stability before making it a headline
metric. Do not enforce a 2-3 point decline over 20 days or a decline with age.
Prioritize evidence and event summaries if a defensible score cannot be completed.

Retain raw prospective recordings throughout the FYP evaluation. Longer-term
retention may keep daily aggregates and bounded event snippets, but deleting all
ordinary observations now would prevent reproducing false alerts and coverage.

Acceptance: a saved result identifies its reference; genuine zero values remain
zero; missing data lowers coverage; live context and diagnostic state remain
distinct; summaries do not change merely because a reference is updated later.

## Phase five Validate on recordings and phones

Run unit tests for malformed CSVs, timestamps, missing/failed PIDs, duplicate
identity, unsupported conditions, persistence resets and frozen-model updates.
Compare Python and Dart on exact private replay fixtures for predictions,
coverage and event times. Existing software tests do not establish fault accuracy.

For each simulation, preserve the original recording and record target, sign,
magnitude, duration, start interval, supported exposure, expected condition,
detected events and delays. Include negative shifts, brief spikes, sustained
offsets, dropouts and gradual drift. Repeat across sessions and contexts; report
all configured cases, including abstentions and misses. Label them simulated
signal changes. Never create physical faults in the car for the demo.

Collect repeat routes on the Yaris with warm/cold starts, traffic, steady cruising,
ordinary acceleration and A/C variation. A passenger operates the app. Keep a
short route/condition log. Test one later drive against the exact frozen phone
reference before claiming end-to-end operation. A second car needs its own
reference and supported-PID checks, not copied Yaris coefficients.

Presentation sequence: live OBD/context collection, saved-drive baseline evidence,
untouched replay, clearly labelled simulated replay, and a results table covering
MAE, coverage, unexplained events per scored hour and simulation detection/delay.
Mechanical-fault precision and recall require independently verified examples.

## Delivery order and schedule

Collect prospective recordings from the beginning while implementation proceeds.
Use roughly days 1-3 for the dataset contract and baseline lifecycle, days 4-7
for model/threshold comparison and freezing, and days 8-12 for phone integration
and parity. Continue prospective evaluation through days 13-17. Reserve days
18-20 for software freeze, report figures and demonstration rehearsal. These are
planning estimates; trim optional scoring/live presentation before compromising
data integrity or prospective evaluation.

Suggested commits once each implementation is complete:

1. `feat(baseline): validate and version vehicle recording datasets`
2. `feat(baseline): calibrate and freeze per-vehicle references`
3. `feat(diagnostics): summarize persistent deviations and baseline coverage`
4. `test(baseline): verify replay parity and prospective evaluation`

Keep reusable code, schemas, synthetic fixtures and curated documentation in Git.
Keep raw car exports, generated datasets and per-account model artifacts local
unless explicitly selected for publication. Store future reusable tooling in
`ml/vehicle_baseline/`, private experiments in `ml/output/vehicle_baseline/`, and
mobile reference state in the existing local diagnostic storage. Do not replace
the separate driving-context classifier with a regression artifact.

## Methods references

- [Ridge regression](https://scikit-learn.org/stable/modules/generated/sklearn.linear_model.Ridge.html).
- [Data leakage and evaluation pitfalls](https://scikit-learn.org/stable/common_pitfalls.html).
- [NIST monitoring of autocorrelated observations](https://www.nist.gov/programs-projects/statistical-process-monitoring-autocorrelated-data).
- [Novelty and outlier detection](https://scikit-learn.org/stable/modules/outlier_detection.html).
