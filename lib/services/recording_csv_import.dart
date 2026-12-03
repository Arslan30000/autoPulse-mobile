import 'dart:convert';

import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/models/vehicle.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';

const recordingCsvMaxBytes = 20 * 1024 * 1024;

Future<int> importRecordingCsv(
  SqliteObdRecordingRepository store,
  Uint8List bytes,
  Vehicle vehicle,
  String owner,
) async {
  if (vehicle.id == null || vehicle.ownerId != owner) {
    throw const FormatException('Select a car in this account first.');
  }
  final rows = await compute(
    (Uint8List data) => parseRecordingCsv(data, 'csv-import', owner),
    bytes,
  );
  final fingerprint = await compute(_fingerprint, rows);
  var id = const Uuid().v5(
    Namespace.url.value,
    '$owner:${vehicle.id}:csv-v2:$fingerprint',
  );
  // Compare legacy/cloud copies too: formatting, column order and export IDs
  // are not new measurements. Account and selected car remain part of identity.
  final db = await store.database;
  final candidates = await db.rawQuery(
    '''SELECT s.id, s.cloud_id FROM sessions s
    WHERE s.owner_id = ? AND s.vehicle_id = ?
      AND julianday(s.started_at) = julianday(?)
      AND julianday(s.ended_at) = julianday(?)
      AND (SELECT COUNT(*) FROM samples r WHERE r.session_id = s.id) = ?''',
    [
      owner,
      vehicle.id,
      rows.first['received_at'],
      rows.last['received_at'],
      rows.length,
    ],
  );
  for (final candidate in candidates) {
    final previous = await db.query(
      'samples',
      where: 'session_id = ?',
      whereArgs: [candidate['id']],
    );
    if (await compute(_fingerprint, previous) == fingerprint) {
      id = candidate['cloud_id'] as String;
      break;
    }
  }
  for (final row in rows) {
    row['session_id'] = id;
  }
  return store.importCloud(
    {
      'id': id,
      'owner_id': owner,
      'vehicle_name': vehicle.displayName,
      'adapter_name': 'CSV import',
      'started_at': rows.first['received_at'],
      'ended_at': rows.last['received_at'],
      'sample_count': rows.length,
    },
    vehicle,
    rows,
    owner,
    pendingCsv: true,
  );
}

List<Map<String, dynamic>> parseRecordingCsv(
  Uint8List bytes,
  String id,
  String owner,
) {
  if (bytes.length > recordingCsvMaxBytes) {
    throw const FormatException('Choose a CSV smaller than 20 MB.');
  }
  final text = utf8
      .decode(bytes)
      .replaceFirst(RegExp(r'^\uFEFF'), '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final converter = CsvToListConverter(
    eol: '\n',
    shouldParseNumbers: false,
    allowInvalid: false,
  );
  final records = converter.convert(text);
  if (records.isEmpty) throw const FormatException('The CSV is empty.');
  final headers = records.first
      .map((cell) => cell.toString().trim().toLowerCase())
      .toList();
  if (headers.toSet().length != headers.length) {
    throw const FormatException('The CSV has duplicate column names.');
  }
  final wide = headers.contains('timestamp_utc');
  final timestamp = wide ? 'timestamp_utc' : 'received_at_utc';
  if (!headers.contains(timestamp) ||
      (!wide && !['pid', 'value', 'quality'].every(headers.contains))) {
    throw const FormatException(
      'Choose an AutoPulseAI export or a supported OBD CSV with UTC timestamps.',
    );
  }
  final wideSignals = {
    'rpm': ObdParameter.rpm,
    'speed': ObdParameter.speed,
    'coolant_temp': ObdParameter.coolant,
    'iat': ObdParameter.intake,
    'engine_load': ObdParameter.load,
    'throttle_pos': ObdParameter.throttle,
    'intake_map': ObdParameter.map,
    'maf': ObdParameter.maf,
    'short_fuel_trim': ObdParameter.shortTrim,
    'long_fuel_trim': ObdParameter.longTrim,
  };
  final supported = wideSignals.entries
      .where((e) => headers.contains(e.key))
      .toList();
  final byPid = {for (final p in ObdParameter.values) p.pid: p};
  final result = <Map<String, dynamic>>[];
  final sessions = <String>{};
  DateTime parseTime(String raw) {
    final time = DateTime.tryParse(raw);
    if (time == null ||
        !RegExp(r'(?:Z|[+-]\d\d:?\d\d)$', caseSensitive: false).hasMatch(raw)) {
      throw const FormatException(
        'Each reading needs a timestamp with a timezone.',
      );
    }
    return time.toUtc();
  }

  for (final record in records.skip(1)) {
    if (record.every((cell) => cell.toString().trim().isEmpty)) continue;
    if (record.length != headers.length) {
      throw const FormatException('A CSV row has the wrong number of columns.');
    }
    String cell(String name) {
      final index = headers.indexOf(name);
      return index < 0 ? '' : record[index].toString().trim();
    }

    if (cell('session_id').isNotEmpty) sessions.add(cell('session_id'));
    if (sessions.length > 1) {
      throw const FormatException('Choose one recording per CSV file.');
    }
    final at = parseTime(cell(timestamp));
    void add(
      ObdParameter parameter,
      String raw,
      String quality,
      DateTime requested,
      int latency,
      String unit,
    ) {
      if (requested.isAfter(at)) {
        throw const FormatException(
          'A reading cannot arrive before it was requested.',
        );
      }
      final value = raw.isEmpty ? null : double.tryParse(raw);
      if ((raw.isNotEmpty && (value == null || !value.isFinite)) ||
          (quality == 'valid') != (value != null) ||
          !ObdSampleStatus.values.any((status) => status.name == quality)) {
        throw const FormatException(
          'The CSV contains a reading with an invalid value or quality.',
        );
      }
      result.add({
        'session_id': id,
        'sample_id': result.length + 1,
        'owner_id': owner,
        'pid': parameter.pid,
        'value': value,
        'quality': quality,
        'unit': unit,
        'requested_at': requested.toIso8601String(),
        'received_at': at.toIso8601String(),
        'latency_ms': latency,
        'ecu_source': wide
            ? 'iOS CSV snapshot'
            : (cell('ecu_source').isEmpty ? null : cell('ecu_source')),
      });
    }

    if (wide) {
      for (final entry in supported) {
        final value = cell(entry.key);
        add(
          entry.value,
          value,
          value.isEmpty ? 'noData' : 'valid',
          at,
          0,
          entry.value.unit,
        );
      }
    } else {
      final pid = int.tryParse(
        cell('pid').replaceFirst(RegExp(r'^0x', caseSensitive: false), ''),
        radix: 16,
      );
      final parameter = byPid[pid];
      if (parameter == null) continue;
      final requested = cell('requested_at_utc');
      final rawLatency = cell('latency_ms');
      final latency = rawLatency.isEmpty ? 0 : int.tryParse(rawLatency);
      if (latency == null || latency < 0) {
        throw const FormatException(
          'The CSV contains an invalid reading latency.',
        );
      }
      final unit = cell('unit');
      if (unit.isNotEmpty &&
          unit != parameter.unit &&
          !(parameter.unit == 'C' && unit == '°C')) {
        throw const FormatException('The CSV uses unsupported sensor units.');
      }
      add(
        parameter,
        cell('value'),
        cell('quality'),
        requested.isEmpty ? at : parseTime(requested),
        latency,
        parameter.unit,
      );
    }
  }
  if (!result.any((row) => row['quality'] == 'valid')) {
    throw const FormatException(
      'The CSV has no usable supported sensor readings.',
    );
  }
  result.sort((a, b) {
    final order = DateTime.parse(a['received_at'] as String)
        .compareTo(DateTime.parse(b['received_at'] as String));
    return order == 0
        ? (a['sample_id'] as int).compareTo(b['sample_id'] as int)
        : order;
  });
  for (var index = 0; index < result.length; index++) {
    result[index]['sample_id'] = index + 1;
  }
  return result;
}

String _fingerprint(List<Map<String, Object?>> rows) {
  final measurements = [
    for (final row in rows)
      jsonEncode([
        row['pid'],
        (row['value'] as num?)?.toDouble(),
        row['quality'],
        DateTime.parse(row['requested_at'] as String).toUtc().toIso8601String(),
        DateTime.parse(row['received_at'] as String).toUtc().toIso8601String(),
        row['latency_ms'],
      ]),
  ]..sort();
  return sha256.convert(utf8.encode(jsonEncode(measurements))).toString();
}
