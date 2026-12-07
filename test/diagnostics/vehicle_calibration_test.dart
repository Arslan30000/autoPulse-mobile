import 'dart:convert';
import 'dart:io';

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/models/vehicle.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_calibration.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:autopulse_ai/services/driving_context/context_evaluator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> source(
  int id,
  int day, {
  bool moving = true,
  bool poor = false,
}) {
  final start = DateTime(2026, 1, day, 10);
  final windows = [
    for (var i = 0; i <= 132; i++)
      DiagnosticWindow(
        i,
        start.add(Duration(seconds: i * 5)),
        poor
            ? null
            : i < 60 || !moving
            ? 'idling:ordinary:initial'
            : 'cityCruising:ordinary:later',
        [1, i < 60 ? .3 : .7, i < 60 ? 0 : .4, .1, .5],
        {16: i < 60 ? 3 : 8},
        {16: 'valid'},
      ),
  ];
  return {
    'session_id': id,
    'day': '2026-01-${day.toString().padLeft(2, '0')}',
    'started_at': start.toUtc().toIso8601String(),
    'ended_at': start
        .add(const Duration(minutes: 11))
        .toUtc()
        .toIso8601String(),
    'context_model': 'fixture',
    'windows': encodeCalibrationWindows(windows),
  };
}

void main() {
  test(
    'requires quality, days and idle/moving coverage; independent thresholds',
    () {
      final now = DateTime(2026, 1, 5);
      final runs = [source(1, 1), source(2, 2), source(3, 3)];
      expect(
        calibrateVehicle(runs.take(2).toList(), now).$1['progress'],
        lessThan(100),
      );
      expect(
        calibrateVehicle([
          source(1, 1),
          source(2, 2),
          source(3, 3, poor: true),
        ], now).$2,
        isNull,
      );
      expect(
        calibrateVehicle([
          source(1, 1, moving: false),
          source(2, 2, moving: false),
          source(3, 3, moving: false),
        ], now).$2,
        isNull,
      );
      final (state, models) = calibrateVehicle(runs, now);
      expect(state['state'], 'frozen');
      expect(state['progress'], 100);
      expect(state['usable_seconds'], 1980);
      expect(state['qualified_drives'], 3);
      expect(
        (models!['16'] as Map).values.every(
          (m) => (m['calibration_windows'] as int) >= 20,
        ),
        isTrue,
      );
      expect(
        calibrateVehicle([...runs, source(4, 1)], now).$1['usable_seconds'],
        1980,
      );
      expect(calibrateVehicle(runs, DateTime(2026, 1, 2)).$2, isNull);
    },
  );

  sqfliteFfiInit();
  test(
    'version 4 upgrade preserves recordings and adds local calibration tables',
    () async {
      final file = File('build/calibration-upgrade-test.sqlite');
      await file.parent.create(recursive: true);
      if (await file.exists()) await file.delete();
      SqliteObdRecordingRepository open() => SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: file.absolute.path,
        owner: () => null,
      );
      var store = open();
      try {
        final id = await store.start(
          const Vehicle(
            id: 'upgrade-car',
            make: 'Toyota',
            model: 'Yaris',
            year: 2020,
          ),
          const ObdDevice(name: 'Fixture', address: '00'),
        );
        await store.finish(id);
        final db = await store.database;
        await db.execute('DROP TABLE diagnostic_calibration_runs');
        await db.execute('DROP TABLE diagnostic_calibrations');
        await db.execute('PRAGMA user_version = 4');
        await store.close();
        store = open();
        expect((await store.recording(id)).vehicle?.id, 'upgrade-car');
        expect(
          await (await store.database).query('diagnostic_calibrations'),
          isEmpty,
        );
        expect(await (await store.database).getVersion(), 5);
      } finally {
        await store.close();
        if (await file.exists()) await file.delete();
      }
    },
  );
  test('reference and progress survive reopen; later drives cannot train or leak accounts', () async {
    final file = File('build/calibration-lifecycle-test.sqlite');
    await file.parent.create(recursive: true);
    if (await file.exists()) await file.delete();
    var owner = 'owner-a';
    var now = DateTime(2026, 1, 1, 11);
    SqliteObdRecordingRepository open() => SqliteObdRecordingRepository(
      factory: databaseFactoryFfi,
      databasePath: file.absolute.path,
      owner: () => owner,
    );
    var store = open();
    VehicleDiagnostics service() => VehicleDiagnostics(
      store,
      owner: () => owner,
      clock: () => now,
      contextOverride: const RulesContextEvaluator(),
    );
    var pipeline = service();
    addTearDown(() async {
      pipeline.dispose();
      await store.close();
      if (await file.exists()) await file.delete();
    });
    Future<int> record(int day, {double offset = 0, bool clean = true}) async {
      final start = DateTime(2026, 1, day, 10);
      final id = await store.start(
        const Vehicle(id: 'car-a', make: 'Toyota', model: 'Yaris', year: 2020),
        const ObdDevice(name: 'Fixture', address: '00'),
      );
      final db = await store.database;
      await db.update(
        'sessions',
        {'started_at': start.toUtc().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
      final batch = db.batch();
      for (var i = 0; i <= 660; i++) {
        final cruising = i >= 300;
        final at = start.add(Duration(seconds: i)).toUtc().toIso8601String();
        for (final e in {
          ObdParameter.rpm: cruising ? 2100 : 900,
          ObdParameter.speed: cruising ? 45 : 0,
          ObdParameter.load: 30 + offset,
          ObdParameter.throttle: cruising ? 18 : 8,
          ObdParameter.maf: cruising ? 8 : 3,
          ObdParameter.coolant: 85,
          ObdParameter.intake: 25,
          ObdParameter.shortTrim: 2,
          ObdParameter.longTrim: -2,
        }.entries) {
          batch.insert('samples', {
            'session_id': id,
            'pid': e.key.pid,
            'value': e.value,
            'unit': e.key.unit,
            'quality': 'valid',
            'requested_at': at,
            'received_at': at,
            'latency_ms': 0,
          });
        }
      }
      await batch.commit(noResult: true);
      await store.finish(id);
      if (clean) {
        await pipeline.attachScan(id, {'complete': true, 'blocked': false});
      }
      await pipeline.evaluate(id);
      expect(pipeline.error, isNull);
      return id;
    }

    await record(1);
    var summary = (await pipeline.healthSummary('car-a'))!;
    expect(summary['calibration']['state'], 'collecting');
    final firstProgress = summary['calibration']['progress'];
    pipeline.dispose();
    await store.close();
    store = open();
    pipeline = service();
    expect(
      (await pipeline.healthSummary('car-a'))!['calibration']['progress'],
      firstProgress,
    );
    now = DateTime(2026, 1, 2, 11);
    await record(2);
    now = DateTime(2026, 1, 3, 11);
    final referenceId = await record(3);
    summary = (await pipeline.healthSummary('car-a'))!;
    expect(summary['calibration']['state'], 'frozen');
    expect((summary['daily_health'] as List).first['score'], isNull);
    final db = await store.database;
    final reference = jsonEncode(await db.query('diagnostic_references'));
    now = DateTime(2026, 1, 4, 11);
    await record(4, offset: 12);
    summary = (await pipeline.healthSummary('car-a'))!;
    expect(summary['daily_health'][0]['score'], lessThan(100));
    expect(
      summary['daily_health'][0]['assessed_seconds'],
      greaterThanOrEqualTo(300),
    );
    expect(jsonEncode(await db.query('diagnostic_references')), reference);
    await pipeline.refresh();
    expect(jsonEncode(await db.query('diagnostic_references')), reference);
    owner = 'owner-b';
    expect(await pipeline.result(referenceId), isNull);
    expect(
      (await pipeline.healthSummary('car-a'))!['calibration']['progress'],
      0,
    );
  });
}
