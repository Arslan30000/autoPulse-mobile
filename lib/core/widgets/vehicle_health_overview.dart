import 'package:autopulse_ai/core/widgets/saved_diagnostic_panel.dart';
import 'package:autopulse_ai/services/account_data_service.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:flutter/material.dart';

import 'dart:async';

import 'package:autopulse_ai/core/widgets/calibration_health_panel.dart';
import 'package:autopulse_ai/services/account_service.dart';

class VehicleHealthOverview extends StatefulWidget {
  const VehicleHealthOverview({
    super.key,
    required this.vehicleId,
    this.liveContext,
  });
  final String? vehicleId;
  final Widget? liveContext;

  @override
  State<VehicleHealthOverview> createState() => _VehicleHealthOverviewState();
}

class _VehicleHealthOverviewState extends State<VehicleHealthOverview>
    with WidgetsBindingObserver {
  final _service = VehicleDiagnostics.instance;
  Future<Map<String, dynamic>?>? _summary;
  int? _chartRunId;
  Timer? _dayTimer;
  StreamSubscription<void>? _account;
  String? _accountOwner = AccountService.instance.userId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleDay();
    _account = AccountService.instance.changes.listen((_) {
      final owner = AccountService.instance.userId;
      if (owner != _accountOwner) _chartRunId = null;
      _accountOwner = owner;
      _reload();
    });
    _summary = _service?.healthSummary(widget.vehicleId);
    _service?.addListener(_reload);
    AccountDataService.instance.addListener(_syncChanged);
  }

  @override
  void didUpdateWidget(VehicleHealthOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vehicleId != widget.vehicleId) {
      _chartRunId = null;
      _summary = _service?.healthSummary(widget.vehicleId);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dayTimer?.cancel();
    _account?.cancel();
    _service?.removeListener(_reload);
    AccountDataService.instance.removeListener(_syncChanged);
    super.dispose();
  }

  void _scheduleDay() {
    _dayTimer?.cancel();
    final now = DateTime.now();
    _dayTimer = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        _reload();
        _scheduleDay();
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reload();
      _scheduleDay();
    }
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _summary = _service?.healthSummary(widget.vehicleId);
      });
    }
  }

  void _syncChanged() {
    if (mounted) setState(() {});
    if (!AccountDataService.instance.busy) _reload();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
    key: ValueKey('${AccountService.instance.userId}:${widget.vehicleId}'),
    future: _summary,
    builder: (context, snapshot) {
      final theme = Theme.of(context);
      Widget withContext(Widget content) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [content, ?widget.liveContext],
      );
      if (snapshot.hasError) {
        return withContext(
          TextButton(
            onPressed: _reload,
            child: const Text('Retry loading vehicle baseline'),
          ),
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData) {
        return withContext(
          const LinearProgressIndicator(
            semanticsLabel: 'Loading vehicle baseline',
          ),
        );
      }
      final summary = snapshot.data;
      if (summary == null) {
        return withContext(
          const Text(
            'Select a car and save or restore a drive to see its sensor ranges.',
          ),
        );
      }
      final saved = summary['saved'] as int;
      final analyzed = summary['analyzed'] as int;
      final drives =
          summary['analyzed_drives'] as List<({int id, String startedAt})>;
      final runs = [
        for (final run in summary['run_health'] as List? ?? [])
          Map<String, dynamic>.from(run as Map),
      ];
      final latest = summary['latest_run'] as Map<String, dynamic>?;
      final selectedRun =
          runs.where((run) => run['recording_id'] == _chartRunId).firstOrNull ??
          latest;
      final selectedId = selectedRun?['recording_id'] as int?;
      final chartId = selectedId != null
          ? (drives.any((drive) => drive.id == selectedId) ? selectedId : null)
          : drives.firstOrNull?.id;
      final localizations = MaterialLocalizations.of(context);
      String driveLabel(String timestamp) {
        final at = DateTime.parse(timestamp).toLocal();
        final date = localizations.formatMediumDate(at);
        final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(at));
        return '$date · $time';
      }

      final calibration = Map<String, dynamic>.from(
        summary['calibration'] as Map? ?? {},
      );
      if (calibration['state'] != 'frozen' &&
          AccountDataService.instance.busy) {
        calibration['restoring'] = true;
        calibration['restore_progress'] =
            AccountDataService.instance.restoreProgress;
        calibration['message'] =
            AccountDataService.instance.message ??
            'Restoring uploaded runs before checking calibration.';
      }
      final headline = CalibrationHealthPanel(
        key: ValueKey('${AccountService.instance.userId}:${widget.vehicleId}'),
        calibration: calibration,
        latestRun: selectedRun,
        isLatestRun: selectedId == latest?['recording_id'],
        runSelector: runs.length > 1 && selectedId != null
            ? DropdownButtonFormField<int>(
                key: ValueKey(('health-run', widget.vehicleId, selectedId)),
                initialValue: selectedId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Saved run',
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                ),
                items: [
                  for (final run in runs)
                    DropdownMenuItem(
                      value: run['recording_id'] as int,
                      child: Text(
                        driveLabel(run['started_at'] as String),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(() => _chartRunId = id),
              )
            : null,
      );
      if (saved == 0) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            withContext(headline),
            const SizedBox(height: 16),
            ListenableBuilder(
              listenable: AccountDataService.instance,
              builder: (context, _) => Text(
                AccountDataService.instance.busy
                    ? 'Restoring your saved drives…'
                    : 'Save a drive to see this car’s sensor history. For a new baseline, keep the adapter connected when you start and stop the drive.',
              ),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          withContext(headline),
          if (AccountDataService.instance.syncError != null &&
              !AccountDataService.instance.busy)
            TextButton.icon(
              onPressed: () => AccountDataService.instance.synchronize(),
              icon: const Icon(Icons.sync_problem_outlined),
              label: const Text('Account sync needs attention · Retry'),
            ),
          const SizedBox(height: 24),
          Text('Diagnostic graph', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            analyzed == saved
                ? '$saved saved drives'
                : 'Preparing $analyzed of $saved drives',
          ),
          if (chartId case final int sessionId) ...[
            const SizedBox(height: 16),
            if (runs.isEmpty && drives.length > 1)
              DropdownButtonFormField<int>(
                key: ValueKey((
                  'diagnostic-drive',
                  widget.vehicleId,
                  sessionId,
                )),
                initialValue: sessionId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Saved drive'),
                items: [
                  for (final drive in drives)
                    DropdownMenuItem(
                      value: drive.id,
                      child: Text(driveLabel(drive.startedAt)),
                    ),
                ],
                onChanged: (id) => setState(() => _chartRunId = id),
              ),
            const SizedBox(height: 16),
            SavedDiagnosticPanel(
              key: ValueKey(sessionId),
              sessionId: sessionId,
              chartOnly: true,
            ),
          ] else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'A diagnostic graph appears after a saved drive is analyzed.',
              ),
            ),
        ],
      );
    },
  );
}
