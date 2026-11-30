import 'package:autopulse_ai/core/widgets/diagnostic_range_chart.dart';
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
        seconds: 30,
        context: 'steadyCruise:ordinary:initial',
        value: 8,
        low: 5,
        high: 9,
      ),
    ],
  };
}

void main() {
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
    expect(chart.data.lineBarsData.map((bar) => bar.spots[2].y), [6, 9, 10]);
    expect(chart.data.lineBarsData.last.spots[3], FlSpot.nullSpot);
    expect(find.text('Upper and lower limits'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
