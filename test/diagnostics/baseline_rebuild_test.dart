import 'dart:convert';

import 'package:autopulse_ai/models/vehicle.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:autopulse_ai/services/recording_csv_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  test(
    'one valid MAF reading selects capability without claiming readiness',
    () async {
      final store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
        owner: () => 'owner',
      );
      addTearDown(store.close);
      const car = Vehicle(
        id: 'any-maf-car',
        ownerId: 'owner',
        make: 'Any',
        model: 'Vehicle',
        year: 2015,
      );
      final id = await importRecordingCsv(
        store,
        utf8.encode(
          'timestamp_utc,rpm,speed,throttle_pos,engine_load,maf\n2026-01-01T00:00:00Z,800,0,10,25,3\n',
        ),
        car,
        'owner',
      );
      final pipeline = VehicleDiagnostics(
        store,
        owner: () => 'owner',
        clock: () => DateTime.utc(2026, 1, 2),
      );
      await pipeline.evaluate(id);
      final state =
          (await pipeline.healthSummary(car.id))!['calibration'] as Map;
      expect(state['state'], 'collecting');
      expect(state['context_model'], 'baseline-snapshot-v2-airflow');
    },
  );
  test('generic CSV backlog, archived rebuild, held-out day and account isolation', () async {
    String? owner = 'owner';
    final store = SqliteObdRecordingRepository(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
      owner: () => owner,
    );
    addTearDown(store.close);
    final pipeline = VehicleDiagnostics(
      store,
      owner: () => owner,
      clock: () => DateTime.utc(2026, 1, 5),
    );
    const car = Vehicle(
      id: 'generic',
      ownerId: 'owner',
      make: 'Any',
      model: 'Vehicle',
      year: 2015,
    );
    final ids = <int, int>{};
    for (final day in [4, 2, 3, 1]) {
      final csv = StringBuffer(
        'timestamp_utc,rpm,speed,throttle_pos,engine_load\n',
      );
      for (var second = 0; second <= 900; second += 3) {
        final moving = second >= 300;
        final at = DateTime.utc(2026, 1, day).add(Duration(seconds: second));
        csv.writeln(
          '${at.toIso8601String()},${moving ? 1800 : 800},${moving ? 40 : 0},${moving ? 20 : 10},${(moving ? 40 : 25) + (day == 4 ? 25 : 0)}',
        );
      }
      ids[day] = await importRecordingCsv(
        store,
        utf8.encode(csv.toString()),
        car,
        'owner',
      );
    }
    await pipeline.refresh();
    expect(pipeline.error, isNull);
    final before = (await pipeline.healthSummary(car.id))!;
    final state = before['calibration'] as Map;
    expect(state['state'], 'frozen');
    expect(state['score_pid'], 4);
    expect(state['source_sessions'], isNot(contains('${ids[4]}')));
    final tested = await pipeline.result(ids[4]!);
    expect(tested!['reference'], false);
    expect(before['latest_run']['recording_id'], ids[4]);
    expect(before['latest_run']['status'], 'ready');
    expect(before['latest_run']['score'], lessThan(100));
    expect(
      (before['daily_health'] as List).singleWhere(
        (d) => d['date'] == '2026-01-04',
      )['score'],
      lessThan(100),
    );
    expect((tested['events'] as List).where((e) => e['pid'] == 4), isNotEmpty);
    final originalRows = await (await store.database).query('samples');
    await pipeline.rebuildBaseline(car.id!);
    final after = (await pipeline.healthSummary(car.id))!;
    final updated = after['calibration'] as Map;
    expect(updated['state'], 'frozen');
    expect(
      updated['reference_version'],
      (state['reference_version'] as int) + 1,
    );
    expect(updated['source_sessions'], isNot(contains('${ids[4]}')));
    expect(updated['reference_history'], hasLength(1));
    expect(
      updated['reference_history'][0]['state']['context_model'],
      state['context_model'],
    );
    expect(updated['reference_history'][0]['reports'], hasLength(4));
    expect(after['latest_run']['recording_id'], ids[4]);
    expect(after['latest_run']['score'], before['latest_run']['score']);
    expect(await (await store.database).query('samples'), originalRows);
    owner = 'another-owner';
    await expectLater(pipeline.rebuildBaseline(car.id!), throwsStateError);
    expect(await pipeline.healthSummary(car.id), isNotNull);
    owner = 'owner';
    // A rejected operation must not poison later queued diagnostics.
    await pipeline.evaluate(ids[4]!);
    expect((await pipeline.result(ids[4]!))!['reference'], false);
  });
}
