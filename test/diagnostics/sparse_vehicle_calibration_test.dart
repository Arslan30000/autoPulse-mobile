import 'dart:io';

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_calibration.dart';
import 'package:autopulse_ai/services/driving_context/context_evaluator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('slow temperature-only snapshots support independent calibration', () {
    final runs = <Map<String, dynamic>>[];
    final fixture = Platform.environment['AUTOPULSE_SPARSE_CSV_DIR'];
    final files =
        fixture == null
              ? <File>[]
              : Directory(fixture)
                    .listSync()
                    .whereType<File>()
                    .where((f) => f.path.endsWith('.csv'))
                    .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (var day = 0; day < (fixture == null ? 3 : files.length); day++) {
      final samples = <ObdSample>[];
      void add(DateTime at, ObdParameter parameter, double? value) {
        samples.add(
          ObdSample(
            parameter: parameter,
            value: value,
            status: value == null
                ? ObdSampleStatus.noData
                : ObdSampleStatus.valid,
            requestedAt: at,
            receivedAt: at,
            latencyMs: 0,
          ),
        );
      }

      if (fixture == null) {
        final start = DateTime.utc(2026, 11, day + 20);
        for (var sec = 0; sec <= 900; sec += 4) {
          final at = start.add(Duration(seconds: sec));
          add(at, ObdParameter.rpm, sec < 450 ? 800 : 1700);
          add(at, ObdParameter.speed, sec < 450 ? 0 : 35);
          add(at, ObdParameter.load, 30);
          add(at, ObdParameter.throttle, 12);
          add(at, ObdParameter.coolant, 84);
        }
      } else {
        for (final line in files[day].readAsLinesSync().skip(1)) {
          final row = line.split(',');
          final at = DateTime.parse(row.first);
          for (final entry in {
            5: ObdParameter.coolant,
            6: ObdParameter.load,
            7: ObdParameter.intake,
            9: ObdParameter.rpm,
            10: ObdParameter.speed,
            11: ObdParameter.throttle,
          }.entries) {
            add(at, entry.value, double.tryParse(row[entry.key]));
          }
        }
      }
      final start = samples.first.receivedAt;
      final windows = diagnosticWindows(
        samples,
        const RulesContextEvaluator(),
        sparse: true,
      );
      runs.add({
        'session_id': day,
        'day': start.toIso8601String().substring(0, 10),
        'started_at': start.toIso8601String(),
        'ended_at': samples.last.receivedAt.toIso8601String(),
        'context_model': 'rules-v1-sparse-v1',
        'adaptive_signals': true,
        'windows': encodeCalibrationWindows(windows),
      });
    }
    final (state, model) = calibrateVehicle(runs, DateTime.utc(2026, 12, 1));
    if (fixture != null) {
      // ignore: avoid_print
      print(state);
    }
    expect(state['state'], 'frozen');
    expect(model, contains('5'));
    expect(model, isNot(contains('16')));
    expect(state['score_pid'], fixture == null ? 5 : anyOf(5, 15));
  });
}
