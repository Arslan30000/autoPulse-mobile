import 'package:autopulse_ai/core/theme/app_theme.dart';
import 'package:autopulse_ai/core/widgets/calibration_health_panel.dart';
import 'package:autopulse_ai/core/widgets/saved_diagnostic_panel.dart';
import 'package:autopulse_ai/core/widgets/vehicle_health_overview.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/diagnostics/vehicle_diagnostics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Diagnostics extends VehicleDiagnostics {
  _Diagnostics() : super(SqliteObdRecordingRepository());

  static const runs = [
    {'recording_id': 2, 'started_at': '2026-12-02T08:00:00Z', 'score': 96},
    {'recording_id': 1, 'started_at': '2026-12-01T08:00:00Z', 'score': 93},
  ];

  @override
  Future<Map<String, dynamic>?> healthSummary(String? vehicleId) async => {
    'checked': 2,
    'findings': [],
    'saved': 2,
    'analyzed': 2,
    'finding_count': 0,
    'analyzed_drives': [
      (id: 2, startedAt: '2026-12-02T08:00:00Z'),
      (id: 1, startedAt: '2026-12-01T08:00:00Z'),
    ],
    'calibration': {'state': 'frozen'},
    'daily_health': [],
    'latest_run': runs.first,
    'run_health': runs,
  };

  @override
  Future<Map<String, dynamic>?> result(int id) async => null;

  @override
  Future<void> evaluate(int id) async {}
}

void main() {
  Widget shell(Widget child) => MaterialApp(
    theme: AppTheme.darkTheme,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  testWidgets('missing data never creates an illustrative score', (
    tester,
  ) async {
    for (final latest in <Map<String, dynamic>?>[
      null,
      for (final status in ['pending', 'reference', 'insufficient'])
        {'status': status, 'started_at': '2026-12-03T08:00:00Z'},
    ]) {
      await tester.pumpWidget(
        shell(
          CalibrationHealthPanel(
            key: UniqueKey(),
            calibration: const {'state': 'frozen'},
            latestRun: latest,
          ),
        ),
      );
      expect(find.text('100'), findsNothing);
      expect(find.textContaining('Demo'), findsNothing);
      expect(find.textContaining('coverage'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('run selector updates score and graph together', (tester) async {
    final prior = VehicleDiagnostics.instance;
    final diagnostics = _Diagnostics();
    VehicleDiagnostics.instance = diagnostics;
    addTearDown(() {
      VehicleDiagnostics.instance = prior;
      diagnostics.dispose();
    });
    await tester.pumpWidget(
      shell(
        const VehicleHealthOverview(
          vehicleId: 'car',
          liveContext: Text('Live context fixture'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('96'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.byType(CalibrationHealthPanel)).dy,
      lessThanOrEqualTo(
        tester.getTopLeft(find.text('Live context fixture')).dy,
      ),
    );
    expect(
      tester.getBottomLeft(find.text('Live context fixture')).dy,
      lessThan(tester.getTopLeft(find.text('Diagnostic graph')).dy),
    );
    expect(find.byType(ExpansionTile), findsNothing);
    expect(
      tester
          .widget<SavedDiagnosticPanel>(find.byType(SavedDiagnosticPanel))
          .sessionId,
      2,
    );
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    final olderLabel = MaterialLocalizations.of(
      tester.element(find.byType(CalibrationHealthPanel)),
    ).formatMediumDate(DateTime.parse('2026-12-01T08:00:00Z').toLocal());
    await tester.tap(find.textContaining(olderLabel).last);
    await tester.pumpAndSettle();
    expect(find.text('93'), findsOneWidget);
    expect(find.text('96'), findsNothing);
    expect(
      tester
          .widget<SavedDiagnosticPanel>(find.byType(SavedDiagnosticPanel))
          .sessionId,
      1,
    );
    expect(find.textContaining('coverage'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('run selector and score fit phones with large text', (
    tester,
  ) async {
    final prior = VehicleDiagnostics.instance;
    final diagnostics = _Diagnostics();
    VehicleDiagnostics.instance = diagnostics;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      VehicleDiagnostics.instance = prior;
      diagnostics.dispose();
    });
    for (final width in [320.0, 390.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1200);
      await tester.pumpWidget(
        shell(
          const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: VehicleHealthOverview(vehicleId: 'car'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('96'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<int>), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
