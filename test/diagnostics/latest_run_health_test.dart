import 'package:autopulse_ai/services/diagnostics/daily_health.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 3, 12);
  Map<String, Object?> row(
    int id,
    DateTime at, {
    double coverage = 1,
    bool reference = false,
    int version = 1,
  }) {
    final end = at.add(const Duration(minutes: 10));
    final assessedEnd = at.add(Duration(seconds: (600 * coverage).round()));
    List<List<String>> interval(DateTime end) => [
      [at.toIso8601String(), end.toIso8601String()],
    ];
    return {
      'id': id,
      'started_at': at.toIso8601String(),
      'ended_at': end.toIso8601String(),
      'vehicle_key': 'owner:car',
      'payload': {
        'session': '$id',
        'vehicle_key': 'owner:car',
        'reference_version': version,
        'calibration_phase': 'frozen',
        'reference': reference,
        'daily_health': {
          'schema': 1,
          'signal_pid': 4,
          'total_intervals': interval(end),
          'assessed_intervals': interval(assessedEnd),
          'event_intervals': <List<String>>[],
        },
      },
    };
  }

  test('latest recording time wins over import id, score and input order', () {
    final old = row(100, DateTime.utc(2026, 12, 1));
    final latest = row(1, DateTime.utc(2026, 12, 2), coverage: .07);
    for (final rows in [
      [old, latest],
      [latest, old],
    ]) {
      final result = summarizeLatestRunHealth(rows, 1, now)!;
      expect(result['recording_id'], 1);
      expect(result['score'], isNull);
      expect(result['coverage'], .07);
      expect(result['status'], 'insufficient');
    }
  });
  test('pending, reference, foreign and old-version never inherit a score', () {
    final old = row(100, DateTime.utc(2026, 12, 1));
    final at = DateTime.utc(2026, 12, 2);
    final missing = row(1, at)..['payload'] = null;
    final corrupt = row(1, at)..['payload'] = '{broken';
    final foreign = row(1, at)..['vehicle_key'] = 'different:car';
    for (final latest in [
      missing,
      corrupt,
      foreign,
      row(1, at, reference: true),
      row(1, at, version: 2),
    ]) {
      expect(summarizeLatestRunHealth([old, latest], 1, now)!['score'], isNull);
    }
    expect(
      summarizeLatestRunHealth(
        [row(1, at, reference: true)],
        1,
        now,
      )!['status'],
      'reference',
    );
    expect(summarizeLatestRunHealth([], 1, now), isNull);
  });
  test(
    'midnight run is assessed as one run and future readings are excluded',
    () {
      final result = summarizeLatestRunHealth(
        [row(1, DateTime(2026, 12, 1, 23, 58).toUtc())],
        1,
        now,
      )!;
      expect(result['score'], 100);
      expect(result['assessed_seconds'], 600);
      expect(
        summarizeLatestRunHealth(
          [row(1, now.add(const Duration(days: 1)))],
          1,
          now,
        ),
        isNull,
      );
    },
  );
}
