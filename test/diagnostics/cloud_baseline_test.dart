import 'dart:convert';

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/models/vehicle.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:autopulse_ai/services/driving_context/context_evaluator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const ownerId = 'owner-a';
const car = Vehicle(
  id: 'yaris-id',
  ownerId: ownerId,
  make: 'Toyota',
  model: 'Yaris',
  year: 2020,
);

(Map<String, dynamic>, List<Map<String, dynamic>>) cloudRun(
  int day, {
  double shift = 0,
}) {
  final start = DateTime.utc(2026, 1, day, 10);
  final id = 'uploaded-run-$day';
  final samples = <Map<String, dynamic>>[];
  for (var i = 0; i <= 660; i++) {
    final moving = i >= 300;
    final at = start.add(Duration(seconds: i)).toIso8601String();
    for (final e in {
      ObdParameter.rpm: moving ? 2100 : 900,
      ObdParameter.speed: moving ? 45 : 0,
      ObdParameter.load: 30 + shift,
      ObdParameter.throttle: moving ? 18 : 8,
      ObdParameter.maf: moving ? 8 : 3,
      ObdParameter.coolant: 85,
      ObdParameter.intake: 25,
      ObdParameter.shortTrim: 2,
      ObdParameter.longTrim: -2,
    }.entries) {
      samples.add({
        'session_id': id,
        'owner_id': ownerId,
        'sample_id': samples.length + 1,
        'pid': e.key.pid,
        'value': e.value,
        'unit': e.key.unit,
        'quality': 'valid',
        'requested_at': at,
        'received_at': at,
        'latency_ms': 0,
        'ecu_source': null,
      });
    }
  }
  return (
    {
      'id': id,
      'owner_id': ownerId,
      'vehicle_id': car.id,
      'vehicle_name': car.displayName,
      'adapter_name': 'Synthetic',
      'started_at': start.toIso8601String(),
      'ended_at': start.add(const Duration(minutes: 11)).toIso8601String(),
      'sample_count': samples.length,
      'uploaded_at': DateTime.utc(2026, 1, day, 11).toIso8601String(),
      'storage_format': 'rows-v1',
    },
    samples,
  );
}

Stream<List<Map<String, dynamic>>> pages(
  List<Map<String, dynamic>> samples,
) async* {
  for (var start = 0; start < samples.length; start += 1000) {
    yield samples.sublist(start, (start + 1000).clamp(0, samples.length));
  }
}

void main() {
  sqfliteFfiInit();
  test(
    'a missing earlier cloud run cannot be skipped to train on later data',
    () async {
      final store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
        owner: () => ownerId,
      );
      addTearDown(store.close);
      final pipeline = VehicleDiagnostics(
        store,
        owner: () => ownerId,
        clock: () => DateTime.utc(2026, 1, 5),
      );
      addTearDown(pipeline.dispose);
      final remote = [for (var d = 1; d <= 4; d++) cloudRun(d)];
      for (final r in remote.skip(1)) {
        await store.importCloudPages(r.$1, car, pages(r.$2), ownerId);
      }
      pipeline.beginCloudHistory(ownerId);
      await pipeline.completeCloudHistory(
        ownerId,
        remote.map((r) => r.$1).toList(),
        keepRestoring: true,
      );
      expect(pipeline.error, isNotNull);
      expect(
        (await pipeline.healthSummary(car.id))!['calibration']['state'],
        'collecting',
      );
      await store.importCloudPages(
        remote.first.$1,
        car,
        pages(remote.first.$2),
        ownerId,
      );
      await pipeline.completeCloudHistory(
        ownerId,
        remote.map((r) => r.$1).toList(),
      );
      final summary = (await pipeline.healthSummary(car.id))!;
      expect(pipeline.error, isNull);
      expect(summary['calibration']['state'], 'frozen');
      expect(summary['baseline_features'], isNotEmpty);
      expect(summary['latest_run']['score'], 100);
      final runs = summary['run_health'] as List;
      expect(runs.length, 4);
      expect(runs.first['recording_id'], summary['latest_run']['recording_id']);
      expect(runs.first['score'], 100);
      expect(runs.skip(1).every((r) => r['score'] == null), isTrue);
    },
  );
  test('two fresh phones rebuild same cloud reference; later cloud drives only score', () async {
    final remote = [
      for (var d = 1; d <= 4; d++) cloudRun(d, shift: d == 4 ? 12 : 0),
    ];
    final fingerprints = <String>[];
    final artifacts = <String>[];
    for (final (reverse, partial) in [
      (false, false),
      (true, false),
      (true, true),
    ]) {
      var signedInOwner = ownerId;
      final store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
        owner: () => signedInOwner,
      );
      final pipeline = VehicleDiagnostics(
        store,
        owner: () => signedInOwner,
        clock: () => DateTime.utc(2026, 1, partial ? 6 : 4, 12),
        contextOverride: const RulesContextEvaluator(),
      );
      try {
        if (partial) {
          // Unfinished newer local calibration must not contaminate the
          // earlier, chronological reference reconstructed from cloud history.
          for (final entry in [remote[3], cloudRun(5)]) {
            await store.importCloudPages(
              entry.$1,
              car,
              pages(entry.$2),
              ownerId,
            );
            final rows = await (await store.database).query(
              'sessions',
              columns: ['id'],
              where: 'cloud_id = ?',
              whereArgs: [entry.$1['id']],
            );
            final id = rows.single['id'] as int;
            await pipeline.attachScan(id, {
              'complete': true,
              'blocked': false,
              'codes': [],
            });
            await pipeline.evaluate(id);
          }
          for (final entry in [remote[0], remote[2]]) {
            await store.importCloudPages(
              entry.$1,
              car,
              pages(entry.$2),
              ownerId,
            );
          }
          await pipeline.completeCloudHistory(
            ownerId,
            remote.take(3).map((entry) => entry.$1).toList(),
          );
          expect(
            (await pipeline.healthSummary(car.id))!['calibration']['state'],
            'collecting',
          );
        }
        pipeline.beginCloudHistory(ownerId);
        for (final entry in reverse ? remote.reversed : remote) {
          await store.importCloudPages(entry.$1, car, pages(entry.$2), ownerId);
          // Restoration may complete in any order. It must not train a partial set.
          await pipeline.evaluateRestored(entry.$1['id'] as String, ownerId);
        }
        expect(
          (await pipeline.healthSummary(car.id))!['calibration']['state'],
          'collecting',
        );
        await pipeline.completeCloudHistory(ownerId, [
          ...remote.reversed.map((e) => e.$1),
          if (partial) {...cloudRun(5).$1, 'id': 'missing-yaris-run'},
        ]);
        expect(pipeline.error, partial ? isNotNull : isNull);
        final summary = (await pipeline.healthSummary(car.id))!;
        final state = summary['calibration'] as Map;
        expect(state['state'], 'frozen');
        expect(state['score_pid'], 4);
        expect(
          state['context_model'],
          'baseline-snapshot-v2-yaris-all-sensors-load',
        );
        expect(state['historical_unverified'], true);
        expect(state['source_cloud_sessions'], [
          'uploaded-run-1',
          'uploaded-run-2',
          'uploaded-run-3',
        ]);
        expect(
          DateTime.parse(state['frozen_at'] as String),
          DateTime.utc(2026, 1, 3, 10, 11),
        );
        expect(
          (summary['daily_health'] as List).firstWhere(
            (day) => day['date'] == '2026-01-04',
          )['score'],
          lessThan(100),
        );
        final latest = (await store.listRecordings(ownerId))
            .firstWhere((run) => run.cloudId == 'uploaded-run-4');
        final report = (await pipeline.result(latest.id))!;
        final trace = (await pipeline.chart(latest.id, report))[4]!;
        expect(trace.first.seconds, 0);
        expect(trace.last.seconds, 660);
        expect(
          trace.any((point) => point.high != null && point.value > point.high!),
          isTrue,
        );
        final reference =
            (await (await store.database).query('diagnostic_references'))
                    .single['payload']
                as String;
        artifacts.add(reference);
        fingerprints.add(state['reference_id'] as String);
        signedInOwner = 'other-account';
        expect(await pipeline.chart(latest.id, report), isEmpty);
        final other = (await pipeline.healthSummary(car.id))!;
        expect(other['saved'], 0);
        expect(
          (other['daily_health'] as List).every((day) => day['score'] == null),
          isTrue,
        );
        signedInOwner = ownerId;
        expect(
          (await pipeline.healthSummary(car.id))!['daily_health'],
          summary['daily_health'],
        );
        await pipeline.completeCloudHistory(ownerId, [
          ...remote.map((e) => e.$1),
          {...cloudRun(5).$1, 'id': 'missing-run', 'vehicle_id': 'other-car'},
        ]);
        expect(pipeline.error, isNotNull);
        expect(
          (await pipeline.healthSummary(car.id))!['daily_health'],
          summary['daily_health'],
        );
        expect(
          (await (await store.database).query('diagnostic_references'))
              .single['payload'],
          reference,
        );
        final scans = await (await store.database).query('diagnostic_scans');
        // Preserve scans originally captured on this phone; restoration must
        // never invent scans for the historical cloud recordings.
        expect(scans.length, partial ? 2 : 0);
        expect(
          (await pipeline.healthSummary(
            'another-yaris-id',
          ))!['calibration']['progress'],
          0,
        );
      } finally {
        pipeline.dispose();
        await store.close();
      }
    }
    expect(artifacts[0], artifacts[1]);
    expect(artifacts[0], artifacts[2]);
    expect(fingerprints[0], fingerprints[1]);
    expect(fingerprints[0], fingerprints[2]);
  });
  test(
    'only complete, owner-matched drives can contribute to calibration',
    () async {
      final store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
        owner: () => ownerId,
      );
      final pipeline = VehicleDiagnostics(
        store,
        owner: () => ownerId,
        clock: () => DateTime.utc(2026, 1, 5),
        contextOverride: const RulesContextEvaluator(),
      );
      addTearDown(() async {
        pipeline.dispose();
        await store.close();
      });
      final remote = [for (var d = 1; d <= 3; d++) cloudRun(d)];
      for (final e in remote.take(2)) {
        await store.importCloudPages(e.$1, car, pages(e.$2), ownerId);
      }
      await pipeline.completeCloudHistory(
        ownerId,
        remote.map((e) => e.$1).toList(),
      );
      expect(pipeline.error, isNotNull);
      expect(
        await (await store.database).query('diagnostic_calibration_runs'),
        hasLength(2),
      );
      for (final mutation in [
        {'owner_id': 'another-owner'},
        {'vehicle_id': 'another-car'},
        {'sample_count': 1},
      ]) {
        await pipeline.completeCloudHistory(ownerId, [
          {...remote.first.$1, ...mutation},
        ]);
        expect(pipeline.error, isNotNull);
        expect(
          await (await store.database).query('diagnostic_references'),
          isEmpty,
        );
      }
      // Legitimately restored data with known local fault evidence is excluded.
      final third = remote[2];
      await store.importCloudPages(third.$1, car, pages(third.$2), ownerId);
      final rows = await (await store.database).query(
        'sessions',
        columns: ['id'],
        where: 'cloud_id = ?',
        whereArgs: [third.$1['id']],
      );
      await pipeline.attachScan(rows.single['id'] as int, {
        'complete': true,
        'blocked': true,
        'codes': [],
      });
      await pipeline.completeCloudHistory(
        ownerId,
        remote.map((e) => e.$1).toList(),
      );
      final state = (await pipeline.healthSummary(car.id))!['calibration'];
      expect(state['state'], 'collecting');
      expect(state['qualified_drives'], 2);
      expect(jsonDecode(jsonEncode(state))['progress'], lessThan(100));
    },
  );
}
