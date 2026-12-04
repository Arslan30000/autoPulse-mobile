# Final compact health screen — 1.1.10+13

The Health screen now contains the selected car/run, baseline consistency,
live driving context and diagnostic graphs. Daily history, Assessment details, Baseline details and
Learned baseline expansion menus have been removed from this screen. The
additional findings/history sections are also removed here; recorded
data, diagnostic reports and the context engine remain unchanged.

The existing Driving Context Card is restored directly below the consistency
card and above the graphs. It uses the same live controller, colors, icons,
state descriptions and model/rules source label as the previous screen. It
updates while connected, including idling and cruising, and hides on disconnect.
It remains available while the baseline is loading, missing or calibrating;
live context does not require a completed baseline or a saved run.

A consistency score of 100 uses the existing success green. Lower scores keep
the warning color. Green describes the displayed consistency value; it does not
certify mechanical health. Calculated limited-data comparisons keep their
compact Preview badge, with provenance available through the tooltip. No
illustrative numeric fallback is present.

## Fixed chart reset

Background diagnostic notifications used to replace the mounted chart with a
loading panel while querying the next report. That disposed its sensor,
condition and transformation state. The panel now keeps its last result mounted
during same-account, same-run refreshes. A run/account change clears that state
instead of retaining the previous run's graph. Same-account authentication
updates also retain the run selection.

Future assignments inside three setState arrow callbacks returned a Future,
which can trigger a Flutter debug assertion. Those callbacks now have ordinary
synchronous bodies. The regression test delays report completion and checks
that sensor, condition, chart state and 2x zoom remain unchanged, with no extra
trace load or framework error.

## Civic gaps

All six local Civic CSVs were replayed through the app's CSV parser and
five-second diagnostic chart builder. There are blank engine-load fields in the
source data. Valid load readings generally arrive about 2.1–2.5 seconds apart;
some valid-reading intervals span 6–8 seconds, and one spans about 55 seconds.

The graph shows five-second diagnostic samples with unavailable measurements
omitted. Filtering a condition, including Context unavailable, additionally
omits other conditions. A line break after more than 5.1 seconds deliberately
avoids connecting across those intervals. A short note identifies the reason
for gaps. No missing load values or intermediate measurements are invented.

The local replay checks monotonic graph time, correspondence with original
load values and unchanged CSV hashes. It records whole-drive and filtered gap
counts in the ignored local validation output. This is graph/data-integrity
verification, not new evidence of fault-detection accuracy.

## Delivery

The APK is built locally without demo flags. Its package/signing certificate
remain compatible with previous delivered builds. Install it as an update;
do not uninstall if you want to retain local recordings.

UI checks cover removed menus, green 100/warning lower scores, source tooltip,
run/graph selection, pinch/button zoom and 320/390/800 pixel large-text layouts.
The restored live card is checked at 320/390/414 pixel widths, through cruising
and heavy-load transitions and disconnect. Its position between the score and
graphs is covered by a regression check. The final full suite passes **291
tests**, with two optional tests skipped; Dart analysis reports no issues.
Phone/tablet widget captures were inspected. The build log is delivered as
debug.log; it is not a physical-phone runtime capture. No authenticated Supabase
connection or schema change was made. Publication is tracked in Git history.
