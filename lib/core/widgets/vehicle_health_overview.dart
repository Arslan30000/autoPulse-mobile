import 'package:autopulse_ai/models/driving_context.dart';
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
  String? _condition;
  Timer? _dayTimer;
  StreamSubscription<void>? _account;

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
      _condition = null;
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
    if (mounted) setState(() {});
  }

  String _label(String condition) {
    if (condition == 'all') return 'Context unavailable';
    final parts = condition.split(':');
    return [
      DrivingState.values.byName(parts.first).label,
      if (parts.contains('demand')) 'High demand',
      if (parts.contains('initial')) 'Early drive',
      if (parts.contains('later')) 'Later drive',
    ].join(' \u00b7 ');
  }

  String _range(Map signal, String unit) =>
      '${(signal['low'] as num).toStringAsFixed(1)}\u2013'
      '${(signal['high'] as num).toStringAsFixed(1)} $unit';

  Future<void> _openFinding(int id) async {
    final run = await _service?.visibleRecording(id);
    if (!mounted || run == null) return;
    await Navigator.pushNamed(context, AppRouter.driveReport, arguments: run);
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
      final contexts = summary['contexts'] as Map;
      final options = contexts.keys.cast<String>().toList()
        ..sort(
          (a, b) => a == 'all'
              ? 1
              : b == 'all'
              ? -1
              : a.compareTo(b),
        );
      final selected = options.contains(_condition)
          ? _condition
          : options.firstOrNull;
      final signals = (contexts[selected] as Map?)?.values ?? const [];
      final version = summary['reference_version'] as int;
      final checked = summary['checked'] as int;
      final findings = summary['findings'] as List;
      final saved = summary['saved'] as int;
      final analyzed = summary['analyzed'] as int;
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
          Text(
            calibration['state'] == 'frozen'
                ? 'Personal baseline ranges'
                : 'Recorded ranges',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            analyzed == saved
                ? '$saved saved drives'
                : 'Preparing $analyzed of $saved drives',
          ),
          if (selected != null) ...[
            const SizedBox(height: 12),
            DropdownButton<String>(
              isExpanded: true,
              value: selected,
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option,
                    child: Text(
                      _label(option),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _condition = value),
            ),
            for (final item in signals)
              Builder(
                builder: (context) {
                  final signal = item as Map;
                  final unit = signal['unit'] == 'C'
                      ? '°C'
                      : signal['unit'] as String? ?? '';
                  final band =
                      (signal['example_band'] ?? signal['expected']) as Map?;
                  final observed = signal['low'] == null
                      ? null
                      : _range(signal, unit);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(signal['name'] as String),
                    subtitle: Text(
                      band == null
                          ? observed ?? 'Range unavailable'
                          : 'Expected: ${_range(band, unit)}',
                    ),
                  );
                },
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('About these ranges'),
              children: [
                const ListTile(
                  title: Text(
                    'Recorded ranges combine the middle readings from comparable drives. Expected ranges come from your personal model once it is available.',
                  ),
                ),
                if (version > 0)
                  ListTile(
                    title: Text('$checked drives checked · Model v$version'),
                  ),
              ],
            ),
          ] else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Ranges appear after a saved drive is analyzed.'),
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
                  '${_label(finding['context'] as String)}\n'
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
