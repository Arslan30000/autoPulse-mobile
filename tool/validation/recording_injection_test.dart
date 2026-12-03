// Run explicitly with flutter test; private recordings are not required by CI.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/services/diagnostics/baseline_context.dart';
import 'package:autopulse_ai/services/diagnostics/daily_health.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_calibration.dart';
import 'package:autopulse_ai/services/recording_csv_import.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _policy = BaselineContextEvaluator(load: true);
final _now = DateTime.utc(2026, 12, 3, 12);
const _json = JsonEncoder.withIndent('  ');

class _Run {
  _Run(this.file, this.samples, this.hash);
  final File file;
  final List<ObdSample> samples;
  final String hash;
  late final windows = diagnosticWindows(samples, _policy, sparse: true);
  DateTime get start => samples.first.receivedAt;
  DateTime get end => samples.last.receivedAt;
  Map<String, dynamic> contribution() => {
    'session_id': hash,
    'cloud_id': hash,
    'started_at': start.toIso8601String(),
    'ended_at': end.toIso8601String(),
    'day': start.toUtc().toIso8601String().substring(0, 10),
    'context_model': _policy.version,
    'adaptive_signals': true,
    'source': 'uploaded_history',
    'dtc_gate': 'unverified',
    'windows': encodeCalibrationWindows(windows),
  };
}

List<_Run> _load(Directory directory) {
  final runs = <_Run>[];
  final hashes = <String>{};
  expect(
    directory.existsSync(),
    isTrue,
    reason: 'Supply local CSV folders via FYP_VALIDATION_DATA_ROOT.',
  );
  for (final file in directory.listSync().whereType<File>().where(
    (f) => f.path.toLowerCase().endsWith('.csv'),
  )) {
    final bytes = file.readAsBytesSync();
    final hash = sha256.convert(bytes).toString();
    if (!hashes.add(hash)) continue;
    final rows = parseRecordingCsv(
      bytes,
      'offline-validation',
      'offline-validation',
    );
    final samples = rows
        .map(
          (r) => ObdSample(
            parameter: ObdParameter.values.firstWhere((p) => p.pid == r['pid']),
            value: (r['value'] as num?)?.toDouble(),
            status: ObdSampleStatus.values.byName(r['quality'] as String),
            requestedAt: DateTime.parse(r['requested_at'] as String),
            receivedAt: DateTime.parse(r['received_at'] as String),
            latencyMs: r['latency_ms'] as int,
            source: r['ecu_source'] as String?,
          ),
        )
        .toList();
    expect(samples, isNotEmpty);
    runs.add(_Run(file, samples, hash));
  }
  runs.sort((a, b) {
    final order = a.start.compareTo(b.start);
    return order == 0 ? a.hash.compareTo(b.hash) : order;
  });
  return runs;
}

Map<String, dynamic> _health(
  _Run run,
  List<DiagnosticWindow> windows,
  Map models,
) {
  return summarizeLatestRunHealth(
    [
      {
        'id': 1,
        'started_at': run.start.toIso8601String(),
        'ended_at': run.end.toIso8601String(),
        'vehicle_key': 'validation:car',
        'payload': {
          'session': run.hash,
          'vehicle_key': 'validation:car',
          'calibration_phase': 'frozen',
          'reference': false,
          'reference_version': 1,
          'daily_health': buildDailyHealthEvidence(
            windows,
            models,
            startedAt: run.start,
            endedAt: run.end,
            signalPid: 4,
          ),
        },
      },
    ],
    1,
    _now,
  )!;
}

String _modelHash(Map models) =>
    sha256.convert(utf8.encode(jsonEncode(models))).toString();

List<Map<String, Object>> _protocol() => [
  for (final start in [120, 600, 900]) ...[
    for (final duration in [5, 60])
      for (final offset in [-20.0, -10.0, 10.0, 20.0])
        {
          'start': start,
          'duration': duration,
          'offset': offset,
          'pattern': 'shift',
        },
    for (final offset in [-20.0, 20.0])
      {'start': start, 'duration': 120, 'offset': offset, 'pattern': 'ramp'},
    for (final pattern in [
      'dropout',
      'stuck',
      'saturation_low',
      'saturation_high',
    ])
      {'start': start, 'duration': 60, 'offset': 0.0, 'pattern': pattern},
  ],
];

Map<String, dynamic> _inject(
  _Run run,
  Map models,
  Map control,
  Map<String, Object> spec,
) {
  final start = spec['start'] as int, duration = spec['duration'] as int;
  final offset = spec['offset'] as double, pattern = spec['pattern'] as String;
  final onset = run.start.add(Duration(seconds: start));
  final end = onset.add(Duration(seconds: duration));
  final base = <String, dynamic>{
    'pattern': pattern,
    'start_seconds': start,
    'duration_seconds': duration,
    'offset_pp': offset,
  };
  if (end.isAfter(run.end)) return {...base, 'status': 'skipped_outside_run'};
  var changed = 0, invalid = 0;
  double? stuck;
  final modified = run.samples.map((s) {
    if (s.parameter != ObdParameter.load ||
        s.status != ObdSampleStatus.valid ||
        s.value == null ||
        s.receivedAt.isBefore(onset) ||
        !s.receivedAt.isBefore(end)) {
      return s;
    }
    stuck ??= s.value;
    final value = switch (pattern) {
      'dropout' => null,
      'stuck' => stuck,
      'saturation_low' => 1.0,
      'saturation_high' => 99.0,
      _ =>
        s.value! +
            offset *
                (pattern == 'ramp'
                    ? s.receivedAt.difference(onset).inMicroseconds /
                          (duration * 1e6)
                    : 1),
    };
    if (value != null && (value < 0 || value > 100)) invalid++;
    if (value != s.value) changed++;
    return ObdSample(
      parameter: s.parameter,
      value: value,
      status: value == null ? ObdSampleStatus.noData : s.status,
      requestedAt: s.requestedAt,
      receivedAt: s.receivedAt,
      latencyMs: s.latencyMs,
      source: s.source,
    );
  }).toList();
  if (invalid > 0 || changed == 0) {
    return {
      ...base,
      'status': invalid > 0 ? 'skipped_invalid_values' : 'skipped_no_change',
      'invalid_values': invalid,
    };
  }
  final windows = diagnosticWindows(modified, _policy, sparse: true);
  expect(windows.length, run.windows.length);
  for (var i = 0; i < windows.length; i++) {
    // Missing target invalidates the causal core snapshot; availability may
    // change for dropout cases. Numeric target shifts must never change inputs.
    if (pattern != 'dropout') {
      expect(windows[i].inputs, run.windows[i].inputs);
      expect(windows[i].context, run.windows[i].context);
    }
  }
  final supported = <DiagnosticWindow>[];
  final report = scoreDiagnosticWindows(
    windows,
    models,
    onScored: (w, pid, _) {
      if (pid == 4 && !w.at.isBefore(onset) && w.at.isBefore(end)) {
        supported.add(w);
      }
    },
  );
  bool overlap(Map e) =>
      e['pid'] == 4 &&
      DateTime.parse(e['started_at'] as String).isBefore(end) &&
      !DateTime.parse(e['ended_at'] as String).isBefore(onset);
  final controlEvents = (control['events'] as List)
      .where((e) => overlap(e as Map))
      .length;
  final events = (report['events'] as List)
      .cast<Map>()
      .where(
        (e) =>
            e['pid'] == 4 &&
            !DateTime.parse(e['started_at'] as String).isBefore(onset) &&
            DateTime.parse(e['detected_at'] as String)
                .isBefore(end.add(const Duration(seconds: 5))),
      )
      .toList();
  var longest = 0, current = 0, last = -2;
  String? context;
  for (final w in supported) {
    current = w.index == last + 1 && w.context == context ? current + 1 : 1;
    longest = math.max(longest, current);
    last = w.index;
    context = w.context;
  }
  final health = _health(run, windows, models);
  return {
    ...base,
    'status': 'executed',
    'changed_readings': changed,
    'supported_windows': supported.length,
    'longest_supported_sequence': longest,
    'control_events_overlapping': controlEvents,
    'new_detection': controlEvents == 0 && events.isNotEmpty,
    'delay_seconds': events.isEmpty
        ? null
        : DateTime.parse(events.first['detected_at'] as String)
                  .difference(onset)
                  .inMicroseconds /
              1e6,
    'run_score': health['score'],
    'coverage': health['coverage'],
    'assessed_seconds': health['assessed_seconds'],
  };
}

Map<String, dynamic> _counts(List<Map<String, dynamic>> cases) {
  final executed = cases.where((c) => c['status'] == 'executed').toList();
  int count(bool Function(Map<String, dynamic>) test) =>
      executed.where(test).length;
  final patterns = <String, dynamic>{};
  for (final p in _protocol().map((c) => c['pattern'] as String).toSet()) {
    final group = executed.where((c) => c['pattern'] == p).toList();
    patterns[p] = {
      'executed': group.length,
      'detected': group.where((c) => c['new_detection'] == true).length,
    };
  }
  return {
    'defined': cases.length,
    'executed': executed.length,
    'skipped': cases.length - executed.length,
    'skipped_reasons': {
      for (final reason
          in cases
              .map((c) => c['status'])
              .toSet()
              .where((s) => s != 'executed'))
        reason: cases.where((c) => c['status'] == reason).length,
    },
    'new_detections': count((c) => c['new_detection'] == true),
    'zero_supported_windows': count((c) => c['supported_windows'] == 0),
    'at_least_three_supported_windows': count(
      (c) => (c['longest_supported_sequence'] as int) >= 3,
    ),
    'by_pattern': patterns,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('frozen production load baselines: private raw CSV injection and abstention', () {
    final dataRoot = Platform.environment['FYP_VALIDATION_DATA_ROOT'] ?? 'data';
    final out = Directory(
      Platform.environment['FYP_VALIDATION_OUTPUT'] ??
          'ml/output/fyp1-validation-2026-12-03',
    )..createSync(recursive: true);
    final result = <String, dynamic>{
      'date': '2026-12-03',
      'simulation_only': true,
      'protocol':
          'First chronological prefix passing unchanged production gates. '
          'Freeze models and thresholds before any intervention. Replay every existing run; '
          'only strictly later unused runs are independent assessment. Reference/history '
          'replays test software response only. All cases predefined; invalid cases skipped '
          'without clipping. No tuning on injections; no synthetic rows train the model.',
      'source_hashes': <String, String>{},
      'code_hashes': {
        for (final path in [
          'tool/validation/recording_injection_test.dart',
          'lib/services/diagnostics/baseline_context.dart',
          'lib/services/diagnostics/diagnostic_scorer.dart',
          'lib/services/diagnostics/vehicle_calibration.dart',
          'lib/services/diagnostics/daily_health.dart',
        ])
          path: sha256.convert(File(path).readAsBytesSync()).toString(),
      },
    };
    for (final spec in [('fit', 'Honda_Fit'), ('civic', 'honda civic')]) {
      final runs = _load(Directory('$dataRoot/${spec.$2}'));
      final contributions = <Map<String, dynamic>>[];
      Map<String, dynamic>? models;
      var state = emptyCalibration();
      for (final run in runs) {
        if (models != null) break;
        contributions.add(run.contribution());
        final candidate = calibrateVehicle(contributions, _now);
        state = candidate.$1;
        models = candidate.$2;
      }
      expect(
        models,
        isNotNull,
        reason: 'Reference must pass original production readiness.',
      );
      final frozen = models!;
      final modelHash = _modelHash(frozen);
      final boundary = DateTime.parse(contributions.last['ended_at'] as String);
      final controls = <Map<String, dynamic>>[],
          cases = <Map<String, dynamic>>[];
      for (var i = 0; i < runs.length; i++) {
        final run = runs[i],
            id = '${spec.$1}-run-${(i + 1).toString().padLeft(2, '0')}';
        final role = run.start.isAfter(boundary)
            ? 'independent_later_run'
            : 'reference_period_replay';
        final report = scoreDiagnosticWindows(run.windows, frozen);
        final health = _health(run, run.windows, frozen);
        controls.add({
          'run': id, 'role': role, 'source_sha256': run.hash,
          'windows': run.windows.length,
          'scored_windows': report['checks']['4']['scored'],
          'mae_pp': report['checks']['4']['mae'],
          'events': (report['events'] as List)
              .where((e) => e['pid'] == 4)
              .length,
          'assessment': health,
          // Replaying a reference cannot produce a deployed health score.
          'deployed_score': role == 'independent_later_run'
              ? health['score']
              : null,
          'deployed_status': role == 'independent_later_run'
              ? health['status']
              : (state['source_sessions'] as List).contains(run.hash)
              ? 'reference'
              : 'historical_unassessed',
        });
        for (final injection in _protocol()) {
          cases.add({
            'run': id,
            'role': role,
            ..._inject(run, frozen, report, injection),
          });
        }
        expect(_modelHash(frozen), modelHash);
        expect(sha256.convert(run.file.readAsBytesSync()).toString(), run.hash);
        (result['source_hashes'] as Map)[id] = run.hash;
        // ignore: avoid_print
        print(
          '$id: $role, ${cases.where((c) => c['run'] == id && c['status'] == 'executed').length} valid injections',
        );
      }
      final independent = cases
          .where((c) => c['role'] == 'independent_later_run')
          .toList();
      final replay = cases
          .where((c) => c['role'] == 'reference_period_replay')
          .toList();
      final groups = frozen['4'] as Map;
      result[spec.$1] = {
        'run_count': runs.length,
        'independent_run_count': controls
            .where((c) => c['role'] == 'independent_later_run')
            .length,
        'reference_state': state,
        'model_sha256': modelHash,
        'models': {
          for (final entry in groups.entries)
            entry.key: {
              for (final key in [
                'method',
                'threshold',
                'checking_mae',
                'score_eligible',
                'checking_mae_ridge',
                'checking_mae_median',
                'checking_mae_nearest_neighbors',
              ])
                key: (entry.value as Map)[key],
            },
        },
        'controls': controls,
        'all_counts': _counts(cases),
        'independent_counts': _counts(independent),
        'replay_counts': _counts(replay),
        'cases': cases,
      };
    }
    File('${out.path}/results.json').writeAsStringSync(_json.convert(result));
    final summary = <String, dynamic>{
      'date': result['date'],
      'simulation_only': true,
      'protocol': result['protocol'],
      'code_hashes': result['code_hashes'],
      'source_hashes': result['source_hashes'],
      for (final car in ['fit', 'civic'])
        car: {
          for (final key in [
            'run_count',
            'independent_run_count',
            'model_sha256',
            'models',
            'all_counts',
            'independent_counts',
            'replay_counts',
          ])
            key: (result[car] as Map)[key],
          'latest_run': ((result[car] as Map)['controls'] as List).last,
        },
    };
    File('${out.path}/summary.json').writeAsStringSync(_json.convert(summary));
  }, timeout: const Timeout(Duration(minutes: 15)));
}
