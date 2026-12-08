import 'dart:async';

import 'package:autopulse_ai/core/widgets/diagnostic_range_chart.dart';
import 'package:autopulse_ai/core/widgets/saved_diagnostic_panel.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/diagnostics/diagnostic_scorer.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureDiagnostics extends VehicleDiagnostics {
  _FixtureDiagnostics() : super(SqliteObdRecordingRepository());

  @override
  Future<Map<int, List<DiagnosticChartPoint>>> chart(
    int id,
    Map<String, dynamic> report,
  ) async => {
    16: [
      (seconds: 0, context: 'all', value: 2, low: null, high: null),
      (
        seconds: 5,
        context: 'steadyCruise:ordinary:initial',
        value: 7,
        low: 5,
        high: 8,
      ),
      (
        seconds: 10,
        context: 'steadyCruise:ordinary:initial',
        value: 10,
        low: 6,
        high: 9,
      ),
      (
        seconds: 15,
        context: 'steadyCruise:ordinary:initial',
        value: 8,
        low: null,
        high: null,
      ),
      (
        seconds: 20,
        context: 'steadyCruise:ordinary:initial',
        value: 8,
        low: 5,
        high: 9,
      ),
      (
        seconds: 30,
        context: 'steadyCruise:ordinary:initial',
        value: 8,
        low: 5,
        high: 9,
      ),
    ],
  };
}

class _RefreshingDiagnostics extends _FixtureDiagnostics {
  Completer<Map<String, dynamic>?>? pending;
  int chartLoads = 0;
  final report = <String, dynamic>{
    'baseline_preview': {'signal_pid': 4},
  };

  void beginRefresh() {
    pending = Completer<Map<String, dynamic>?>();
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>?> result(int id) =>
      pending?.future ?? Future.value(report);

  @override
  Future<void> evaluate(int id) async {}

  @override
  Future<Map<int, List<DiagnosticChartPoint>>> chart(
    int id,
    Map<String, dynamic> report,
  ) async {
    chartLoads++;
    final data = await super.chart(id, report);
    return {...data, 4: data[16]!};
  }
}

void main() {
  testWidgets('background refresh retains chart, sensor, condition and zoom', (
    tester,
  ) async {
    final service = _RefreshingDiagnostics();
    final previous = VehicleDiagnostics.instance;
    VehicleDiagnostics.instance = service;
    addTearDown(() {
      VehicleDiagnostics.instance = previous;
      service.dispose();
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SavedDiagnosticPanel(sessionId: 1, chartOnly: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<DropdownButtonFormField<int>>(
          find.byType(DropdownButtonFormField<int>),
        )
        .onChanged!(16);
    await tester.pumpAndSettle();
    tester
        .widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>),
        )
        .onChanged!('all');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    final state = tester.state(find.byType(DiagnosticRangeChart));
    void check() {
      expect(tester.state(find.byType(DiagnosticRangeChart)), same(state));
      expect(
        tester
            .widget<DropdownButtonFormField<int>>(
              find.byType(DropdownButtonFormField<int>),
            )
            .initialValue,
        16,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .initialValue,
        'all',
      );
      expect(
        tester
            .widget<LineChart>(find.byType(LineChart))
            .transformationConfig
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        2,
      );
      expect(service.chartLoads, 1);
    }

    service.beginRefresh();
    await tester.pump();
    check();
    service.pending!.complete({...service.report});
    await tester.pumpAndSettle();
    check();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'graph adapts to phone/tablet large text and supports pinch zoom',
    (tester) async {
      final service = _FixtureDiagnostics();
      final previous = VehicleDiagnostics.instance;
      VehicleDiagnostics.instance = service;
      addTearDown(() {
        VehicleDiagnostics.instance = previous;
        service.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      tester.view.devicePixelRatio = 1;
      for (final width in [320.0, 390.0, 800.0]) {
        tester.view.physicalSize = Size(width, 1100);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: DiagnosticRangeChart(
                    key: ValueKey(width),
                    sessionId: 1,
                    report: const {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      final center = tester.getCenter(find.byType(LineChart));
      final a = await tester.startGesture(
        center - const Offset(30, 0),
        pointer: 1,
      );
      final b = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 2,
      );
      await tester.pump();
      await a.moveTo(center - const Offset(75, 0));
      await b.moveTo(center + const Offset(75, 0));
      await tester.pump();
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      final chart = tester.widget<LineChart>(find.byType(LineChart));
      expect(
        chart.transformationConfig.transformationController!.value
            .getMaxScaleOnAxis(),
        greaterThan(1),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('plots measured readings and both changing limits with gaps', (
    tester,
  ) async {
    final service = _FixtureDiagnostics();
    final previous = VehicleDiagnostics.instance;
    VehicleDiagnostics.instance = service;
    addTearDown(() {
      VehicleDiagnostics.instance = previous;
      service.dispose();
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DiagnosticRangeChart(sessionId: 1, report: {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chart = tester.widget<LineChart>(find.byType(LineChart));
    final bars = chart.data.lineBarsData;
    expect(bars.take(3).map((bar) => bar.spots[2].y), [6, 9, 10]);
    expect(bars[0].spots[3], FlSpot.nullSpot);
    expect(bars[2].spots[5], FlSpot.nullSpot);
    expect(bars[3].spots, [
      const FlSpot(10, 6),
      const FlSpot(20, 5),
      FlSpot.nullSpot,
    ]);
    expect(bars[4].spots, [
      const FlSpot(10, 9),
      const FlSpot(20, 9),
      FlSpot.nullSpot,
    ]);
    expect(chart.data.betweenBarsData, hasLength(1));
    expect(find.text('Upper and lower limits'), findsOneWidget);
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    final zoomed = tester.widget<LineChart>(find.byType(LineChart));
    expect(
      zoomed.transformationConfig.transformationController!.value
          .getMaxScaleOnAxis(),
      2,
    );
    await tester.tap(find.text('Reset view'));
    await tester.pump();
    expect(
      zoomed.transformationConfig.transformationController!.value
          .getMaxScaleOnAxis(),
      1,
    );
    expect(tester.takeException(), isNull);
  });
}
