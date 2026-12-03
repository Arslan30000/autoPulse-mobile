import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';

import 'package:flutter/material.dart';
import 'package:autopulse_ai/core/widgets/saved_diagnostic_panel.dart';
import 'package:autopulse_ai/core/widgets/obd_telemetry_chart.dart';
import 'package:autopulse_ai/core/widgets/trip_upload_button.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/account_service.dart';
import 'package:autopulse_ai/services/recording_analysis.dart';
import 'package:autopulse_ai/services/recording_sync_service.dart';
import 'package:autopulse_ai/screens/auth/login_screen.dart';
import 'package:autopulse_ai/services/account_data_service.dart';
import 'package:autopulse_ai/services/obd/obd_controller.dart';
import 'package:autopulse_ai/services/recording_csv_import.dart';
import 'package:file_selector/file_selector.dart';

String _syncLabel(RecordingSyncState state) => switch (state) {
  RecordingSyncState.local => 'Saved on phone',
  RecordingSyncState.pending => 'Queued for upload',
  RecordingSyncState.uploading => 'Uploading',
  RecordingSyncState.synced => 'Uploaded to Supabase',
  RecordingSyncState.failed => 'Upload failed',
};

String _displayTime(BuildContext context, DateTime timestamp) {
  final time = timestamp.toLocal();
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatMediumDate(time)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
}

class RecordingsScreen extends StatefulWidget {
  final RecordingStore store;
  final RecordingSyncService? sync;
  final Future<void> Function()? synchronizeAccount;
  const RecordingsScreen({
    super.key,
    required this.store,
    this.sync,
    this.synchronizeAccount,
  });
  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> {
  final List<ObdRecording> _recordings = [];
  RecordingSortField _sortBy = RecordingSortField.date;
  bool _ascending = false;
  int _queryVersion = 0;
  bool _loading = false;
  bool _more = true;
  bool _refreshingCloud = false;
  bool _importingCsv = false;
  bool _reloadRequested = false;
  int _restoredRunsSeen = AccountDataService.instance.restoredRuns;
  String? _error;
  @override
  void initState() {
    super.initState();
    widget.sync?.addListener(_syncChanged);
    AccountDataService.instance.addListener(_accountChanged);
    unawaited(_refreshCloud());
  }

  @override
  void dispose() {
    widget.sync?.removeListener(_syncChanged);
    AccountDataService.instance.removeListener(_accountChanged);
    super.dispose();
  }

  void _syncChanged() {
    if (!mounted) return;
    setState(() {});
    if (widget.sync?.busy == false) unawaited(_load());
  }

  void _accountChanged() {
    if (!mounted) return;
    final account = AccountDataService.instance;
    final driveReady = _restoredRunsSeen != account.restoredRuns;
    _restoredRunsSeen = account.restoredRuns;
    setState(() {});
    if (!account.busy || driveReady) unawaited(_load());
  }

  Future<void> _refreshCloud() async {
    if (_refreshingCloud) return;
    setState(() => _refreshingCloud = true);
    try {
      await _load();
      if (widget.synchronizeAccount != null) {
        await widget.synchronizeAccount!();
      } else if (AccountService.instance.userId != null) {
        await AccountDataService.instance.synchronize();
      }
      if (mounted) await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Cloud restore failed. Saved phone data is safe; tap Refresh to retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingCloud = false);
    }
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) {
      if (!more) _reloadRequested = true;
      return;
    }
    final owner = AccountService.instance.userId;
    final version = _queryVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await widget.store.listRecordings(
        owner,
        beforeId: more && _recordings.isNotEmpty ? _recordings.last.id : 0,
        sortBy: _sortBy,
        ascending: _ascending,
      );
      if (!mounted ||
          AccountService.instance.userId != owner ||
          version != _queryVersion) {
        return;
      }
      setState(() {
        if (!more) _recordings.clear();
        _recordings.addAll(rows);
        _more = rows.length == 50;
      });
    } catch (_) {
      if (mounted &&
          version == _queryVersion &&
          AccountService.instance.userId == owner) {
        setState(
          () => _error = 'Recordings could not be loaded. Please retry.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (_reloadRequested) {
          _reloadRequested = false;
          unawaited(_load());
        }
      }
    }
  }

  Future<void> _account() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const LoginScreen(returnToCaller: true),
      ),
    );
    if (!mounted) return;
    setState(() => _recordings.clear());
    await _load();
  }

  Future<void> _importCsv() async {
    final store = widget.store;
    final sync = widget.sync;
    if (_importingCsv ||
        store is! SqliteObdRecordingRepository ||
        sync == null) {
      return;
    }
    final owner = AccountService.instance.userId;
    final vehicle = ObdController.instance.vehicle;
    final messenger = ScaffoldMessenger.of(context);
    if (owner == null || vehicle.id == null || vehicle.ownerId != owner) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Sign in and select a car to import CSVs.'),
        ),
      );
      return;
    }
    setState(() => _importingCsv = true);
    try {
      final files = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'CSV recordings',
            extensions: ['csv'],
            mimeTypes: ['text/csv'],
            uniformTypeIdentifiers: ['public.comma-separated-values-text'],
          ),
        ],
      );
      if (!mounted || files.isEmpty) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Import to ${vehicle.displayName}?'),
          content: Text(
            'Add ${files.length} CSV file(s) to this car and back them up to your account.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Import'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final ids = <int>{};
      final errors = <String>[];
      for (final file in files) {
        if (AccountService.instance.userId != owner) return;
        try {
          if (!file.name.toLowerCase().endsWith('.csv')) {
            throw const FormatException('Choose a .csv file.');
          }
          if (await file.length() > recordingCsvMaxBytes) {
            throw const FormatException('Choose a CSV no larger than 20 MB.');
          }
          final id = await importRecordingCsv(
            store,
            await file.readAsBytes(),
            vehicle,
            owner,
          );
          ids.add(id);
        } on FormatException catch (error) {
          errors.add('${file.name}: ${error.message}');
        } catch (_) {
          errors.add('${file.name}: Could not save this recording.');
        }
      }
      // File-picker order is not recording chronology. Prepare the complete
      // batch before allowing any new reference to freeze.
      if (AccountService.instance.userId != owner) return;
      await VehicleDiagnostics.instance?.refresh();
      if (mounted) await _load();
      var uploaded = 0;
      for (final id in ids) {
        if (AccountService.instance.userId != owner) return;
        try {
          if (sync.cloud.ownerId == owner) await sync.upload(id);
          if ((await store.recording(id)).syncState ==
              RecordingSyncState.synced) {
            uploaded++;
          }
        } catch (_) {
          // The local import is already committed and can be retried.
        }
      }
      if (!mounted || AccountService.instance.userId != owner) return;
      await _load();
      if (!mounted) return;
      if (errors.isEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$uploaded uploaded · ${ids.length - uploaded} saved on phone for sync',
            ),
          ),
        );
      } else {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('CSV import results'),
            content: SingleChildScrollView(
              child: Text(
                '$uploaded uploaded · ${ids.length - uploaded} saved on phone for sync\n\n${errors.join('\n')}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Could not open the selected CSV files.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importingCsv = false);
    }
  }

  void _changeSort({RecordingSortField? sortBy, bool? ascending}) {
    setState(() {
      _sortBy = sortBy ?? _sortBy;
      _ascending = ascending ?? _ascending;
      _queryVersion++;
      _recordings.clear();
      _more = true;
      _error = null;
    });
    unawaited(_load());
  }

  String _durationLabel(ObdRecording run) {
    final duration = run.duration;
    if (duration == null) return 'Duration unavailable';
    String two(int value) => value.toString().padLeft(2, '0');
    return 'Duration ${two(duration.inHours)}:${two(duration.inMinutes.remainder(60))}:${two(duration.inSeconds.remainder(60))}';
  }

  @override
  Widget build(BuildContext context) {
    final sync = widget.sync;
    return Scaffold(
      appBar: AppBar(
        title: const Text('OBD recordings'),
        actions: [
          IconButton(
            tooltip: 'Cloud account',
            onPressed: sync?.busy == true ? null : _account,
            icon: const Icon(Icons.account_circle_outlined),
          ),
          IconButton(
            tooltip: 'Refresh recordings',
            onPressed: _loading || _refreshingCloud ? null : _refreshCloud,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshCloud,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (sync != null && widget.store is SqliteObdRecordingRepository)
              OutlinedButton.icon(
                onPressed: _importingCsv ? null : _importCsv,
                icon: const Icon(Icons.file_upload_outlined),
                label: Text(
                  _importingCsv ? 'Importing CSVs…' : 'Import CSV recordings',
                ),
              ),
            Text(
              'Sort saved runs',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<RecordingSortField>(
                    key: const ValueKey('recording-sort-field'),
                    initialValue: _sortBy,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Sort by'),
                    items: const [
                      DropdownMenuItem(
                        value: RecordingSortField.date,
                        child: Text('Date'),
                      ),
                      DropdownMenuItem(
                        value: RecordingSortField.duration,
                        child: Text('Duration'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) _changeSort(sortBy: value);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<bool>(
                    key: const ValueKey('recording-sort-order'),
                    initialValue: _ascending,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Order'),
                    items: const [
                      DropdownMenuItem(
                        value: false,
                        child: Text(
                          'Descending',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text(
                          'Ascending',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) _changeSort(ascending: value);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _sortBy == RecordingSortField.date
                  ? (_ascending ? 'Oldest first' : 'Newest first')
                  : (_ascending
                        ? 'Shortest first; unknown durations last'
                        : 'Longest first; unknown durations last'),
            ),
            const SizedBox(height: 16),
            const Text(
              'Signed-in runs back up automatically when online. Offline runs stay on this phone until you choose to upload them. Synced runs are restored when you sign in.',
            ),
            const SizedBox(height: 12),
            if (_refreshingCloud || AccountDataService.instance.busy)
              LinearProgressIndicator(
                value: AccountDataService.instance.restoreProgress,
              ),
            if (AccountService.instance.userId == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Sign in with your verified account to restore its uploaded runs. Phone-only recordings appear here without signing in.',
                ),
              ),
            if (AccountService.instance.userId != null &&
                AccountDataService.instance.message != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(AccountDataService.instance.message!),
              ),
            if (sync == null)
              const Text(
                'Cloud upload needs a configured app build. Your trips are saved on this phone.',
              ),
            if (sync?.message != null)
              ListTile(
                leading: sync!.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(),
                      )
                    : const Icon(Icons.cloud_outlined),
                title: Text(sync.message!),
              ),
            if (sync != null && AccountService.instance.userId != null)
              TextButton.icon(
                onPressed: sync.busy ? null : () => sync.retryPending(),
                icon: const Icon(Icons.sync),
                label: const Text('Retry queued uploads'),
              ),
            if (_error != null) Text(_error!),
            if (!_loading &&
                !_refreshingCloud &&
                !AccountDataService.instance.busy &&
                _recordings.isEmpty &&
                _error == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No recordings yet. Tap Refresh to restore uploaded runs, or record a session from Live.',
                ),
              ),
            for (final recording in _recordings)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      ListTile(
                        title: Text(recording.vehicleName),
                        subtitle: Text(
                          '${_displayTime(context, recording.startedAt)}\n${recording.sampleCount} PID samples \u00b7 ${recording.endedAt == null ? 'Open / interrupted' : _syncLabel(recording.syncState)}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => RecordingDetailsScreen(
                                store: widget.store,
                                recording: recording,
                                sync: widget.sync,
                              ),
                            ),
                          );
                          if (mounted) await _load();
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(_durationLabel(recording)),
                        ),
                      ),
                      if (recording.syncError != null)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(recording.syncError!),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: TripUploadButton(
                          recording: recording,
                          sync: sync,
                          onChanged: () => _load(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_loading) const Center(child: CircularProgressIndicator()),
            if (_more && !_loading && _recordings.isNotEmpty)
              TextButton(
                onPressed: () => _load(more: true),
                child: const Text('Load more recordings'),
              ),
          ],
        ),
      ),
    );
  }
}

class RecordingDetailsScreen extends StatefulWidget {
  final RecordingStore store;
  final RecordingSyncService? sync;
  final ObdRecording recording;
  const RecordingDetailsScreen({
    super.key,
    required this.store,
    required this.recording,
    this.sync,
  });
  @override
  State<RecordingDetailsScreen> createState() => _RecordingDetailsScreenState();
}

class _RecordingDetailsScreenState extends State<RecordingDetailsScreen> {
  Map<ObdParameter, PidQuality>? _quality;
  String? _error;
  bool _exporting = false;
  late ObdRecording _recording;
  @override
  void initState() {
    super.initState();
    _recording = widget.recording;
    widget.sync?.addListener(_syncChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.sync?.removeListener(_syncChanged);
    super.dispose();
  }

  void _syncChanged() {
    if (mounted && widget.sync?.busy == false) {
      unawaited(_load(reloadChart: false));
    }
  }

  Future<void> _load({bool reloadChart = true}) async {
    try {
      final recording = await widget.store.recording(_recording.id);
      final quality = reloadChart || _quality == null
          ? await analyzeRecording(widget.store, recording.id)
          : _quality!;
      if (!mounted) return;
      setState(() {
        _recording = recording;
        _quality = quality;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Recording could not be read. Please retry.');
      }
    }
  }

  Future<void> _export(Rect origin) async {
    setState(() => _exporting = true);
    try {
      final directory = Directory(
        path.join(
          (await getApplicationDocumentsDirectory()).path,
          'recording_exports',
        ),
      );
      await directory.create(recursive: true);
      final file = File(
        path.join(directory.path, 'obd-${_recording.cloudId}.csv'),
      );
      final sink = file.openWrite();
      try {
        await exportRecordingCsv(widget.store, _recording, (chunk) async {
          sink.write(chunk);
          await sink.flush();
        });
      } finally {
        await sink.close();
      }
      final digest = await sha256.bind(file.openRead()).first;
      final metadata = File(
        path.join(directory.path, 'obd-${_recording.cloudId}.metadata.json'),
      );
      await metadata.writeAsString(
        recordingManifest(
          _recording,
          await analyzeRecording(widget.store, _recording.id),
          csvSha256: digest.toString(),
          diagnostic: await VehicleDiagnostics.instance?.result(_recording.id),
        ),
        flush: true,
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(file.path, mimeType: 'text/csv'),
            XFile(metadata.path, mimeType: 'application/json'),
          ],
          subject: 'OBD recording: ${_recording.vehicleName}',
          sharePositionOrigin: origin,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export this recording. Please retry.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final quality = _quality;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recording details'),
        actions: [
          IconButton(
            tooltip: 'Refresh recording',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
          Builder(
            builder: (context) => IconButton(
              tooltip: 'Export CSV',
              onPressed: _exporting || _recording.endedAt == null
                  ? null
                  : () {
                      final box = context.findRenderObject() as RenderBox;
                      unawaited(
                        _export(box.localToGlobal(Offset.zero) & box.size),
                      );
                    },
              icon: const Icon(Icons.ios_share),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _recording.vehicleName,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            'Adapter: ${_recording.adapterName}\nStarted: ${_displayTime(context, _recording.startedAt)}\n${_recording.sampleCount} recorded PID samples',
          ),
          if (_recording.endedAt != null)
            Text(
              'Duration: ${_recording.endedAt!.difference(_recording.startedAt).inSeconds} seconds',
            ),
          if (_recording.endedAt == null)
            const Text(
              'This session is open or was interrupted. Refresh after stopping a live recording. Cloud upload and export require a finished session.',
            ),
          const SizedBox(height: 12),
          Text(_syncLabel(_recording.syncState)),
          if (_recording.syncError != null) Text(_recording.syncError!),
          TripUploadButton(
            recording: _recording,
            sync: widget.sync,
            onChanged: () => _load(reloadChart: false),
          ),
          const SizedBox(height: 20),
          if (_error != null) Text(_error!),
          if (_recording.endedAt != null)
            SavedDiagnosticPanel(sessionId: _recording.id),
          if (quality == null && _error == null)
            const Center(child: CircularProgressIndicator()),
          Card(
            child: ListTile(
              leading: const Icon(Icons.show_chart),
              title: const Text('Explore telemetry graphs'),
              subtitle: const Text(
                'Choose a recorded parameter to view its full-session graph.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => RecordingGraphScreen(
                    store: widget.store,
                    recording: _recording,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Quality summary - entire saved session',
            style: TextStyle(fontSize: 18),
          ),
          if (quality != null)
            for (final entry in quality.entries)
              ListTile(
                title: Text(entry.key.label),
                subtitle: Text(
                  '${entry.value.valid}/${entry.value.total} valid \u00b7 ${entry.value.observedHz?.toStringAsFixed(2) ?? '-'} Hz \u00b7 max latency ${entry.value.maxLatencyMs} ms',
                ),
              ),
          const Text(
            'Rates describe observed app responses, not the ECU sampling frequency. Recording is foreground-only.',
          ),
          if (_exporting) const Center(child: CircularProgressIndicator()),
        ],
      ),
    );
  }
}

class RecordingGraphScreen extends StatefulWidget {
  final RecordingStore store;
  final ObdRecording recording;
  final ObdParameter initialParameter;
  const RecordingGraphScreen({
    super.key,
    required this.store,
    required this.recording,
    this.initialParameter = ObdParameter.rpm,
  });

  @override
  State<RecordingGraphScreen> createState() => _RecordingGraphScreenState();
}

class _RecordingGraphScreenState extends State<RecordingGraphScreen> {
  static const _pageSize = 600;
  late ObdRecording _recording = widget.recording;
  late ObdParameter _parameter = widget.initialParameter;
  List<RecordedObdSample> _samples = [];
  bool _loading = false;
  int _generation = 0;
  int _fullPointCount = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadGraph());
  }

  Future<void> _loadGraph() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final recording = await widget.store.recording(widget.recording.id);
      final all = <RecordedObdSample>[];
      var beforeId = 0;
      while (true) {
        final page = await widget.store.chartSamples(
          widget.recording.id,
          _parameter,
          limit: _pageSize,
          beforeId: beforeId,
        );
        if (!mounted || generation != _generation) return;
        if (page.isEmpty) break;
        if (beforeId != 0 && page.first.id >= beforeId) {
          throw StateError('Graph history page did not move backwards.');
        }
        all.addAll(page);
        beforeId = page.first.id;
        if (page.length < _pageSize) break;
      }
      all.sort((a, b) => a.id.compareTo(b.id));
      if (!mounted || generation != _generation) return;
      setState(() {
        _recording = recording;
        _samples = all;
        _fullPointCount = all.length;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(
          () =>
              _error = 'This graph could not be loaded. Tap refresh to retry.',
        );
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Telemetry graph'),
      actions: [
        IconButton(
          tooltip: 'Refresh graph',
          onPressed: _loading ? null : _loadGraph,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: LayoutBuilder(
      builder: (context, constraints) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            widget.recording.vehicleName,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(
            '${_displayTime(context, widget.recording.startedAt)} · full session',
          ),
          const SizedBox(height: 8),
          Text(
            '${_recording.sampleCount} total PID readings across all parameters',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<ObdParameter>(
            initialValue: _parameter,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Recorded parameter'),
            items: ObdParameter.values
                .map(
                  (parameter) => DropdownMenuItem(
                    value: parameter,
                    child: Text('${parameter.label} (${parameter.unit})'),
                  ),
                )
                .toList(),
            onChanged: _loading
                ? null
                : (parameter) {
                    if (parameter == null) return;
                    setState(() {
                      _parameter = parameter;
                      _samples = [];
                      _fullPointCount = 0;
                    });
                    unawaited(_loadGraph());
                  },
          ),
          const SizedBox(height: 16),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) ...[
            Text(_error!),
            TextButton(onPressed: _loadGraph, child: const Text('Retry')),
          ],
          if (!_loading && _error == null && _fullPointCount == 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Text('No readings for this parameter in this session.'),
            ),
          if (_samples.isNotEmpty) ...[
            Text(
              '$_fullPointCount readings across the full session for ${_parameter.label}',
            ),
            const SizedBox(height: 12),
            ObdTelemetryChart(
              key: ValueKey((_parameter, _samples.first.id, _samples.last.id)),
              parameter: _parameter,
              samples: _samples.map((row) => row.sample).toList(),
              timeOrigin: widget.recording.startedAt,
              height: (constraints.maxHeight * .58).clamp(300, 480).toDouble(),
            ),
            const SizedBox(height: 8),
            const Text(
              'All saved readings for the selected parameter are loaded. The overview preserves peaks; zooming redraws the original readings in view. Only recorded missing/invalid readings, clock resets, and acquisition gaps over 6 seconds break the line. Zero and idle readings stay on the graph.',
            ),
          ],
        ],
      ),
    ),
  );
}
