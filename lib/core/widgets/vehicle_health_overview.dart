import 'package:autopulse_ai/core/widgets/saved_diagnostic_panel.dart';
import 'package:autopulse_ai/core/widgets/diagnostic_range_chart.dart';
import 'package:autopulse_ai/services/account_data_service.dart';
import 'package:autopulse_ai/navigation/app_router.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:flutter/material.dart';

import 'dart:async';

import 'package:autopulse_ai/core/widgets/calibration_health_panel.dart';
import 'package:autopulse_ai/services/account_service.dart';

class VehicleHealthOverview extends StatefulWidget {
  const VehicleHealthOverview({super.key, required this.vehicleId});
  final String? vehicleId;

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
  bool _rebuilding = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleDay();
    _account = AccountService.instance.changes.listen((_) => _reload());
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
      setState(() => _summary = _service?.healthSummary(widget.vehicleId));
    }
  }

  void _syncChanged() {
    if (!AccountDataService.instance.busy) {
      _reload();
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openFinding(int id) async {
    final run = await _service?.visibleRecording(id);
    if (!mounted || run == null) return;
    await Navigator.pushNamed(context, AppRouter.driveReport, arguments: run);
  }

  Future<void> _rebuild() async {
    final vehicle = widget.vehicleId;
    if (vehicle == null || _service == null || _rebuilding) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rebuild this car’s reference?'),
        content: const Text(
          'Your recordings and previous reference will be retained. The updated model uses earlier reference drives; later drives remain separate tests. Scores may change or stay unavailable if coverage is insufficient.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep current'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Rebuild'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() => _rebuilding = true);
    try {
      await _service.rebuildBaseline(vehicle);
      if (mounted) _reload();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Reference rebuild could not finish. Restore this car’s saved drives and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _rebuilding = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
    key: ValueKey('${AccountService.instance.userId}:${widget.vehicleId}'),
    future: _summary,
    builder: (context, snapshot) {
      final theme = Theme.of(context);
      if (snapshot.hasError) {
        return TextButton(
          onPressed: _reload,
          child: const Text('Retry loading vehicle baseline'),
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Loading vehicle baseline',
        );
      }
      final summary = snapshot.data;
      if (summary == null) {
        return const Text(
          'Select a car and save or restore a drive to see its sensor ranges.',
        );
      }
      final checked = summary['checked'] as int;
      final findings = summary['findings'] as List;
      final saved = summary['saved'] as int;
      final analyzed = summary['analyzed'] as int;
      final drives =
          summary['analyzed_drives'] as List<({int id, String startedAt})>;
      final chartId = drives.any((drive) => drive.id == _chartRunId)
          ? _chartRunId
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
        calibration['message'] =
            AccountDataService.instance.message ??
            'Restoring uploaded runs before checking calibration.';
      }
      final headline = CalibrationHealthPanel(
        key: ValueKey('${AccountService.instance.userId}:${widget.vehicleId}'),
        calibration: calibration,
        days: [
          for (final d in summary['daily_health'] as List? ?? [])
            Map<String, dynamic>.from(d as Map),
        ],
        now: DateTime.now(),
        latestRun: summary['latest_run'] as Map<String, dynamic>?,
        onOpenLatestRun: summary['latest_run']?['recording_id'] is int
            ? () => _openFinding(summary['latest_run']['recording_id'] as int)
            : null,
        onRebuild: _rebuilding || AccountDataService.instance.busy
            ? null
            : _rebuild,
      );
      if (saved == 0) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            headline,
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
          headline,
          const SizedBox(height: 24),
          Text('Diagnostic graph', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            analyzed == saved
                ? '$saved saved drives'
                : 'Preparing $analyzed of $saved drives',
          ),
          if (chartId case final int sessionId) ...[
            if (drives.length > 1)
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
          const SizedBox(height: 20),
          Text('Recent anomalies', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          if (calibration['state'] != 'frozen')
            const Text(
              'Calibration is in progress. Daily assessments start with later drives once the reference is set. Earlier findings remain available in diagnostic history.',
            )
          else if (checked == 0)
            const Text(
              'The baseline is ready. No saved drive has been scored against a model yet.',
            )
          else if (findings.isEmpty)
            const Text('No sustained anomalies found in the checked drives.')
          else ...[
            if ((summary['finding_count'] as int) > findings.length)
              Text(
                'Showing the latest ${findings.length} of ${summary['finding_count']} findings.',
              ),
            for (final finding in findings)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: theme.colorScheme.tertiary,
                ),
                title: Text(
                  '${finding['signal']} \u00b7 ${finding['direction']}',
                ),
                subtitle: Text(
                  '${diagnosticConditionLabel(finding['context'] as String)}\n'
                  '${DateTime.parse(finding['detected_at'] as String).toLocal().toString().split('.').first}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openFinding(finding['recording_id'] as int),
              ),
          ],
        ],
      );
    },
  );
}
