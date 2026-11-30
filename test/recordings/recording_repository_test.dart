import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/models/vehicle.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';

import 'fixtures.dart';

void main() {
  sqfliteFfiInit();
  late SqliteObdRecordingRepository store;
  setUp(
    () => store = SqliteObdRecordingRepository(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
      owner: () => null,
    ),
  );
  tearDown(() => store.close());

  test(
    'same-name car profiles show their own completed drive counts',
    () async {
      const original = Vehicle(
        id: 'original',
        make: 'Toyota',
        model: 'Yaris',
        year: 2020,
      );
      final newer = original.copyWith(id: 'newer');
      for (var i = 0; i < 21; i++) {
        await store.finish(await store.start(original, fixtureDevice));
      }
      await store.finish(await store.start(newer, fixtureDevice));
      await store.start(newer, fixtureDevice);
      expect(await store.completedDriveCounts(null), {
        'original': 21,
        'newer': 1,
      });
      expect(await store.completedDriveCounts('another-owner'), isEmpty);
    },
  );

  test(
    '20136 interleaved PID readings paginate into 5034 complete RPM readings',
    () async {
      final id = await store.start(fixtureVehicle, fixtureDevice);
      final db = await store.database;
      // Batch a sizeable synthetic fixture without making 20,000 native calls.
      final batch = db.batch();
      for (var i = 0; i < 20136; i++) {
        final parameter = ObdParameter.values[i % 4];
        final time = DateTime.utc(2026)
            .add(Duration(milliseconds: (i ~/ 4) * 800 + (i % 4) * 100))
            .toIso8601String();
        batch.insert('samples', {
          'session_id': id,
          'pid': parameter.pid,
          'value': i.toDouble(),
          'unit': parameter.unit,
          'quality': 'valid',
          'requested_at': time,
          'received_at': time,
          'latency_ms': 0,
        });
      }
      await batch.commit(noResult: true);
      var before = 0;
      final ids = <int>[];
      while (true) {
        final page = await store.chartSamples(
          id,
          ObdParameter.rpm,
          beforeId: before,
        );
        if (page.isEmpty) break;
        expect(
          page.every((row) => row.sample.parameter == ObdParameter.rpm),
          isTrue,
        );
        ids.addAll(page.map((row) => row.id));
        before = page.first.id;
      }
      expect((await store.recording(id)).sampleCount, 20136);
      expect(ids, hasLength(5034));
      expect(ids.toSet(), hasLength(5034));
      expect(ids.reduce((a, b) => a < b ? a : b), 1);
      expect(ids.reduce((a, b) => a > b ? a : b), 20133);
    },
  );

  test(
    'earlier graph pages exclude other PIDs and sessions without overlap',
    () async {
      final id = await store.start(fixtureVehicle, fixtureDevice);
      final other = await store.start(fixtureVehicle, fixtureDevice);
      for (var i = 0; i < 5; i++) {
        await store.append(id, fixtureSample(i));
        await store.append(id, fixtureSample(i, parameter: ObdParameter.speed));
        await store.append(other, fixtureSample(i));
      }
      final latest = await store.chartSamples(id, ObdParameter.rpm, limit: 2);
      final earlier = await store.chartSamples(
        id,
        ObdParameter.rpm,
        limit: 2,
        beforeId: latest.first.id,
      );
      final first = await store.chartSamples(
        id,
        ObdParameter.rpm,
        limit: 2,
        beforeId: earlier.first.id,
      );
      final combined = [...first, ...earlier, ...latest];
      expect(combined.map((row) => row.sample.value), [
        1000,
        1001,
        1002,
        1003,
        1004,
      ]);
      expect(combined.map((row) => row.id).toSet().length, 5);
      expect(
        await store.chartSamples(
          id,
          ObdParameter.rpm,
          beforeId: first.first.id,
        ),
        isEmpty,
      );
    },
  );

  test('SQLite round trip preserves timestamps, nulls, source, and paginated ordering', () async {
    final id = await store.start(fixtureVehicle, fixtureDevice);
    await store.append(id, fixtureSample(0));
    await store.append(id, fixtureSample(1, status: ObdSampleStatus.noData));
    await store.append(id, fixtureSample(2));
    await store.finish(id);
    final first = await store.samples(id, limit: 2);
    final second = await store.samples(id, afterId: first.last.id, limit: 2);
    expect(first.length, 2);
    expect(second.length, 1);
    expect(second.first.id, greaterThan(first.last.id));
    expect(first.first.sample.source, '7E8');
    expect(first.first.sample.requestedAt, fixtureSample(0).requestedAt);
    expect(first.last.sample.value, isNull);
    expect(first.last.sample.status, ObdSampleStatus.noData);
    final recording = await store.recording(id);
    expect(recording.sampleCount, 3);
    expect(recording.cloudId, isNotEmpty);
    expect(recording.vehicle!.id, isNotEmpty);
    expect(recording.endedAt, isNotNull);
    expect((await store.recording(id)).cloudId, recording.cloudId);
    expect(() => store.append(id, fixtureSample(3)), throwsStateError);
  });

  test(
    'ownership is bound once and other accounts cannot claim or list it',
    () async {
      final id = await store.start(fixtureVehicle, fixtureDevice);
      expect(() => store.claimCompleted(id, 'owner-a'), throwsStateError);
      await store.append(id, fixtureSample(0));
      await store.append(id, fixtureSample(1));
      await store.finish(id);
      await store.claimCompleted(id, 'owner-a');
      expect(await store.listRecordings('owner-b'), isEmpty);
      expect(await store.listRecordings(null), isEmpty);
      expect(await store.listRecordings('owner-a'), hasLength(1));
      expect(() => store.claimCompleted(id, 'owner-b'), throwsStateError);
      expect(() => store.checkpoint(id, 'owner-b', 10), throwsStateError);
      await store.checkpoint(id, 'owner-a', 2);
      expect(() => store.checkpoint(id, 'owner-a', 1), throwsStateError);
    },
  );

  test(
    'invalid measurements and unbounded page requests are rejected',
    () async {
      final id = await store.start(fixtureVehicle, fixtureDevice);
      final valid = fixtureSample(0);
      final invalid = ObdSample(
        parameter: valid.parameter,
        value: double.nan,
        status: valid.status,
        requestedAt: valid.requestedAt,
        receivedAt: valid.receivedAt,
        latencyMs: 0,
      );
      expect(() => store.append(id, invalid), throwsArgumentError);
      expect(() => store.samples(id, limit: 0), throwsArgumentError);
      expect(() => store.samples(id, limit: 1001), throwsArgumentError);
    },
  );

  test(
    'offline vehicle identity remains reusable after assigning a recording',
    () async {
      final vehicle = fixtureVehicle.copyWith(id: 'synthetic-local-id');
      final first = await store.start(vehicle, fixtureDevice);
      await store.finish(first);
      final assigned = await store.claimCompleted(first, 'owner-a');
      final second = await store.start(vehicle, fixtureDevice);
      await store.finish(second);
      expect((await store.recording(second)).ownerId, isNull);
      expect(
        (await store.recording(second)).vehicle!.id,
        isNot(assigned.vehicle!.id),
      );
      final sameAccount = await store.claimCompleted(second, 'owner-a');
      expect(sameAccount.vehicle!.id, assigned.vehicle!.id);
      final third = await store.start(vehicle, fixtureDevice);
      await store.finish(third);
      final otherAccount = await store.claimCompleted(third, 'owner-b');
      expect(otherAccount.vehicle!.id, isNot(assigned.vehicle!.id));
      expect(() => store.claimCompleted(first, 'owner-b'), throwsStateError);
    },
  );

  test(
    'v1 schema migration preserves legacy samples and adds stable identifiers',
    () async {
      await store.close();
      final directory = await Directory.systemTemp.createTemp('obd-migration-');
      addTearDown(() => directory.delete(recursive: true));
      final file = path.join(directory.path, 'recordings.db');
      final old = await databaseFactoryFfi.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: 1,
          singleInstance: true,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE sessions (id INTEGER PRIMARY KEY AUTOINCREMENT, '
              'vehicle_name TEXT NOT NULL, vehicle_year INTEGER NOT NULL, adapter_name TEXT NOT NULL, '
              'started_at TEXT NOT NULL, ended_at TEXT)',
            );
            await db.execute(
              'CREATE TABLE samples (id INTEGER PRIMARY KEY AUTOINCREMENT, '
              'session_id INTEGER NOT NULL REFERENCES sessions(id), pid INTEGER NOT NULL, '
              'value REAL, unit TEXT NOT NULL, quality TEXT NOT NULL, requested_at TEXT NOT NULL, '
              'received_at TEXT NOT NULL, latency_ms INTEGER NOT NULL, ecu_source TEXT)',
            );
          },
        ),
      );
      await old.insert('sessions', {
        'vehicle_name': 'Legacy car',
        'vehicle_year': 2020,
        'adapter_name': 'Adapter',
        'started_at': '2026-01-01T00:00:00Z',
      });
      await old.insert('samples', {
        'session_id': 1,
        'pid': 12,
        'value': 1500.0,
        'unit': 'rpm',
        'quality': 'valid',
        'requested_at': '2026-01-01T00:00:01Z',
        'received_at': '2026-01-01T00:00:01.100Z',
        'latency_ms': 100,
        'ecu_source': '7E8',
      });
      await old.close();
      store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: file,
        owner: () => null,
      );
      final migrated = await store.recording(1);
      expect(migrated.vehicleName, 'Legacy car');
      expect(migrated.vehicle!.make, 'Unknown');
      expect(migrated.cloudId, isNotEmpty);
      expect(migrated.endedAt, isNull);
      expect(migrated.sampleCount, 1);
      expect((await store.samples(1)).single.sample.value, 1500);
      await store.finish(1);
      await store.claimCompleted(1, 'owner-a');
      await store.checkpoint(1, 'owner-a', 1);
      await store.setSyncState(1, 'owner-a', RecordingSyncState.uploading);
      await store.close();
      store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: file,
        owner: () => 'owner-a',
      );
      final reopened = await store.recording(1);
      expect(reopened.cloudId, migrated.cloudId);
      expect(reopened.uploadedSampleId, 1);
      expect(reopened.syncState, RecordingSyncState.uploading);
      await store.close();
    },
  );
}
