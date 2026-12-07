import 'dart:math' as math;

import 'diagnostic_scorer.dart';

/// Engineering readiness gates, not a claim of mechanical-health accuracy.
/// Fitting and threshold calibration use different recording days. The model
/// becomes immutable once these gates pass. Recalibration needs a new version.
const calibrationUsableSeconds = 1800;
const calibrationCoverage = .8;

List<dynamic> encodeCalibrationWindows(List<DiagnosticWindow> windows) => [
  for (final w in windows)
    [
      w.index,
      w.at.toUtc().toIso8601String(),
      w.context,
      w.inputs,
      {for (final e in w.values.entries) '${e.key}': e.value},
      {for (final e in w.quality.entries) '${e.key}': e.value},
    ],
];

List<DiagnosticWindow> decodeCalibrationWindows(List rows) => [
  for (final row in rows)
    DiagnosticWindow(
      row[0] as int,
      DateTime.parse(row[1] as String),
      row[2] as String?,
      List<double>.from(row[3] as List),
      {
        for (final e in (row[4] as Map).entries)
          int.parse(e.key as String): (e.value as num).toDouble(),
      },
      {
        for (final e in (row[5] as Map).entries)
          int.parse(e.key as String): e.value as String,
      },
    ),
];

Map<String, dynamic> emptyCalibration() => {
  'schema': 1,
  'state': 'collecting',
  'progress': 0,
  'qualified_drives': 0,
  'fitting_days': 0,
  'calibration_days': 0,
  'supported_contexts': 0,
  'usable_seconds': 0,
  'reference_version': 0,
  'message': 'Record normal drives on at least three different days. Usable data, ECU checks and condition coverage determine readiness.',
};

/// Returns progress and, only upon completion, the independently calibrated
/// candidate. The caller atomically persists it and the frozen reference.
(Map<String, dynamic>, Map<String, dynamic>?) calibrateVehicle(
  List<Map<String, dynamic>> input,
  DateTime now,
) {
  final runs =
      {for (final run in input) run['session_id'].toString(): run}.values
          .toList()
        ..sort((a, b) {
          final order = (a['started_at'] as String).compareTo(
            b['started_at'] as String,
          );
          return order == 0
              ? (a['cloud_id']?.toString() ?? a['session_id'].toString())
                    .compareTo(
                      b['cloud_id']?.toString() ?? b['session_id'].toString(),
                    )
              : order;
        });
  if (runs.isEmpty) return (emptyCalibration(), null);
  final version = runs.first['context_model'];
  final adaptive = runs.first['adaptive_signals'] == true;
  final loadProfile = version.toString().endsWith('-load');
  final airflowProfile = version.toString().endsWith('-airflow');
  runs.removeWhere((run) => run['context_model'] != version);
  final days = <String>[];
  final usable = <String, List<DiagnosticWindow>>{};
  final intervals = <(DateTime, DateTime)>[];
  var seconds = 0.0;
  for (final run in runs) {
    final start = DateTime.parse(run['started_at'] as String);
    final end = DateTime.parse(run['ended_at'] as String);
    if (!end.isAfter(start) ||
        end.isAfter(now) ||
        intervals.any((r) => start.isBefore(r.$2) && end.isAfter(r.$1))) {
      continue;
    }
    final rows = decodeCalibrationWindows(run['windows'] as List);
    final supported = rows
        .where(
          (w) =>
              w.context != null &&
              (loadProfile
                  ? w.values.containsKey(4)
                  : airflowProfile
                  ? w.values.containsKey(16)
                  : adaptive
                  ? w.values.isNotEmpty
                  : w.values.containsKey(16)),
        )
        .toList();
    // Sparse imports contribute only usable windows. Unsupported intervals
    // still count against daily score coverage when the drive is assessed.
    if (rows.isEmpty ||
        (adaptive
            ? supported.length < 30
            : supported.length / rows.length < calibrationCoverage)) {
      continue;
    }
    intervals.add((start, end));
    final day = run['day'] as String;
    if (!days.contains(day)) days.add(day);
    usable[run['session_id'].toString()] = supported;
    // Every usable observation contributes at most its actual sample interval.
    for (final w in supported) {
      seconds += math.max(
        0,
        math.min(5, end.difference(w.at).inMicroseconds / 1e6),
      );
    }
  }
  days.sort();
  final fitting = <DiagnosticWindow>[];
  final checking = <DiagnosticWindow>[];
  for (final run in runs) {
    final rows = usable[run['session_id'].toString()];
    if (rows == null) continue;
    (days.take(2).contains(run['day']) ? fitting : checking).addAll(rows);
  }
  final models = fitDiagnosticReference(
    fitting,
    targetPid: loadProfile ? 4 : null,
  );
  final checkedModels = <String, dynamic>{};
  for (final entry in models.entries) {
    final pid = int.parse(entry.key);
    final groups = <String, dynamic>{};
    for (final group in (entry.value as Map).entries) {
      final model = Map<String, dynamic>.from(group.value as Map);
      if (loadProfile) {
        final fitRows = fitting
            .where(
              (w) =>
                  w.values.containsKey(pid) &&
                  diagnosticGroup(w.context!, pid) == group.key,
            )
            .toList();
        final checkRows = checking
            .where(
              (w) =>
                  w.values.containsKey(pid) &&
                  diagnosticGroup(w.context!, pid) == group.key,
            )
            .toList();
        if (checkRows.length < 20) continue;
        final targets = fitRows.map((w) => w.values[pid]!).toList()..sort();
        final middle = targets.length ~/ 2;
        final center = targets.length.isOdd
            ? targets[middle]
            : (targets[middle - 1] + targets[middle]) / 2;
        final ridgeError = checkRows.fold<double>(
          0,
          (sum, w) =>
              sum +
              (w.values[pid]! - diagnosticExpected(model, w.inputs)).abs(),
        );
        final medianError = checkRows.fold<double>(
          0,
          (sum, w) => sum + (w.values[pid]! - center).abs(),
        );
        final scales = <double>[];
        const scaleFloors = [.1, .1, .05, .2];
        for (var i = 1; i < fitRows.first.inputs.length; i++) {
          final mean =
              fitRows.fold<double>(0, (sum, w) => sum + w.inputs[i]) /
              fitRows.length;
          final variance =
              fitRows.fold<double>(
                0,
                (sum, w) => sum + math.pow(w.inputs[i] - mean, 2),
              ) /
              fitRows.length;
          final floor = i <= scaleFloors.length ? scaleFloors[i - 1] : .05;
          scales.add(math.max(floor, math.sqrt(variance)));
        }
        final step = math.max(1, (fitRows.length / 1000).ceil());
        final neighbors = <String, dynamic>{
          'method': 'nearest_neighbors',
          'scales': scales,
          'prototypes': [
            for (var i = 0; i < fitRows.length; i += step)
              [...fitRows[i].inputs.skip(1), fitRows[i].values[pid]!],
          ],
        };
        final neighborError = checkRows.fold<double>(
          0,
          (sum, w) =>
              sum +
              (w.values[pid]! - diagnosticExpected(neighbors, w.inputs)).abs(),
        );
        model['method'] = ridgeError <= medianError
            ? 'ridge'
            : 'context_median';
        model['checking_mae_ridge'] = ridgeError / checkRows.length;
        model['checking_mae_median'] = medianError / checkRows.length;
        model['checking_mae_nearest_neighbors'] =
            neighborError / checkRows.length;
        if (medianError < ridgeError) {
          model['coef'] = List<double>.filled(fitRows.first.inputs.length, 0)
            ..[0] = center;
        }
        if (neighborError < math.min(ridgeError, medianError)) {
          model.addAll(neighbors);
        }
      }
      final residuals = [
        for (final w in checking)
          if (w.values.containsKey(pid) &&
              diagnosticGroup(w.context!, pid) == group.key)
            (w.values[pid]! - diagnosticExpected(model, w.inputs)).abs(),
      ]..sort();
      if (residuals.length < 20) continue;
      // Thresholds use the checking day, never the fitting residuals.
      model['threshold'] = math.max(
        diagnosticSignals[pid]!.$1,
        residuals[(.99 * residuals.length).ceil() - 1],
      );
      model['calibration_windows'] = residuals.length;
      if (loadProfile) {
        model['checking_mae'] =
            residuals.reduce((a, b) => a + b) / residuals.length;
        // Engineering resolution policy: an extremely broad learned band must
        // not turn an uncertain comparison into a reassuring daily score.
        model['score_eligible'] =
            (model['checking_mae'] as double) <= 10 &&
            (model['threshold'] as double) <= 25;
      }
      groups[group.key as String] = model;
    }
    if (groups.isNotEmpty) checkedModels[entry.key] = groups;
  }
  var primary = loadProfile ? 4 : 16;
  int countCoverage(int pid) => checking
      .where(
        (w) =>
            (!adaptive || w.values.containsKey(pid)) &&
            ((checkedModels['$pid'] as Map?)?.containsKey(
                  diagnosticGroup(w.context!, pid),
                ) ??
                false),
      )
      .length;
  if (adaptive && !loadProfile && !airflowProfile) {
    for (final pid in checkedModels.keys.map(int.parse)) {
      if (countCoverage(pid) > countCoverage(primary)) primary = pid;
    }
  }
  final primaryModels = checkedModels['$primary'] as Map? ?? {};
  final covered = countCoverage(primary);
  final coverage = checking.isEmpty ? 0.0 : covered / checking.length;
  final requiredCoverage = loadProfile || airflowProfile
      ? calibrationCoverage
      : adaptive
      ? .60
      : calibrationCoverage;
  final idle = fitting.any((w) => w.context!.startsWith('idling:'));
  final moving = fitting.any(
    (w) =>
        !w.context!.startsWith('idling:') &&
        !w.context!.startsWith('engineOff:'),
  );
  final ready =
      days.length >= 3 &&
      usable.length >= 3 &&
      seconds >= calibrationUsableSeconds &&
      idle &&
      moving &&
      primaryModels.isNotEmpty &&
      coverage >= requiredCoverage;
  final progress = ready
      ? 100
      : math.min(
          99,
          (60 * (seconds / calibrationUsableSeconds).clamp(0, 1) +
                  20 * (days.length / 2).clamp(0, 1) +
                  10 * (checking.isNotEmpty ? 1 : 0) +
                  10 * (coverage / requiredCoverage).clamp(0, 1))
              .floor(),
        );
  final state = {
    ...emptyCalibration(),
    'state': ready ? 'frozen' : 'collecting',
    'progress': progress,
    'qualified_drives': usable.length,
    'fitting_days': math.min(2, days.length),
    'calibration_days': math.max(0, days.length - 2),
    'supported_contexts': primaryModels.length,
    if (adaptive && primaryModels.isNotEmpty) 'score_pid': primary,
    if (loadProfile) 'baseline_profile': 'engine_load',
    if (loadProfile)
      'limited_contexts': [
        for (final e in primaryModels.entries)
          if ((e.value as Map)['score_eligible'] == false) e.key,
      ],
    if (airflowProfile) 'baseline_profile': 'airflow',
    if (adaptive) 'modeled_pids': checkedModels.keys.map(int.parse).toList(),
    if (adaptive)
      'score_contexts': [
        for (final e in primaryModels.entries)
          if ((e.value as Map)['score_eligible'] != false) e.key,
      ],
    'usable_seconds': seconds.floor(),
    'checking_coverage': coverage,
    'context_model': version,
    'source_sessions': usable.keys.toList(),
    'source_cloud_sessions': [
      for (final run in runs)
        if (usable.containsKey(run['session_id'].toString())) run['cloud_id'],
    ].whereType<String>().toList(),
    'historical_unverified': runs.any(
      (run) =>
          usable.containsKey(run['session_id'].toString()) &&
          run['source'] == 'uploaded_history' &&
          run['dtc_gate'] == 'unverified',
    ),
    if (ready) 'frozen_at': now.toUtc().toIso8601String(),
    'message': ready
        ? 'Reference set. Later drives are checked without further training.'
        : seconds < calibrationUsableSeconds
        ? (adaptive
              ? 'Collect at least 30 minutes of usable sensor data across normal drives.'
              : 'Collect at least 30 minutes of usable airflow data across normal drives. This is a minimum collection gate, not a guarantee of accuracy.')
        : days.length < 3
        ? 'Record on another day. Two days build the reference; a later day checks it.'
        : !idle || !moving
        ? 'Include both normal idling and moving conditions in the fitting drives.'
        : 'More comparable driving is needed on the checking day to establish supported ranges.',
  };
  return (state, ready ? checkedModels : null);
}
