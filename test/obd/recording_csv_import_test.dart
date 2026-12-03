import 'dart:convert';
import 'dart:typed_data';

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/models/vehicle.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/recording_csv_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List bytes(String csv) => Uint8List.fromList(utf8.encode(csv));

void main() {
  sqfliteFfiInit();
  const date = '2026-11-25T03:32:48.362Z';
  test(
    'sparse phone CSV is saved with original timestamps and queued',
    () async {
      final store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
        owner: () => 'owner',
      );
      addTearDown(store.close);
      const car = Vehicle(
        id: 'car',
        ownerId: 'owner',
        make: 'Honda',
        model: 'Civic',
        year: 2002,
      );
      final id = await importRecordingCsv(
        store,
        bytes('timestamp_utc,rpm,coolant_temp\n$date,760.5,\n'),
        car,
        'owner',
      );
      final run = await store.recording(id);
      expect(run.syncState, RecordingSyncState.pending);
      expect(run.vehicle?.id, 'car');
      expect(run.startedAt, DateTime.parse(date));
      expect(run.sampleCount, 2);
      expect(await store.listRecordings('another-owner'), isEmpty);
      final samples = await store.samples(id);
      expect(samples.first.sample.value, 760.5);
      expect(samples.last.sample.status, ObdSampleStatus.noData);
      expect(samples.last.sample.parameter, ObdParameter.coolant);
    },
  );

  test('reads native exports and rejects a reading without a timezone', () {
    final rows = parseRecordingCsv(
      bytes('received_at_utc,pid,value,quality,unit\n$date,0C,800,valid,rpm\n'),
      'run',
      'owner',
    );
    expect(rows.single['value'], 800);
    expect(
      () => parseRecordingCsv(
        bytes('timestamp_utc,rpm\n2026-11-25T03:32:48,800\n'),
        'run',
        'owner',
      ),
      throwsFormatException,
    );
  });

  test('mixed export line endings retain all measurements', () {
    final rows = parseRecordingCsv(
      bytes(
        'received_at_utc,pid,value,quality,unit\r\n'
        '$date,0C,800,valid,rpm\n$date,0D,0,valid,km/h\r\n',
      ),
      'run',
      'owner',
    );
    expect(rows.map((r) => r['pid']), [12, 13]);
  });

  test(
    'equivalent CSV exports import once per account and selected car',
    () async {
      final store = SqliteObdRecordingRepository(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
        owner: () => 'owner',
      );
      addTearDown(store.close);
      const car = Vehicle(
        id: 'generic-car',
        ownerId: 'owner',
        make: 'Other',
        model: 'Car',
        year: 2015,
      );
      final first = await importRecordingCsv(
        store,
        bytes('timestamp_utc,rpm,speed\n$date,800,0\n'),
        car,
        'owner',
      );
      final again = await importRecordingCsv(
        store,
        bytes('timestamp_utc,speed,rpm\r\n$date,0.0,800.0\r\n'),
        car,
        'owner',
      );
      expect(again, first);
      expect(await store.listRecordings('owner'), hasLength(1));
      const second = Vehicle(
        id: 'other-car',
        ownerId: 'owner',
        make: 'Other',
        model: 'Car',
        year: 2016,
      );
      expect(
        await importRecordingCsv(
          store,
          bytes('timestamp_utc,rpm,speed\n$date,800,0\n'),
          second,
          'owner',
        ),
        isNot(first),
      );
    },
  );
}
