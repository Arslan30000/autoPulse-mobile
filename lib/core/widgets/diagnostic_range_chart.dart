import 'dart:math' as math;

import 'package:autopulse_ai/models/driving_context.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

class DiagnosticRangeChart extends StatefulWidget {
  const DiagnosticRangeChart({
    super.key,
    required this.sessionId,
    required this.report,
  });

  final int sessionId;
  final Map<String, dynamic> report;

  @override
  State<DiagnosticRangeChart> createState() => _DiagnosticRangeChartState();
}

class _DiagnosticRangeChartState extends State<DiagnosticRangeChart> {
  late var _trace = _load();
  int? _pid;
  String? _condition;
  final _transform = TransformationController();
  double _plotWidth = 1;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _zoom(double factor) {
    final scale = _transform.value.getMaxScaleOnAxis();
    final next = (scale * factor).clamp(1.0, 64.0);
    final center = (_plotWidth / 2 - _transform.value.storage[12]) / scale;
    final translation = (_plotWidth / 2 - center * next).clamp(
      -_plotWidth * (next - 1),
      0.0,
    );
    _transform.value = Matrix4.identity()
      ..translateByDouble(translation, 0, 0, 1)
      ..scaleByDouble(next, next, 1, 1);
  }

  Future<Map<int, List<DiagnosticChartPoint>>> _load() =>
      VehicleDiagnostics.instance?.chart(widget.sessionId, widget.report) ??
      Future.value({});

  @override
  void didUpdateWidget(DiagnosticRangeChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId ||
        oldWidget.report['model_version'] != widget.report['model_version'] ||
        oldWidget.report['calibration_schema'] !=
            widget.report['calibration_schema'] ||
        oldWidget.report['preview_reference_version'] !=
            widget.report['preview_reference_version'] ||
        oldWidget.report['context_model'] != widget.report['context_model']) {
      _trace = _load();
      _transform.value = Matrix4.identity();
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<Map<int, List<DiagnosticChartPoint>>>(
    future: _trace,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() {
            _trace = _load();
          }),
          child: const Text('Retry loading diagnostic graph'),
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Loading diagnostic graph',
        );
      }
      final traces = snapshot.data ?? {};
      if (traces.isEmpty) {
        return const Text('No usable sensor readings for this drive.');
      }
      final primary =
          (widget.report['baseline_preview'] as Map?)?['signal_pid'] as int?;
      final pid = traces.containsKey(_pid)
          ? _pid!
          : traces.containsKey(primary)
          ? primary!
          : traces.keys.first;
      final points = traces[pid]!;
      final conditions = points.map((p) => p.context).toSet();
      final selected = conditions.contains(_condition) ? _condition : null;
      final check = (widget.report['checks'] as Map?)?['$pid'] as Map?;
      final shown = points
          .where((p) => selected == null || p.context == selected)
          .toList();
      final hasGaps = shown.indexed
          .skip(1)
          .any((entry) => entry.$2.seconds - shown[entry.$1 - 1].seconds > 5.1);
      final hasModel = shown.any((p) => p.low != null);
      final incompleteModel =
          hasModel && shown.any((p) => p.low == null || p.high == null);
      final previous =
          (widget.report['previous_ranges'] as Map?)?['$pid'] as Map?;
      final historical = selected == null ? null : previous?[selected] as Map?;
      final recorded = selected == null
          ? (shown.length >= 5
                ? diagnosticObservedRange(
                    shown.map((point) => point.value).toList(),
                  )
                : null)
          : (check?['ranges'] as Map?)?[selected] as Map?;
      final hasHistory = historical != null && !hasModel;
      final band = hasModel ? null : historical ?? recorded;
      final unit = signalParameter(pid).unit;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<int>(
            key: ValueKey(pid),
            initialValue: pid,
            decoration: const InputDecoration(
              labelText: 'Sensor',
              floatingLabelBehavior: FloatingLabelBehavior.always,
            ),
            isExpanded: true,
            items: [
              for (final id in traces.keys)
                DropdownMenuItem(
                  value: id,
                  child: Text(signalParameter(id).label),
                ),
            ],
            onChanged: (value) => setState(() {
              _pid = value;
              _condition = null;
              _transform.value = Matrix4.identity();
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey((pid, selected)),
            initialValue: selected ?? '',
            decoration: const InputDecoration(
              labelText: 'Driving condition',
              floatingLabelBehavior: FloatingLabelBehavior.always,
            ),
            isExpanded: true,
            items: [
              const DropdownMenuItem(value: '', child: Text('Whole drive')),
              for (final condition in conditions)
                DropdownMenuItem(
                  value: condition,
                  child: Text(
                    diagnosticConditionLabel(condition),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() {
              _condition = value;
              _transform.value = Matrix4.identity();
            }),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Zoom in',
                onPressed: () => _zoom(2),
                icon: const Icon(Icons.zoom_in),
              ),
              IconButton(
                tooltip: 'Zoom out',
                onPressed: () => _zoom(.5),
                icon: const Icon(Icons.zoom_out),
              ),
              TextButton.icon(
                onPressed: () => _transform.value = Matrix4.identity(),
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset view'),
              ),
            ],
          ),
          _plot(context, shown, unit == 'C' ? '°C' : unit, band),
          if (hasGaps)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                selected == null ? 'Gaps mark unavailable readings.' : 'Gaps mark other driving conditions or unavailable readings.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              _legend(
                context,
                Theme.of(context).colorScheme.primary,
                'Recorded readings',
              ),
              if (hasModel || band != null)
                _legend(
                  context,
                  Theme.of(context).colorScheme.tertiary,
                  'Upper and lower limits',
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hasModel
                ? widget.report['reference'] == true
                      ? 'Reference-fit band · not independent validation.'
                      : 'Context-dependent model band.'
                : hasHistory
                ? 'Limits show the middle 80% of readings from the previous comparable drive.'
                : band != null
                ? 'Limits show the middle 80% of readings in this drive. A model comparison is unavailable.'
                : 'No comparison limits are available for this selection.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (incompleteModel)
            Text(
              'Faint connectors mark intervals where the model could not assess the readings.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      );
    },
  );

  Widget _legend(BuildContext context, Color color, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 16, height: 3, color: color),
      const SizedBox(width: 6),
      Flexible(
        child: Text(label, style: Theme.of(context).textTheme.bodySmall),
      ),
    ],
  );

  Widget _plot(
    BuildContext context,
    List<DiagnosticChartPoint> points,
    String unit,
    Map? band,
  ) {
    final theme = Theme.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final axisWidth = math.max(56.0, 40 * textScale);
    final measured = <FlSpot>[];
    final lower = <FlSpot>[];
    final upper = <FlSpot>[];
    final lowerConnectors = <FlSpot>[];
    final upperConnectors = <FlSpot>[];
    final isolated = <FlSpot>{};
    final low = (band?['low'] as num?)?.toDouble();
    final high = (band?['high'] as num?)?.toDouble();
    final hasLimits = low != null || points.any((p) => p.low != null);
    final minutes = points.last.seconds >= 120;
    final divisor = minutes ? 60 : 1;
    double? last;
    (FlSpot, FlSpot)? lastBand;
    var missingBand = false;
    var minY = points.first.value;
    var maxY = minY;
    var segmentSize = 0;
    for (final p in points) {
      final x = p.seconds / divisor;
      if (last != null && p.seconds - last > 5.1) {
        if (segmentSize == 1) isolated.add(measured.last);
        measured.add(FlSpot.nullSpot);
        if (hasLimits) {
          lower.add(FlSpot.nullSpot);
          upper.add(FlSpot.nullSpot);
        }
        segmentSize = 0;
        lastBand = null;
        missingBand = false;
      }
      last = p.seconds;
      segmentSize++;
      measured.add(FlSpot(x, p.value));
      final bottom = p.low ?? low;
      final top = p.high ?? high;
      if (hasLimits) {
        if (bottom == null || top == null) {
          lower.add(FlSpot.nullSpot);
          upper.add(FlSpot.nullSpot);
          missingBand = true;
        } else {
          final pair = (FlSpot(x, bottom), FlSpot(x, top));
          if (missingBand && lastBand != null) {
            lowerConnectors.addAll([lastBand.$1, pair.$1, FlSpot.nullSpot]);
            upperConnectors.addAll([lastBand.$2, pair.$2, FlSpot.nullSpot]);
          }
          lower.add(pair.$1);
          upper.add(pair.$2);
          lastBand = pair;
          missingBand = false;
        }
      }
      minY = math.min(minY, math.min(p.value, bottom ?? p.value));
      maxY = math.max(maxY, math.max(p.value, top ?? p.value));
    }
    if (segmentSize == 1) isolated.add(measured.last);
    final padding = math.max((maxY - minY) * .1, .05);
    final ink = theme.colorScheme.primary;
    final limit = theme.colorScheme.tertiary;
    final tick = theme.textTheme.bodySmall;
    final first = points.first.seconds / divisor;
    final end = points.last.seconds / divisor;
    final maxX = end == first ? end + 1 / divisor : end;
    final limitDash = [5, 4];
    return LayoutBuilder(
      builder: (context, constraints) {
        _plotWidth = math.max(1, constraints.maxWidth - axisWidth - 20);
        return Semantics(
          label:
              'Diagnostic graph, $unit over elapsed drive time. Use the sensor and driving condition selectors to change the readings shown.',
          child: SizedBox(
            height: 285,
            child: LineChart(
              transformationConfig: FlTransformationConfig(
                scaleAxis: FlScaleAxis.horizontal,
                maxScale: 64,
                transformationController: _transform,
              ),
              LineChartData(
                minX: first,
                maxX: maxX,
                minY: minY - padding,
                maxY: maxY + padding,
                clipData: const FlClipData.all(),
                borderData: FlBorderData(show: false),
                gridData: const FlGridData(drawVerticalLine: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  leftTitles: AxisTitles(
                    axisNameWidget: Text(unit, style: tick),
                    axisNameSize: 20,
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: axisWidth,
                      minIncluded: false,
                      maxIncluded: false,
                      getTitlesWidget: (value, meta) => Text(
                        value.toStringAsFixed(meta.appliedInterval < 1 ? 2 : 0),
                        style: tick,
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    axisNameWidget: FittedBox(
                      child: Text(
                        'Elapsed time (${minutes ? 'min' : 's'})',
                        style: tick,
                      ),
                    ),
                    axisNameSize: 24,
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      minIncluded: false,
                      maxIncluded: false,
                      getTitlesWidget: (value, meta) => Text(
                        value.toStringAsFixed(meta.appliedInterval < 1 ? 1 : 0),
                        style: tick,
                      ),
                    ),
                  ),
                ),
                lineBarsData: [
                  if (hasLimits)
                    for (final spots in [lower, upper])
                      LineChartBarData(
                        spots: spots,
                        color: limit,
                        dashArray: limitDash,
                        barWidth: 1.5,
                        dotData: const FlDotData(show: false),
                      ),
                  LineChartBarData(
                    spots: measured,
                    barWidth: 2,
                    color: ink,
                    dotData: FlDotData(
                      show: true,
                      checkToShowDot: (spot, _) => isolated.contains(spot),
                      getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                        radius: 2,
                        color: ink,
                        strokeWidth: 0,
                      ),
                    ),
                  ),
                  for (final spots in [lowerConnectors, upperConnectors])
                    if (spots.isNotEmpty)
                      LineChartBarData(
                        spots: spots,
                        color: limit.withValues(alpha: .55),
                        barWidth: 1.4,
                        dashArray: [2, 5],
                        dotData: const FlDotData(show: false),
                      ),
                ],
                betweenBarsData: [
                  if (hasLimits)
                    BetweenBarsData(
                      fromIndex: 0,
                      toIndex: 1,
                      color: limit.withValues(alpha: .13),
                    ),
                ],
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipColor: (_) => theme.colorScheme.inverseSurface,
                    getTooltipItems: (spots) => [
                      for (final spot in spots)
                        if (spot.barIndex > 2)
                          null
                        else
                          LineTooltipItem(
                            '${!hasLimits || spot.barIndex == 2
                                ? 'Recorded'
                                : spot.barIndex == 0
                                ? 'Lower limit'
                                : 'Upper limit'}  ${spot.y.toStringAsFixed(2)} $unit',
                            TextStyle(
                              color: theme.colorScheme.onInverseSurface,
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              duration: Duration.zero,
            ),
          ),
        );
      },
    );
  }
}

String diagnosticConditionLabel(String context) {
  final parts = context.split(':');
  return [
    DrivingState.values
            .where((s) => s.name == parts.first)
            .firstOrNull
            ?.label ??
        'Context unavailable',
    if (parts.contains('demand')) 'High demand',
    if (parts.contains('initial')) 'Early drive',
    if (parts.contains('later')) 'Later drive',
  ].join(' · ');
}
