import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/models/obd_dtc.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/account_service.dart';
import 'package:autopulse_ai/services/driving_context/context_evaluator.dart';
import 'package:autopulse_ai/services/driving_context/context_model_loader.dart';
import 'package:autopulse_ai/services/obd/dtc_monitor.dart';

import 'diagnostic_scorer.dart';
import 'vehicle_health_summary.dart';
import 'vehicle_calibration.dart';
import 'daily_health.dart';
import 'baseline_context.dart';

Map<String, dynamic> diagnosticScan(DtcMonitor monitor, DateTime since) {
  final milAt = monitor.milReadAt;
  final freshMil = milAt != null && !milAt.isBefore(since);
  final codes = <Map<String, String>>[];
  var complete =
      freshMil &&
      monitor.milError == null &&
      monitor.milOn != null &&
      monitor.storedCount != null &&
      !monitor.scanning;
  for (final kind in DtcKind.values) {
    final snapshot = monitor.snapshot(kind);
    final at = snapshot.readAt;
    if (at == null || at.isBefore(since) || snapshot.error != null) {
      complete = false;
      continue;
    }
    for (final code in snapshot.codes) {
      codes.add({
        'code': code.code,
        'status': kind.label,
        'scan_time': code.readAt.toUtc().toIso8601String(),
      });
    }
  }
  return {
    'complete': complete,
    'blocked':
        codes.isNotEmpty ||
        (freshMil &&
            ((monitor.milOn ?? false) || (monitor.storedCount ?? 0) > 0)),
    'codes': codes,
  };
}

String diagnosticTrainingGate(Map? evidence) {
  if (evidence?['blocked'] == true) return 'fault';
  if (evidence?['complete'] == true) return 'clean';
  return 'unverified';
}

class VehicleDiagnostics extends ChangeNotifier {
  VehicleDiagnostics(
    this.store, {
    String? Function()? owner,
    this.contextOverride,
    DateTime Function()? clock,
  }) : _owner = owner ?? (() => AccountService.instance.userId),
       _clock = clock ?? DateTime.now;
  static VehicleDiagnostics? instance;
  final SqliteObdRecordingRepository store;
  final String? Function() _owner;
  final ContextEvaluator? contextOverride;
  final DateTime Function() _clock;
  Future<void> _queue = Future.value();
  Future<void>? _sweep;
  bool _rescan = false;
  late final _evaluator = ContextModelLoader.load().then<ContextEvaluator>(
    (model) => model ?? const RulesContextEvaluator(),
    onError: (Object _) => const RulesContextEvaluator(),
  );
  bool running = false;
  String? error;
  String? _restoringOwner;

  /// Cloud history is a calibration source; SQLite remains its offline cache.
  /// Defer training until the complete remote listing has been restored, so
  /// newest-first downloads cannot accidentally choose a different reference.
  void beginCloudHistory(String owner) {
    if (_owner() == owner) _restoringOwner = owner;
  }

  void cancelCloudHistory(String owner) {
    if (_restoringOwner == owner) _restoringOwner = null;
  }

  Future<void> completeCloudHistory(
    String owner,
    List<Map<String, dynamic>> manifest, {
    void Function(int completed, int total)? onProgress,
    bool keepRestoring = false,
  }) {
    return _queue = _queue.then((_) async {
      try {
        if (_owner() != owner) return;
        // Every drive must match its own completed cloud record before use.
        final ordered = [...manifest]
          ..sort((a, b) {
            final order = DateTime.parse(a['started_at'] as String)
                .compareTo(DateTime.parse(b['started_at'] as String));
            return order == 0
                ? (a['id'] as String).compareTo(b['id'] as String)
                : order;
          });
        final idsByVehicle = <String, List<(int, String)>>{};
        var incomplete = false;
        final blockedVehicles = <String>{};
        final seen = <String>{};
        final db = await store.database;
        for (final remote in ordered) {
          if (_owner() != owner) return;
          if (remote['owner_id'] != owner ||
              remote['uploaded_at'] == null ||
              remote['ended_at'] == null) {
            throw StateError(
              'Cloud history ownership or completion is invalid.',
            );
          }
          final cloudId = remote['id'] as String;
          if (!seen.add(cloudId)) {
            throw StateError('Duplicate cloud history identity.');
          }
          final vehicleId = remote['vehicle_id'] as String;
          if (blockedVehicles.contains(vehicleId)) {
            incomplete = true;
            continue;
          }
          final rows = await db.rawQuery(
            '''
            SELECT s.id, COALESCE(v.source_id,v.id) AS source_id FROM sessions s
            JOIN local_vehicles v ON v.id = s.vehicle_id
            WHERE s.cloud_id = ? AND s.owner_id = ? AND v.owner_id = ?
          ''',
            [cloudId, owner, owner],
          );
          if (rows.length != 1 ||
              rows.single['source_id'] != remote['vehicle_id']) {
            incomplete = true;
            blockedVehicles.add(vehicleId);
            continue;
          }
          final run = await store.recording(rows.single['id'] as int);
          if (run.endedAt == null ||
              run.sampleCount != (remote['sample_count'] as num).toInt() ||
              run.startedAt.toUtc() !=
                  DateTime.parse(remote['started_at'] as String).toUtc() ||
              run.endedAt!.toUtc() !=
                  DateTime.parse(remote['ended_at'] as String).toUtc()) {
            incomplete = true;
            blockedVehicles.add(vehicleId);
            continue;
          }
          // The completed cloud entry and matching immutable local recording
          // also cover an upload whose final phone acknowledgment was interrupted.
          if (run.syncState != RecordingSyncState.synced) {
            if (_owner() != owner) return;
            await store.setSyncState(run.id, owner, RecordingSyncState.synced);
          }
          (idsByVehicle[vehicleId] ??= []).add((run.id, cloudId));
        }
        final total = idsByVehicle.values.fold(0, (n, ids) => n + ids.length);
        var completed = 0;
        onProgress?.call(completed, total);
        for (final entry in idsByVehicle.entries) {
          final prefix = <String>{};
          for (final (id, cloudId) in entry.value) {
            if (_owner() != owner) return;
            prefix.add(cloudId);
            try {
              await _evaluate(
                id,
                owner,
                uploadedHistory: true,
                historyPrefix: prefix,
              );
            } catch (e) {
              incomplete = true;
              prefix.remove(cloudId);
              debugPrint('Saved drive replay failed: ${e.runtimeType}');
              break;
            }
            if (_owner() != owner) return;
            onProgress?.call(++completed, total);
            notifyListeners();
          }
        }
        if (_owner() == owner) {
          error = incomplete
              ? 'Some uploaded drives could not be prepared. Retry account sync to finish restoring them.'
              : null;
        }
      } catch (e) {
        error = 'Uploaded history could not be calibrated. Retry account sync; saved readings are safe.';
        debugPrint('Cloud baseline preparation failed: ${e.runtimeType}');
      } finally {
        if (!keepRestoring) cancelCloudHistory(owner);
        notifyListeners();
      }
    });
  }

  Future<void> attachScan(int id, Map<String, dynamic> evidence) async {
    final db = await store.database;
    await db.rawInsert(
      'INSERT OR REPLACE INTO diagnostic_scans (session_id, payload) VALUES (?, ?)',
      [id, jsonEncode(evidence)],
    );
  }

  Future<void> refresh() {
    if (_sweep case final current?) {
      _rescan = true;
      return current;
    }
    return _sweep = _drain().whenComplete(() => _sweep = null);
  }

  Future<void> _drain() async {
    do {
      _rescan = false;
      await _refresh();
    } while (_rescan);
  }

  Future<void> _refresh() async {
    final owner = _owner();
    running = true;
    error = null;
    notifyListeners();
    try {
      final ordered = await (await store.database).query(
        'sessions',
        columns: ['id'],
        where: 'owner_id IS ? AND ended_at IS NOT NULL',
        whereArgs: [owner],
        orderBy: 'julianday(started_at), id',
      );
      for (final row in ordered) {
        if (_owner() != owner) return;
        await evaluate(row['id'] as int);
      }
    } catch (e) {
      debugPrint('Diagnostic history check failed: ${e.runtimeType}');
      error = 'Some recordings could not be checked. Try again from Diagnostic History.';
    } finally {
      running = false;
      notifyListeners();
    }
  }

  Future<void> evaluate(int id) {
    final owner = _owner();
    return _queue = _queue.then((_) async {
      if (_owner() != owner) return;
      try {
        await _evaluate(id, owner);
      } catch (e) {
        error = 'A recording could not be analyzed. Try refreshing its report.';
        debugPrint('Recording diagnostic failed: ${e.runtimeType}');
      }
      notifyListeners();
    });
  }

  /// Explicit, local policy upgrade. Raw recordings and the previous reference
  /// are retained; later assessment drives cannot be reused as training data.
  Future<void> rebuildBaseline(String vehicleId) async {
    final owner = _owner();
    final rebuilding = _queue.then((_) async {
      if (_owner() != owner || _restoringOwner != null) {
        throw StateError('Wait for account restoration before rebuilding.');
      }
      final db = await store.database;
      await db.transaction((tx) async {
        final vehicles = await tx.rawQuery(
          '''SELECT id FROM local_vehicles
          WHERE owner_id IS ? AND (id = ? OR source_id = ?)''',
          [owner, vehicleId, vehicleId],
        );
        if (vehicles.length != 1) {
          throw StateError('Select a car in this account.');
        }
        final localId = vehicles.single['id'];
        final key = '${owner ?? 'offline'}:$localId';
        final states = await tx.query(
          'diagnostic_calibrations',
          where: 'vehicle_key = ?',
          whereArgs: [key],
        );
        if (states.isEmpty) return;
        final old = jsonDecode(states.single['payload'] as String) as Map;
        final refs = await tx.query(
          'diagnostic_references',
          where: 'vehicle_key = ?',
          whereArgs: [key],
        );
        if (refs.isEmpty || old['state'] != 'frozen') return;
        final sourceIds = (old['source_sessions'] as List? ?? [])
            .map((id) => int.tryParse('$id'))
            .whereType<int>()
            .toList();
        if (sourceIds.isEmpty) {
          throw StateError('The reference source history is unavailable.');
        }
        final sourceRuns = await tx.query(
          'sessions',
          columns: ['id', 'ended_at'],
          where: 'owner_id IS ? AND vehicle_id = ?',
          whereArgs: [owner, localId],
        );
        final ends =
            sourceRuns
                .where(
                  (r) => sourceIds.contains(r['id']) && r['ended_at'] != null,
                )
                .map((r) => DateTime.parse(r['ended_at'] as String).toUtc())
                .toList()
              ..sort();
        if (ends.length != sourceIds.length) {
          throw StateError('Restore the reference drives before rebuilding.');
        }
        final previous = await tx.rawQuery(
          '''SELECT d.* FROM diagnostic_results d
          JOIN sessions s ON d.session_id = s.id WHERE s.owner_id IS ? AND s.vehicle_id = ?''',
          [owner, localId],
        );
        final history = [
          ...old['reference_history'] as List? ?? [],
          {
            'archived_at': _clock().toUtc().toIso8601String(),
            'state': {...old}..remove('reference_history'),
            'reference': refs.single,
            'reports': previous,
          },
        ];
        final fresh = {
          ...emptyCalibration(),
          'reference_history': history,
          'training_cutoff': ends.last.toIso8601String(),
          'reference_version': refs.single['version'],
        };
        if (_owner() != owner) {
          throw StateError('Account changed during rebuild.');
        }
        await tx.update(
          'diagnostic_calibrations',
          {'payload': jsonEncode(fresh)},
          where: 'vehicle_key = ?',
          whereArgs: [key],
        );
        await tx.delete(
          'diagnostic_calibration_runs',
          where: 'vehicle_key = ?',
          whereArgs: [key],
        );
        for (final row in previous) {
          await tx.delete(
            'diagnostic_results',
            where: 'session_id = ?',
            whereArgs: [row['session_id']],
          );
        }
        if (_owner() != owner) {
          throw StateError('Account changed during rebuild.');
        }
      });
    });
    _queue = rebuilding.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await rebuilding;
    await refresh();
  }

  bool _visible(ObdRecording run, String? owner) =>
      run.ownerId == null || run.ownerId == owner;

  Future<List<ObdRecording>> visibleRecordings(int cursor) async {
    final owner = _owner();
    final runs = await store.listRecordings(owner, beforeId: cursor);
    return _owner() == owner ? runs : [];
  }

  Future<void> evaluateRestored(String cloudId, String owner) async {
    if (_owner() != owner) return;
    final rows = await (await store.database).query(
      'sessions',
      columns: ['id'],
      where: 'cloud_id = ? AND owner_id = ?',
      whereArgs: [cloudId, owner],
    );
    if (_owner() == owner && rows.isNotEmpty) {
      await evaluate(rows.single['id'] as int);
    }
  }

  String _referenceKey(ObdRecording run) =>
      '${run.ownerId ?? 'offline'}:${run.vehicle?.id ?? 'unknown'}';

  Future<void> _evaluate(
    int id,
    String? owner, {
    bool uploadedHistory = false,
    Set<String>? historyPrefix,
  }) async {
    final db = await store.database;
    final run = await store.recording(id);
    if (!_visible(run, owner) || run.endedAt == null) return;
    if (!uploadedHistory &&
        owner != null &&
        _restoringOwner == owner &&
        run.syncState == RecordingSyncState.synced) {
      return;
    }
    final key = _referenceKey(run);
    final calibrationRows = await db.query(
      'diagnostic_calibrations',
      where: 'vehicle_key = ?',
      whereArgs: [key],
    );
    var calibration = calibrationRows.isEmpty
        ? emptyCalibration()
        : jsonDecode(calibrationRows.single['payload'] as String)
              as Map<String, dynamic>;
    final frozen = calibration['state'] == 'frozen';
    final preferLoad =
        (run.vehicle?.displayName ?? run.vehicleName).trim().toLowerCase() ==
        'toyota yaris';
    final yarisLoad = frozen
        ? calibration['context_model'] ==
              BaselineContextEvaluator.yarisLoadVersion
        : preferLoad;
    final sourceIds = (calibration['source_sessions'] as List?) ?? [];
    final wasReference = sourceIds.contains('$id');
    final references = await db.query(
      'diagnostic_references',
      where: 'vehicle_key = ?',
      whereArgs: [key],
    );
    final version = references.isEmpty
        ? 0
        : references.single['version'] as int;
    final cached = await db.query(
      'diagnostic_results',
      where: 'session_id = ?',
      whereArgs: [id],
    );
    final previous = cached.isEmpty
        ? null
        : jsonDecode(cached.single['payload'] as String) as Map;
    final legacy =
        frozen &&
        !(calibration['context_model']?.toString().startsWith(
              'baseline-snapshot-v2',
            ) ??
            false);
    final adaptive = !legacy || calibration['score_pid'] != null;
    final cacheSchema = legacy
        ? adaptive
              ? 3
              : 2
        : 4;
    // A late restore of an older drive changes the input to later calibration.
    final historyKey = historyPrefix == null
        ? null
        : sha256
              .convert(utf8.encode(jsonEncode(historyPrefix.toList())))
              .toString();
    if (previous?['calibration_schema'] == cacheSchema &&
        previous?['presentation_schema'] == 1 &&
        (frozen ||
            !yarisLoad ||
            previous?['context_model'] ==
                BaselineContextEvaluator.yarisLoadVersion) &&
        (!frozen || previous?['preview_reference_version'] == version) &&
        previous?['vehicle_key'] == key &&
        previous?['restore_deferred'] != true &&
        (frozen
            ? wasReference ||
                  (previous?['calibration_phase'] == 'frozen' &&
                      previous?['reference_version'] == version)
            : !uploadedHistory ||
                  (previous?['uploaded_history'] == true &&
                      previous?['history_prefix'] == historyKey))) {
      return;
    }
    final models = references.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(references.single['payload'] as String)
              as Map<String, dynamic>;
    final scans = await db.query(
      'diagnostic_scans',
      where: 'session_id = ?',
      whereArgs: [id],
    );
    final evidence = scans.isEmpty
        ? null
        : jsonDecode(scans.single['payload'] as String) as Map;
    final gate = diagnosticTrainingGate(evidence);
    final samples = <ObdSample>[];
    for (var cursor = 0; ;) {
      if (_owner() != owner) return;
      final page = await store.samples(id, afterId: cursor, limit: 1000);
      if (page.isEmpty) break;
      samples.addAll(page.map((recorded) => recorded.sample));
      cursor = page.last.id;
    }
    final hasMaf = samples.any(
      (s) =>
          s.parameter == ObdParameter.maf &&
          s.status == ObdSampleStatus.valid &&
          s.value != null &&
          s.value!.isFinite &&
          s.value! >= 0 &&
          s.value! <= 655.35,
    );
    final previousProfile =
        calibration['context_model']?.toString().startsWith(
              'baseline-snapshot-v2',
            ) ==
            true
        ? calibration['context_model'] as String
        : null;
    // Presence establishes capability, not calibration readiness. A short first
    // trace cannot permanently hide MAF discovered while still collecting.
    final load = frozen && previousProfile != null
        ? previousProfile.endsWith('-load')
        : preferLoad
        ? true
        : hasMaf
        ? false
        : previousProfile?.endsWith('-load') ?? true;
    final evaluator = legacy
        ? contextOverride ??
              (adaptive ? const RulesContextEvaluator() : await _evaluator)
        : yarisLoad
        ? const BaselineContextEvaluator.yarisLoad()
        : BaselineContextEvaluator(load: load);
    // Keep parsing, feature replay and fitting off the Flutter UI isolate.
    final timer = Stopwatch()..start();
    final contextVersion = !legacy
        ? evaluator.version
        : adaptive
        ? '${evaluator.version}-sparse-v1'
        : evaluator.version;
    final compatible =
        !frozen || calibration['context_model'] == contextVersion;
    final analysis = await compute(_runDiagnostics, (
      samples,
      evaluator,
      frozen && compatible && !wasReference ? models : <String, dynamic>{},
      adaptive,
    ));
    timer.stop();
    if (kDebugMode) {
      debugPrint(
        'Diagnostic replay: ${samples.length} samples, ${timer.elapsedMilliseconds} ms including isolate dispatch.',
      );
    }
    final report = analysis.$1;
    final windows = analysis.$2;
    Map<String, dynamic>? updated;
    Map<String, dynamic>? contribution;
    final now = _clock();
    final ordered = samples.indexed.every(
      (entry) =>
          entry.$1 == 0 ||
          !entry.$2.receivedAt.isBefore(samples[entry.$1 - 1].receivedAt),
    );
    // Historical uploaded drives may predate scan capture. Keep that evidence
    // explicitly unknown; never manufacture a clean scan. Known faults remain
    // excluded. Accept history only through the fully validated cloud manifest.
    final historicalEligible =
        uploadedHistory &&
        owner != null &&
        run.ownerId == owner &&
        run.syncState == RecordingSyncState.synced &&
        gate == 'unverified';
    final cachedOrImported =
        owner != null &&
        run.ownerId == owner &&
        gate == 'unverified' &&
        (run.adapterName == 'CSV import' ||
            run.syncState == RecordingSyncState.synced);
    final deferred =
        !uploadedHistory && owner != null && _restoringOwner == owner;
    if (!frozen &&
        (gate == 'clean' || historicalEligible || cachedOrImported) &&
        !deferred &&
        run.vehicle?.id != null &&
        ordered &&
        samples.isNotEmpty &&
        (calibration['training_cutoff'] == null ||
            !samples.last.receivedAt.isAfter(
              DateTime.parse(calibration['training_cutoff'] as String),
            )) &&
        !samples.last.receivedAt.isAfter(now)) {
      final first = samples.first.receivedAt;
      final last = samples.last.receivedAt;
      final day = first.toUtc();
      contribution = {
        'session_id': id,
        'cloud_id': run.cloudId,
        'dtc_gate': gate,
        'source': uploadedHistory || cachedOrImported
            ? 'uploaded_history'
            : 'phone_recording',
        'started_at': first.toUtc().toIso8601String(),
        'ended_at': last.toUtc().toIso8601String(),
        'day':
            '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
        'context_model': contextVersion,
        'windows': encodeCalibrationWindows(windows),
        'adaptive_signals': adaptive,
      };
      final sources = await db.query(
        'diagnostic_calibration_runs',
        where: 'vehicle_key = ? AND session_id <> ?',
        whereArgs: [key, id],
      );
      final candidates = sources
          .map(
            (r) => jsonDecode(r['payload'] as String) as Map<String, dynamic>,
          )
          .where(
            (run) =>
                !uploadedHistory || historyPrefix!.contains(run['cloud_id']),
          );
      final result = await compute(_calibrate, (
        [
          ...candidates.where((run) => run['context_model'] == contextVersion),
          contribution,
        ],
        now,
      ));
      calibration = result.$1;
      if (calibrationRows.isNotEmpty) {
        final oldState =
            jsonDecode(calibrationRows.single['payload'] as String) as Map;
        if (oldState['reference_history'] != null) {
          calibration['reference_history'] = oldState['reference_history'];
        }
        if (oldState['training_cutoff'] != null) {
          calibration['training_cutoff'] = oldState['training_cutoff'];
        }
      }
      updated = result.$2;
      if (updated != null && (uploadedHistory || cachedOrImported)) {
        // A deterministic chronological prefix supplies the reference. Later
        // uploaded drives are assessment data, not additional training.
        calibration['frozen_at'] = last.toUtc().toIso8601String();
        calibration['prepared_at'] = now.toUtc().toIso8601String();
        calibration['origin'] = run.adapterName == 'CSV import'
            ? 'csv_history'
            : 'uploaded_history';
      }
      if (updated != null) {
        calibration['reference_id'] = sha256
            .convert(
              utf8.encode(
                jsonEncode({
                  'policy': 'vehicle-baseline-v2',
                  'context_model': calibration['context_model'],
                  'source_sessions': calibration['source_cloud_sessions'],
                }),
              ),
            )
            .toString();
      }
    }
    if (!frozen && contribution == null && samples.isNotEmpty) {
      calibration['message'] = deferred
          ? 'Restoring uploaded history before checking calibration readiness.'
          : gate == 'fault'
          ? 'This drive has ECU fault evidence and cannot be used for calibration. Review Diagnostic Codes before collecting a reference.'
          : gate != 'clean'
          ? 'This drive has no complete ECU scan evidence. Keep the adapter connected at recording start and stop; unverified drives do not train the baseline.'
          : 'This drive could not qualify for calibration. Check its timestamps and selected vehicle.';
    }
    final nextVersion = updated == null ? version : version + 1;
    calibration['reference_version'] = nextVersion;
    final events = report['events'] as List<Map<String, dynamic>>;
    final codes = (evidence?['codes'] as List?) ?? [];
    for (final event in events) {
      final pid = event['pid'];
      event['related_session_codes'] = codes.where((item) {
        final code = item['code'] as String;
        return switch (pid) {
          16 => code.startsWith('P010'),
          5 =>
            code.startsWith('P011') && code.compareTo('P0115') >= 0 ||
                code == 'P0128',
          15 => code.startsWith('P011') && code.compareTo('P0115') < 0,
          _ => code == 'P0171' || code == 'P0172',
        };
      }).toList();
    }
    final checks = report['checks'] as Map;
    final hasCoverage = checks.values.any(
      (check) => (check['scored'] as int) > 0,
    );
    final previewModels = updated ?? models;
    final isReference =
        wasReference ||
        ((calibration['source_sessions'] as List?) ?? []).contains('$id');
    final preview =
        previewModels.isNotEmpty &&
            samples.isNotEmpty &&
            (compatible || updated != null)
        ? await compute(_previewBaseline, (
            windows,
            previewModels,
            samples.first.receivedAt,
            samples.last.receivedAt,
            calibration['score_pid'] as int? ?? 16,
            isReference,
          ))
        : null;
    report.addAll({
      'presentation_schema': 1,
      'preview_reference_version': previewModels.isEmpty ? 0 : nextVersion,
      'baseline_preview': ?preview,
      'session': run.cloudId,
      'vehicle': run.vehicleName,
      'vehicle_key': key,
      'started_at': run.startedAt.toIso8601String(),
      'dtc_gate': gate,
      'dtc_evidence': codes,
      'model_version': version,
      'reference': ((calibration['source_sessions'] as List?) ?? []).contains(
        '$id',
      ),
      'reference_version': nextVersion,
      'calibration_schema': cacheSchema,
      if (!legacy) 'baseline_profile': load ? 'engine_load' : 'airflow',
      'uploaded_history': uploadedHistory,
      'history_prefix': ?historyKey,
      'restore_deferred': deferred,
      'calibration_phase': frozen && compatible ? 'frozen' : 'collecting',
      if (frozen &&
          compatible &&
          !wasReference &&
          !run.startedAt.isBefore(
            DateTime.parse(calibration['frozen_at'] as String),
          ) &&
          samples.isNotEmpty)
        'daily_health': buildDailyHealthEvidence(
          windows,
          models,
          startedAt: samples.first.receivedAt,
          endedAt: samples.last.receivedAt,
          signalPid: calibration['score_pid'] as int? ?? 16,
        ),
      'range_schema': 1,
      'context_model': contextVersion,
      'status': events.isNotEmpty
          ? 'Needs review'
          : hasCoverage
          ? 'Checked'
          : !frozen || models.isEmpty
          ? 'Learning baseline'
          : 'Insufficient data',
    });
    await db.transaction((tx) async {
      if (_owner() != owner) return;
      final current = await tx.query(
        'sessions',
        columns: ['owner_id', 'vehicle_id'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (current.isEmpty ||
          current.single['owner_id'] != run.ownerId ||
          current.single['vehicle_id'] != run.vehicle?.id) {
        return;
      }
      if (updated != null) {
        await tx.rawInsert(
          'INSERT OR REPLACE INTO diagnostic_references '
          '(vehicle_key, version, payload) VALUES (?, ?, ?)',
          [key, nextVersion, jsonEncode(updated)],
        );
      }
      if (!frozen) {
        if (contribution != null) {
          await tx.rawInsert(
            'INSERT OR REPLACE INTO diagnostic_calibration_runs (session_id, vehicle_key, payload) VALUES (?, ?, ?)',
            [id, key, jsonEncode(contribution)],
          );
        }
        await tx.rawInsert(
          'INSERT OR REPLACE INTO diagnostic_calibrations (vehicle_key, payload) VALUES (?, ?)',
          [key, jsonEncode(calibration)],
        );
      }
      await tx.rawInsert(
        'INSERT OR REPLACE INTO diagnostic_results '
        '(session_id, version, payload) VALUES (?, ?, ?)',
        [id, nextVersion, jsonEncode(report)],
      );
    });
  }

  Future<Map<String, dynamic>?> healthSummary(String? vehicleId) async {
    if (vehicleId == null) return null;
    final owner = _owner();
    final db = await store.database;
    final localVehicles = await db.rawQuery(
      'SELECT id FROM local_vehicles WHERE owner_id IS ? '
      'AND (source_id = ? OR id = ?) ORDER BY CASE WHEN source_id = ? THEN 0 ELSE 1 END LIMIT 1',
      [owner, vehicleId, vehicleId, vehicleId],
    );
    final localId = localVehicles.isEmpty
        ? vehicleId
        : localVehicles.single['id'] as String;
    final key = '${owner ?? 'offline'}:$localId';
    final rows = await db.rawQuery(
      '''
      SELECT s.id, s.started_at, s.ended_at, d.payload, ? AS vehicle_key FROM sessions s
      LEFT JOIN diagnostic_results d ON d.session_id = s.id
      WHERE s.vehicle_id = ? AND s.owner_id IS ? AND s.ended_at IS NOT NULL
      ORDER BY julianday(s.started_at) DESC, s.id DESC
    ''',
      [key, localId, owner],
    );
    final references = await db.query(
      'diagnostic_references',
      columns: ['version', 'payload'],
      where: 'vehicle_key = ?',
      whereArgs: [key],
    );
    final version = references.isEmpty
        ? 0
        : references.single['version'] as int;
    final models = references.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(references.single['payload'] as String)
              as Map<String, dynamic>;
    final states = await db.query(
      'diagnostic_calibrations',
      where: 'vehicle_key = ?',
      whereArgs: [key],
    );
    final calibration = states.isEmpty
        ? emptyCalibration()
        : jsonDecode(states.single['payload'] as String)
              as Map<String, dynamic>;
    final summary = await compute(_summarize, (rows, version, models));
    final daily = summarizeDailyHealth(
      rows,
      calibration['state'] == 'frozen' ? version : 0,
      _clock(),
    );
    return _owner() == owner
        ? {
            ...summary,
            'saved': rows.length,
            'analyzed_drives': [
              for (final row in rows)
                if (row['payload'] != null)
                  (
                    id: row['id'] as int,
                    startedAt: row['started_at'] as String,
                  ),
            ],
            'calibration': calibration,
            'baseline_features': [
              for (final signal in models.entries)
                for (final group in (signal.value as Map).entries)
                  if ((group.value as Map)['example_inputs'] is List)
                    {
                      'pid': int.parse(signal.key),
                      'context': group.key,
                      'expected': diagnosticExpected(
                        group.value as Map,
                        List<double>.from(
                          (group.value as Map)['example_inputs'] as List,
                        ),
                      ),
                      'tolerance': (group.value as Map)['threshold'],
                      'reliable':
                          (group.value as Map)['score_eligible'] != false,
                    },
            ],
            'daily_health': daily,
            'run_health': [
              for (final row in rows)
                if (summarizeLatestRunHealth(
                      [row],
                      calibration['state'] == 'frozen' ? version : 0,
                      _clock(),
                    )
                    case final Map<String, dynamic> assessment)
                  assessment,
            ],
            'latest_run': summarizeLatestRunHealth(
              rows,
              calibration['state'] == 'frozen' ? version : 0,
              _clock(),
            ),
          }
        : null;
  }

  Future<ObdRecording?> visibleRecording(int id) async {
    final owner = _owner();
    final run = await store.recording(id);
    return _owner() == owner && _visible(run, owner) ? run : null;
  }

  Future<Map<int, List<DiagnosticChartPoint>>> chart(
    int id,
    Map<String, dynamic> report,
  ) async {
    final owner = _owner();
    final run = await visibleRecording(id);
    if (run == null ||
        report['session'] != run.cloudId ||
        report['vehicle_key'] != _referenceKey(run)) {
      return {};
    }
    final evaluator = report['calibration_schema'] == 4
        ? report['context_model'] == BaselineContextEvaluator.yarisLoadVersion
              ? const BaselineContextEvaluator.yarisLoad()
              : BaselineContextEvaluator(
                  load: report['baseline_profile'] == 'engine_load',
                )
        : contextOverride ??
              (report['calibration_schema'] == 3
                  ? const RulesContextEvaluator()
                  : await _evaluator);
    final sparse =
        report['calibration_schema'] == 3 || report['calibration_schema'] == 4;
    final contextVersion = report['calibration_schema'] == 4
        ? evaluator.version
        : sparse
        ? '${evaluator.version}-sparse-v1'
        : evaluator.version;
    final db = await store.database;
    final refs = await db.query(
      'diagnostic_references',
      where: 'vehicle_key = ? AND version = ?',
      whereArgs: [
        _referenceKey(run),
        report['baseline_preview'] is Map
            ? report['preview_reference_version']
            : report['model_version'],
      ],
    );
    final models =
        refs.isEmpty ||
            report['context_model'] != contextVersion ||
            (report['calibration_phase'] != 'frozen' &&
                report['baseline_preview'] is! Map)
        ? <String, dynamic>{}
        : jsonDecode(refs.single['payload'] as String) as Map<String, dynamic>;
    final samples = <ObdSample>[];
    for (var cursor = 0; _owner() == owner;) {
      final page = await store.samples(id, afterId: cursor);
      if (page.isEmpty) break;
      samples.addAll(page.map((row) => row.sample));
      cursor = page.last.id;
    }
    if (_owner() != owner) return {};
    final points = await compute(buildDiagnosticChart, (
      samples,
      evaluator,
      sparse,
      models,
      run.startedAt,
    ));
    return _owner() == owner ? points : {};
  }

  Future<Map<String, dynamic>?> result(int id) async {
    final owner = _owner();
    final run = await store.recording(id);
    if (!_visible(run, owner)) return null;
    final rows = await (await store.database).query(
      'diagnostic_results',
      where: 'session_id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty || _owner() != owner) return null;
    final report =
        jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>;
    if (report['vehicle_key'] != _referenceKey(run) ||
        report['range_schema'] != 1) {
      return null;
    }
    final earlier = await (await store.database).rawQuery(
      '''
      SELECT d.payload FROM diagnostic_results d JOIN sessions s ON s.id = d.session_id
      WHERE s.id <> ? AND s.vehicle_id = ? AND s.owner_id IS ?
        AND julianday(s.started_at) < julianday(?)
      ORDER BY julianday(s.started_at) DESC, s.id DESC LIMIT 12
    ''',
      [id, run.vehicle?.id, run.ownerId, run.startedAt.toIso8601String()],
    );
    if (_owner() != owner) return null;
    final prior = <String, Map<String, dynamic>>{};
    for (final row in earlier) {
      final old = jsonDecode(row['payload'] as String) as Map;
      if (old['vehicle_key'] != _referenceKey(run)) continue;
      for (final entry in (old['checks'] as Map).entries) {
        final ranges = entry.value['ranges'] as Map?;
        if (ranges == null) continue;
        final signal = prior.putIfAbsent(entry.key as String, () => {});
        for (final range in ranges.entries) {
          signal.putIfAbsent(
            range.key as String,
            () => {...range.value as Map, 'started_at': old['started_at']},
          );
        }
      }
    }
    return {...report, 'previous_ranges': prior};
  }
}

(Map<String, dynamic>, List<DiagnosticWindow>) _runDiagnostics(
  (List<ObdSample>, ContextEvaluator, Map<String, dynamic>, bool) input,
) {
  final windows = diagnosticWindows(input.$1, input.$2, sparse: input.$4);
  return (scoreDiagnosticWindows(windows, input.$3), windows);
}

(Map<String, dynamic>, Map<String, dynamic>?) _calibrate(
  (List<Map<String, dynamic>>, DateTime) input,
) => calibrateVehicle(input.$1, input.$2);

Map<String, dynamic> _summarize(
  (List<Map<String, Object?>>, int, Map<String, dynamic>) input,
) => summarizeVehicleHealth(input.$1, input.$2, input.$3);

Map<String, dynamic> _previewBaseline(
  (List<DiagnosticWindow>, Map, DateTime, DateTime, int, bool) input,
) => buildBaselinePreview(
  input.$1,
  input.$2,
  startedAt: input.$3,
  endedAt: input.$4,
  signalPid: input.$5,
  reference: input.$6,
);
