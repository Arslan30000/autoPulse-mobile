import 'dart:convert';

import 'package:autopulse_ai/services/diagnostics/daily_health.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final model = {
    '16': {
      'cityCruising:ordinary': {
        'coef': [3.0, 0.0, 0.0, 0.0, 0.0],
        'threshold': 1.0,
      },
    },
  };
  final start = DateTime(2026, 1, 1, 12);
  List<DiagnosticWindow> windows({int spike = 0, bool missing = false}) => [
    for (var i = 0; i <= 120; i++)
      DiagnosticWindow(
        i,
        start.add(Duration(seconds: 5 * i)),
        'cityCruising:ordinary:later',
        [1, 0, 0, 0, 0],
        {if (!missing || i < 30) 16: (i >= 30 && i < 30 + spike) ? 10 : 3},
        {
          for (final pid in diagnosticSignals.keys)
            pid: pid == 16 ? 'valid' : 'missing',
        },
      ),
  ];
  Map<String, Object?> row(
    String id, {
    int spike = 0,
    bool missing = false,
    bool reference = false,
    int version = 1,
  }) => {
    'id': id,
    'vehicle_key': 'a:car',
    'payload': jsonEncode({
      'session': id,
      'vehicle_key': 'a:car',
      'calibration_phase': 'frozen',
      'reference': reference,
      'reference_version': version,
      'daily_health': buildDailyHealthEvidence(
        windows(spike: spike, missing: missing),
        model,
        startedAt: start,
        endedAt: start.add(const Duration(minutes: 10)),
      ),
    }),
  };
  test(
    'normal, persistent and brief readings produce evidence based scores',
    () {
      final now = start.add(const Duration(hours: 1));
      expect(summarizeDailyHealth([row('normal')], 1, now).first['score'], 100);
      final persistent = summarizeDailyHealth(
        [row('event', spike: 12)],
        1,
        now,
      ).first;
      expect(persistent['event_seconds'], 60);
      expect(persistent['score'], 90);
      expect(
        summarizeDailyHealth([row('spike', spike: 1)], 1, now).first['score'],
        100,
      );
      final absent = summarizeDailyHealth(
        [row('missing', missing: true)],
        1,
        now,
      ).first;
      expect(absent['score'], isNull);
      expect(absent['coverage'], .25);
    },
  );
  test(
    'reference, foreign, duplicate, old-version and future data are excluded',
    () {
      final now = start.add(const Duration(hours: 1));
      expect(
        summarizeDailyHealth(
          [row('train', reference: true), row('old', version: 2)],
          1,
          now,
        ).first['score'],
        isNull,
      );
      final foreign = row('foreign')..['vehicle_key'] = 'b:car';
      expect(summarizeDailyHealth([foreign], 1, now).first['score'], isNull);
      final union = summarizeDailyHealth(
        [row('one'), row('one'), row('overlap')],
        1,
        now,
      ).first;
      expect(union['assessed_seconds'], 600);
      expect(union['drive_count'], 2);
      expect(
        summarizeDailyHealth(
          [row('future')],
          1,
          start.subtract(const Duration(days: 1)),
        ).first['score'],
        isNull,
      );
      expect(
        summarizeDailyHealth([row('provisional')], 0, now).first['score'],
        isNull,
      );
    },
  );
  test(
    'local midnight divides time; a short day cannot inherit yesterday score',
    () {
      final midnight = DateTime(2026, 1, 2);
      final a = midnight
          .subtract(const Duration(minutes: 10))
          .toUtc()
          .toIso8601String();
      final b = midnight
          .add(const Duration(minutes: 2))
          .toUtc()
          .toIso8601String();
      final data = {
        'vehicle_key': 'a:car',
        'payload': jsonEncode({
          'session': 'midnight',
          'vehicle_key': 'a:car',
          'calibration_phase': 'frozen',
          'reference': false,
          'reference_version': 1,
          'daily_health': {
            'schema': 1,
            'signal_pid': 16,
            'total_intervals': [
              [a, b],
            ],
            'assessed_intervals': [
              [a, b],
            ],
            'event_intervals': [],
          },
        }),
      };
      final days = summarizeDailyHealth(
        [data],
        1,
        midnight.add(const Duration(hours: 1)),
      );
      expect(days[0]['score'], isNull);
      expect(days[0]['assessed_seconds'], 120);
      expect(days[1]['score'], 100);
      expect(days[1]['assessed_seconds'], 600);
    },
  );
}
