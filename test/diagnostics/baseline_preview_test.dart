import 'dart:convert';

import 'package:autopulse_ai/services/diagnostics/daily_health.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1);
  final model = {
    '4': {
      'cityCruising:ordinary': {
        'coef': [25.0, 0.0, 0.0, 0.0, 0.0],
        'threshold': 50.0,
        'score_eligible': false,
      },
    },
  };
  final windows = [
    for (var i = 0; i <= 12; i++)
      DiagnosticWindow(
        i,
        start.add(Duration(seconds: i * 5)),
        'cityCruising:ordinary:later',
        [1, .6, .3, .2, 0],
        {4: 40},
        {4: 'valid'},
      ),
  ];
  test(
    'short reference preview is labelled and cannot alter validated scoring',
    () {
      final before = jsonEncode(model);
      final preview = buildBaselinePreview(
        windows,
        model,
        startedAt: start,
        endedAt: start.add(const Duration(minutes: 1)),
        signalPid: 4,
        reference: true,
      );
      expect(preview['score'], 100);
      expect(preview['reference_replay'], true);
      expect(preview['experimental'], true);
      expect(preview['uncertain_models'], true);
      expect(preview['assessed_seconds'], 60);
      expect(jsonEncode(model), before);
      expect(
        scoreDiagnosticWindows(windows, model)['checks']['4']['scored'],
        0,
      );
    },
  );
  test('no usable comparison never manufactures a number', () {
    final p = buildBaselinePreview(
      [],
      model,
      startedAt: start,
      endedAt: start.add(const Duration(minutes: 1)),
      signalPid: 4,
      reference: false,
    );
    expect(p['score'], isNull);
    expect(p['coverage'], 0);
  });
}
