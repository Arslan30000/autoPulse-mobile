import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/recording_sync_service.dart';
import 'package:autopulse_ai/screens/history/recordings_screen.dart';
import 'package:autopulse_ai/screens/diagnostics/diagnostics_screen.dart';
import 'package:autopulse_ai/core/widgets/obd_telemetry_chart.dart';
import 'package:autopulse_ai/core/theme/app_colors.dart';
import 'package:autopulse_ai/core/widgets/telemetry_card.dart';
import 'package:autopulse_ai/core/widgets/telemetry_gauge.dart';
import 'package:autopulse_ai/core/theme/app_text_styles.dart';
import 'package:autopulse_ai/models/obd.dart';
import 'package:autopulse_ai/services/obd/obd_controller.dart';

class LiveObdView extends StatefulWidget {
  final String title;
  final ObdController controller;
  final bool showDemo;
  const LiveObdView({
    super.key,
    required this.title,
    required this.controller,
    this.showDemo = false,
  });

  @override
  State<LiveObdView> createState() => _LiveObdViewState();
}

class _LiveObdViewState extends State<LiveObdView> {
  ObdController get controller => widget.controller;
  Timer? _demoTimer;
  DateTime? _demoStarted;
  int _demoTick = 0;
  bool _active = true;

  bool get _canDemo =>
      _active && widget.showDemo && !controller.isReady && !controller.isBusy;
  bool get _demo => _demoStarted != null && _canDemo;

  @override
  void initState() {
    super.initState();
    controller.addListener(_stopDemoOnConnection);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = TickerMode.of(context);
    if (!_active) _stopDemo();
  }

  @override
  void didUpdateWidget(LiveObdView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller) {
      oldWidget.controller.removeListener(_stopDemoOnConnection);
      controller.addListener(_stopDemoOnConnection);
      _stopDemo();
    }
    if (!_canDemo) _stopDemo();
  }

  @override
  void dispose() {
    _stopDemo();
    controller.removeListener(_stopDemoOnConnection);
    super.dispose();
  }

  void _stopDemo() {
    _demoTimer?.cancel();
    _demoTimer = null;
    _demoStarted = null;
  }

  void _stopDemoOnConnection() {
    if (!_canDemo) _stopDemo();
  }

  void _toggleDemo() => setState(() {
    if (_demo) {
      _stopDemo();
    } else if (_canDemo) {
      _demoStarted = DateTime.now();
      _demoTick = 0;
      _demoTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        setState(() => _demoTick++);
      });
    }
  });

  double _simulatedValue(ObdParameter parameter, int tick) {
    final motion = (1 + math.sin(tick / 5 - math.pi / 2)) / 2;
    return switch (parameter) {
      ObdParameter.speed => 58 * motion,
      ObdParameter.rpm => 780 + 2300 * motion,
      ObdParameter.coolant => 83 + 5 * motion,
      ObdParameter.intake => 26 + 4 * motion,
      ObdParameter.load => 20 + 40 * motion,
      ObdParameter.throttle => 12 + 32 * motion,
      ObdParameter.maf => 3 + 18 * motion,
      ObdParameter.map => 30 + 42 * motion,
      ObdParameter.shortTrim => 2.5 * math.sin(tick / 4),
      ObdParameter.longTrim => 1.5,
    };
  }

  List<ObdSample> get _demoRpmHistory {
    final first = math.max(0, _demoTick - 59);
    return List.generate(_demoTick - first + 1, (index) {
      final tick = first + index;
      final at = _demoStarted!.add(Duration(seconds: tick));
      return ObdSample(
        parameter: ObdParameter.rpm,
        value: _simulatedValue(ObdParameter.rpm, tick),
        status: ObdSampleStatus.valid,
        requestedAt: at,
        receivedAt: at,
        latencyMs: 0,
      );
    });
  }

  Future<void> _recordings(BuildContext context) async {
    final repository = controller.repository;
    if (repository is! RecordingStore) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Recording inspection is unavailable.')),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RecordingsScreen(
          store: repository,
          sync: RecordingSyncService.instance,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final obd = controller;
    const gaugeParameters = [
      ObdParameter.rpm,
      ObdParameter.speed,
      ObdParameter.coolant,
    ];
    final otherParameters = ObdParameter.values
        .where((p) => !gaugeParameters.contains(p))
        .toList();
    return ListenableBuilder(
      listenable: obd,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            IconButton(
              tooltip: 'Diagnostic trouble codes',
              icon: const Icon(Icons.car_crash_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DiagnosticsScreen(controller: controller),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Local recordings',
              onPressed: !obd.transport.isSupported
                  ? null
                  : () => _recordings(context),
              icon: const Icon(Icons.history),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          obd.vehicle.displayName,
                          style: AppTextStyles.titleMedium,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color:
                                (obd.isReady
                                        ? AppColors.success
                                        : AppColors.textTertiary)
                                    .withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _demo
                                ? 'DEMO · SIMULATED'
                                : obd.isReady
                                ? 'LIVE'
                                : 'OFFLINE',
                            style: AppTextStyles.labelSmall.copyWith(
                              color: obd.isReady
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth >= 700) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(child: _gaugeCard(ObdParameter.rpm)),
                              const SizedBox(width: 14),
                              Expanded(
                                flex: 2,
                                child: _gaugeCard(
                                  ObdParameter.speed,
                                  featured: true,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(child: _gaugeCard(ObdParameter.coolant)),
                            ],
                          );
                        }
                        return Column(
                          children: [
                            _gaugeCard(ObdParameter.speed, featured: true),
                            const SizedBox(height: 12),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: _gaugeCard(ObdParameter.rpm)),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _gaugeCard(ObdParameter.coolant),
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: obd.recordingBusy || !obd.isReady
                              ? null
                              : obd.isRecording
                              ? obd.stopRecording
                              : obd.startRecording,
                          icon: Icon(
                            obd.isRecording
                                ? Icons.stop_rounded
                                : Icons.fiber_manual_record,
                            size: 18,
                          ),
                          label: Text(
                            obd.isRecording ? 'Stop recording' : 'Record drive',
                          ),
                        ),
                        if (obd.isRecording || obd.savedSamples > 0)
                          Text(
                            '${obd.savedSamples} samples saved',
                            style: AppTextStyles.bodySmall,
                          ),
                      ],
                    ),
                    if (obd.storageError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          obd.storageError!,
                          style: const TextStyle(color: AppColors.danger),
                        ),
                      ),
                    const SizedBox(height: 28),
                    Text('Engine data', style: AppTextStyles.titleLarge),
                    const SizedBox(height: 16),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth >= 800
                            ? 4
                            : constraints.maxWidth >= 550
                            ? 3
                            : 2;
                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: otherParameters.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisExtent: 155,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                              ),
                          itemBuilder: (context, index) {
                            final p = otherParameters[index];
                            final value = _value(p);
                            final valid = value != null;
                            final quality = _quality(p);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: TelemetryCard(
                                    label: p.label,
                                    value: valid
                                        ? value.toStringAsFixed(p.decimals)
                                        : '--',
                                    unit: p.unit,
                                    icon: _icon(p),
                                    statusColor: valid
                                        ? AppColors.primary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    quality,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'RPM history',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    ObdTelemetryChart(
                      key: ValueKey(_demo),
                      samples: _demo ? _demoRpmHistory : obd.rpmHistory,
                      parameter: ObdParameter.rpm,
                      live: true,
                    ),
                    const SizedBox(height: 24),
                    if (_canDemo)
                      Center(
                        child: OutlinedButton.icon(
                          onPressed: _toggleDemo,
                          icon: Icon(
                            _demo
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                          ),
                          label: Text(_demo ? 'Stop demo' : 'Start demo'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _gaugeCard(ObdParameter p, {bool featured = false}) => Container(
    width: double.infinity,
    padding: EdgeInsets.fromLTRB(
      featured ? 20 : 10,
      10,
      featured ? 20 : 10,
      10,
    ),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: featured
            ? const [Color(0xFF193B49), Color(0xFF0D202B)]
            : const [Color(0xFF172E3A), Color(0xFF112630)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(featured ? 28 : 22),
      border: Border.all(
        color: featured
            ? AppColors.primary.withValues(alpha: .32)
            : AppColors.border,
      ),
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: featured ? 192 : 156),
        child: TelemetryGauge(
          label: p == ObdParameter.rpm
              ? 'Engine RPM'
              : p == ObdParameter.speed
              ? 'Speed'
              : 'Coolant',
          unit: p == ObdParameter.coolant ? '\u00b0C' : p.unit,
          value: _value(p),
          quality: _quality(p),
          minimum: p == ObdParameter.coolant ? -40 : 0,
          maximum: p == ObdParameter.rpm
              ? 8000
              : p == ObdParameter.speed
              ? 240
              : 160,
          divisions: p == ObdParameter.rpm
              ? 8
              : p == ObdParameter.speed
              ? 6
              : 5,
          tickDivisor: p == ObdParameter.rpm ? 1000 : 1,
          accentColor: p == ObdParameter.coolant
              ? const Color(0xFFFFC16B)
              : AppColors.primary,
        ),
      ),
    ),
  );

  IconData _icon(ObdParameter p) => switch (p) {
    ObdParameter.rpm => Icons.speed,
    ObdParameter.speed => Icons.directions_car,
    ObdParameter.coolant || ObdParameter.intake => Icons.thermostat,
    ObdParameter.maf || ObdParameter.map => Icons.air,
    _ => Icons.settings_input_component,
  };

  bool _stale(ObdSample sample) =>
      DateTime.now().difference(sample.receivedAt) > const Duration(seconds: 6);

  double? _value(ObdParameter p) => _demo
      ? _simulatedValue(p, _demoTick)
      : _valid(p)
      ? controller.samples[p]!.value
      : null;

  bool _valid(ObdParameter p) {
    final sample = controller.samples[p];
    return controller.isReady &&
        controller.supported.contains(p) &&
        sample != null &&
        sample.status == ObdSampleStatus.valid &&
        sample.value != null &&
        sample.value!.isFinite &&
        !_stale(sample);
  }

  String _quality(ObdParameter p) {
    if (_demo) return 'Simulated';
    final sample = controller.samples[p];
    if (!controller.isReady) return 'Disconnected';
    if (!controller.supported.contains(p)) return 'Not supported';
    if (sample == null) return 'Waiting';
    if (_stale(sample)) return 'Stale';
    if (_valid(p)) return '${sample.latencyMs} ms response';
    return switch (sample.status) {
      ObdSampleStatus.unsupported => 'Not supported',
      ObdSampleStatus.noData => 'No data',
      ObdSampleStatus.timeout => 'Timed out',
      _ => 'Invalid response',
    };
  }
}
