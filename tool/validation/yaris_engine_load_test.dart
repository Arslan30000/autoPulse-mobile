// Run explicitly with flutter test and a private folder of Yaris CSV exports.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/services/diagnostics/baseline_context.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/recording_csv_import.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _pid = 4;
const _minimumWindows = 30;

List<DiagnosticWindow> _replay(
  Uint8List bytes,
  BaselineContextEvaluator policy,
) {
  final rows = parseRecordingCsv(bytes, 'yaris-experiment', 'offline');
  return diagnosticWindows(
    [
      for (final row in rows)
        ObdSample(
          parameter: signalParameter(row['pid'] as int),
          value: (row['value'] as num?)?.toDouble(),
          status: ObdSampleStatus.values.byName(row['quality'] as String),
          requestedAt: DateTime.parse(row['requested_at'] as String),
          receivedAt: DateTime.parse(row['received_at'] as String),
          latencyMs: row['latency_ms'] as int,
          source: row['ecu_source'] as String?,
        ),
    ],
    policy,
    sparse: true,
  );
}

bool _usable(DiagnosticWindow window) =>
    window.context != null && window.values.containsKey(_pid);

String _group(DiagnosticWindow window) =>
    diagnosticGroup(window.context!, _pid);

Map<String, num?> _metrics(List<(double, double)> pairs) {
  if (pairs.isEmpty) return {'predicted_windows': 0};
  final errors = [for (final (actual, predicted) in pairs) predicted - actual];
  final absolute = errors.map((error) => error.abs()).toList()..sort();
  double mean(Iterable<double> values) =>
      values.fold(0.0, (sum, value) => sum + value) / pairs.length;
  final mse = mean(errors.map((error) => error * error));
  final actualMean = mean(pairs.map((pair) => pair.$1));
  final variance = mean(
    pairs.map((pair) => (pair.$1 - actualMean) * (pair.$1 - actualMean)),
  );
  return {
    'predicted_windows': pairs.length,
    'mae_pp': mean(absolute),
    'rmse_pp': math.sqrt(mse),
    'p95_absolute_error_pp': absolute[(.95 * absolute.length).ceil() - 1],
    'mean_signed_error_pp': mean(errors),
    'r_squared': variance > 0 ? 1 - mse / variance : null,
    'within_10_pp_windows': absolute.where((e) => e <= 10).length,
    'within_5_pp_percent':
        100 * absolute.where((e) => e <= 5).length / pairs.length,
    'within_10_pp_percent':
        100 * absolute.where((e) => e <= 10).length / pairs.length,
  };
}

void main() {
  test('Yaris PID 04 prediction on held-out recording days', () {
    final root = Platform.environment['YARIS_LOAD_CSV_DIR'];
    final allSensors = Platform.environment['YARIS_LOAD_ALL_SENSORS'] == '1';
    final policy = allSensors
        ? const BaselineContextEvaluator.yarisLoad()
        : const BaselineContextEvaluator(load: true);
    expect(
      root,
      isNotNull,
      reason: 'Set YARIS_LOAD_CSV_DIR to private Yaris CSV exports.',
    );
    final seen = <Digest>{};
    final runs =
        <
          ({
            String day,
            List<DiagnosticWindow> windows,
            List<DiagnosticWindow> usable,
          })
        >[];
    for (final file in Directory(root!).listSync().whereType<File>()) {
      if (!file.path.toLowerCase().endsWith('.csv')) continue;
      final bytes = file.readAsBytesSync();
      if (!seen.add(sha256.convert(bytes))) continue;
      final windows = _replay(bytes, policy);
      final day = windows.first.at.toUtc().toIso8601String().substring(0, 10);
      runs.add((
        day: day,
        windows: windows,
        usable: windows.where(_usable).toList(),
      ));
    }
    runs.sort((a, b) => a.windows.first.at.compareTo(b.windows.first.at));
    final eligible = runs
        .where((run) => run.usable.length >= _minimumWindows)
        .toList();
    final days = eligible.map((run) => run.day).toSet();
    expect(
      days.length,
      greaterThanOrEqualTo(2),
      reason: 'Need two eligible days.',
    );
    final holdoutDays = int.parse(
      Platform.environment['YARIS_LOAD_TEST_DAYS'] ?? '1',
    );
    expect(holdoutDays, inInclusiveRange(1, days.length - 1));
    final testDays = days.toList().sublist(days.length - holdoutDays).toSet();
    final fit = [
      for (final run in eligible)
        if (!testDays.contains(run.day)) ...run.usable,
    ];
    final testRuns = eligible
        .where((run) => testDays.contains(run.day))
        .toList();
    final testWindows = [for (final run in testRuns) ...run.usable];
    final models =
        fitDiagnosticReference(fit, targetPid: _pid)['$_pid'] as Map?;
    expect(
      models,
      isNotNull,
      reason: 'Need at least 30 fitting windows in an operating group.',
    );
    final predictions = <String, List<(double, double)>>{
      for (final window in testWindows) _group(window): [],
    };
    for (final window in testWindows) {
      final group = _group(window);
      final model = models![group] as Map?;
      if (model == null) continue;
      predictions[group]!.add((
        window.values[_pid]!,
        diagnosticExpected(model, window.inputs),
      ));
    }
    final pairs = predictions.values.expand((rows) => rows).toList();
    expect(
      pairs,
      isNotEmpty,
      reason: 'No fitted operating groups on the held-out day.',
    );
    final totalWindows = testRuns.fold(
      0,
      (count, run) => count + run.windows.length,
    );
    final summary = {
      'target_pid': _pid,
      'model': 'context ridge',
      'profile': policy.version,
      'runs': [
        for (final (:day, :windows, :usable) in runs)
          {
            'day_utc': day,
            'windows': windows.length,
            'usable_windows': usable.length,
          },
      ],
      'fit_days_utc': days.where((day) => !testDays.contains(day)).toList(),
      'fit_windows': fit.length,
      'fit_group_windows': {
        for (final key in models!.keys) key: models[key]['windows'],
      },
      'test_days_utc': testDays.toList(),
      'test_windows': totalWindows,
      'usable_test_windows': testWindows.length,
      'coverage_percent': 100 * pairs.length / totalWindows,
      'overall': _metrics(pairs),
      'by_context': {
        for (final entry in predictions.entries)
          entry.key: {
            'usable_windows': testWindows
                .where((w) => _group(w) == entry.key)
                .length,
            ..._metrics(entry.value),
          },
      },
    };
    final json = const JsonEncoder.withIndent('  ').convert(summary);
    final output = File(
      'ml/output/yaris-engine-load/${allSensors ? 'all-sensor-metrics' : 'metrics'}.json',
    );
    output.parent.createSync(recursive: true);
    output.writeAsStringSync('$json\n');
    stdout.writeln(json);
  });
}
