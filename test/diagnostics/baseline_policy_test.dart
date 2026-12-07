import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/services/diagnostics/baseline_context.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_calibration.dart';
import 'package:flutter_test/flutter_test.dart';

List<ObdSample> snapshots({bool reverse = false, double shift = 0}) {
  final result = <ObdSample>[];
  for (var i = 0; i <= 900; i += 3) {
    final at = DateTime.utc(2026).add(Duration(seconds: i));
    final values = {
      ObdParameter.rpm: i < 200 ? 800.0 : 1800.0,
      ObdParameter.speed: i < 200 ? 0.0 : 40.0,
      ObdParameter.load: 25.0 + shift + (i % 21),
      ObdParameter.throttle: 10.0 + (i % 9),
      ObdParameter.coolant: 85.0,
      ObdParameter.maf: 6.0,
      ObdParameter.intake: 25.0,
      ObdParameter.shortTrim: -2.0,
      ObdParameter.longTrim: 4.0,
    };
    for (final p in reverse ? values.keys.toList().reversed : values.keys) {
      result.add(
        ObdSample(
          parameter: p,
          value: values[p],
          status: ObdSampleStatus.valid,
          requestedAt: at,
          receivedAt: at,
          latencyMs: 0,
          source: 'iOS CSV snapshot',
        ),
      );
    }
  }
  return result;
}

void main() {
  const policy = BaselineContextEvaluator(load: true);
  test('nearest-neighbour ties are independent of prototype order', () {
    final prototypes = [
      for (var i = 0; i < 30; i++) [.2, .3, .1, 0.0, i.toDouble()],
    ];
    Map<String, dynamic> model(List rows) => {
      'method': 'nearest_neighbors',
      'scales': [1.0, 1.0, 1.0, 1.0],
      'prototypes': rows,
    };
    expect(diagnosticExpected(model(prototypes), [1, .2, .3, .1, 0]), 14.5);
    expect(
      diagnosticExpected(model(prototypes.reversed.toList()), [
        1,
        .2,
        .3,
        .1,
        0,
      ]),
      14.5,
    );
  });
  test('uncertain learned comparisons cannot create a reassuring score', () {
    final windows = [
      for (var i = 0; i < 4; i++)
        DiagnosticWindow(
          i,
          DateTime.utc(2026).add(Duration(seconds: i * 5)),
          'cityCruising:ordinary:later',
          [1, .6, .3, .2, 0],
          {4: 70},
          {4: 'valid'},
        ),
    ];
    final model = {
      'coef': [25.0, 0.0, 0.0, 0.0, 0.0],
      'threshold': 10.0,
      'score_eligible': false,
    };
    final blocked = scoreDiagnosticWindows(windows, {
      '4': {'cityCruising:ordinary': model},
    });
    expect(blocked['checks']['4']['scored'], 0);
    expect(blocked['checks']['4']['quality']['uncertainReference'], 4);
    expect(blocked['events'], isEmpty);
    final allowed = scoreDiagnosticWindows(windows, {
      '4': {
        'cityCruising:ordinary': {...model, 'score_eligible': true},
      },
    });
    expect(allowed['events'], hasLength(1));
  });
  test('simultaneous PID permutation preserves new-policy windows', () {
    final a = diagnosticWindows(snapshots(), policy, sparse: true);
    final b = diagnosticWindows(snapshots(reverse: true), policy, sparse: true);
    expect(encodeCalibrationWindows(a), encodeCalibrationWindows(b));
  });
  test('load target cannot change its own predictors or comparison group', () {
    final a = diagnosticWindows(snapshots(), policy, sparse: true);
    final b = diagnosticWindows(snapshots(shift: 20), policy, sparse: true);
    expect(a.length, b.length);
    for (var i = 0; i < a.length; i++) {
      expect(a[i].inputs, b[i].inputs);
      expect(a[i].context, b[i].context);
      if (a[i].values.containsKey(4)) {
        expect(b[i].values[4], a[i].values[4]! + 20);
      }
    }
  });
  test(
    'Yaris load requires all extra sensors and excludes the measured load',
    () {
      const yaris = BaselineContextEvaluator.yarisLoad();
      final original = diagnosticWindows(snapshots(), yaris, sparse: true);
      final shifted = diagnosticWindows(
        snapshots(shift: 20),
        yaris,
        sparse: true,
      );
      expect(
        original.map((window) => window.inputs),
        shifted.map((window) => window.inputs),
      );
      final usable = original.firstWhere((window) => window.context != null);
      expect(usable.inputs.skip(5), [.06, .85, .25, -.02, .04]);
      final missingMaf = diagnosticWindows(
        snapshots()
            .where((sample) => sample.parameter != ObdParameter.maf)
            .toList(),
        yaris,
        sparse: true,
      );
      expect(missingMaf.every((window) => window.context == null), isTrue);
    },
  );
  test('nearest neighbours use the extra features for the Yaris reference', () {
    final model = {
      'method': 'nearest_neighbors',
      'scales': List<double>.filled(9, 1),
      'prototypes': [
        for (var i = 0; i < 30; i++)
          [
            ...List<double>.filled(8, 0),
            i < 15 ? 0.0 : 1.0,
            i < 15 ? 10.0 : 80.0,
          ],
      ],
    };
    expect(diagnosticExpected(model, [1, ...List<double>.filled(8, 0), 1]), 80);
  });
}
