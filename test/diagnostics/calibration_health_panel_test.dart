import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:autopulse_ai/core/theme/app_theme.dart';
import 'package:autopulse_ai/core/widgets/calibration_health_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 22, 12);
  final collecting = <String, dynamic>{
    'state': 'collecting',
    'progress': 62,
    'fitting_days': 2,
    'calibration_days': 0,
    'qualified_drives': 3,
    'usable_seconds': 1680,
  };
  final frozen = <String, dynamic>{
    'state': 'frozen',
    'progress': 100,
    'reference_version': 1,
    'historical_unverified': true,
  };
  final days = <Map<String, dynamic>>[
    {
      'date': '2026-11-22',
      'score': 98,
      'assessed_seconds': 1800,
      'coverage': .95,
      'event_seconds': 36,
      'drive_count': 2,
    },
    {
      'date': '2026-11-21',
      'score': 100,
      'assessed_seconds': 900,
      'coverage': .92,
      'event_seconds': 0,
      'drive_count': 1,
    },
  ];
  Widget panel(
    Map<String, dynamic> calibration, {
    List<Map<String, dynamic>>? data,
    double scale = 1,
    GlobalKey? capture,
  }) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.darkTheme,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: RepaintBoundary(
        key: capture,
        child: Scaffold(
          appBar: AppBar(title: const Text('Vehicle Health')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CalibrationHealthPanel(
              calibration: calibration,
              days: data ?? days,
              now: now,
            ),
          ),
        ),
      ),
    ),
  );
  testWidgets('banner yields to daily score; history and empty day work', (
    tester,
  ) async {
    await tester.pumpWidget(panel(collecting));
    expect(find.byKey(const ValueKey('calibration-banner')), findsOneWidget);
    expect(find.text('62%'), findsOneWidget);
    expect(find.byKey(const ValueKey('daily-health-card')), findsNothing);
    await tester.pumpWidget(panel(frozen));
    expect(find.byKey(const ValueKey('calibration-banner')), findsNothing);
    expect(find.text('98'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous recorded day'));
    await tester.pump();
    expect(find.text('100'), findsOneWidget);
    await tester.pumpWidget(panel(frozen, data: []));
    expect(find.text('Your next drive starts here'), findsOneWidget);
    expect(find.text('100'), findsNothing);
  });
  testWidgets('shows the latest saved score when today has no score', (
    tester,
  ) async {
    await tester.pumpWidget(
      panel(frozen, data: days.where((day) => day['score'] == 100).toList()),
    );
    expect(find.text('100'), findsOneWidget);
    await tester.tap(find.byTooltip('Next recorded day'));
    await tester.pump();
    expect(find.text('Your next drive starts here'), findsOneWidget);
  });
  testWidgets('phone/tablet and large text do not overflow', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final width in [320.0, 390.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1200);
      for (final state in [collecting, frozen]) {
        await tester.pumpWidget(panel(state, scale: 1.6));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
  });
  if (const bool.fromEnvironment('CAPTURE_CALIBRATION')) {
    testWidgets('capture themed widget previews with illustrative data', (
      tester,
    ) async {
      final font = FontLoader('Inter');
      for (final weight in [
        'Regular',
        'Medium',
        'SemiBold',
        'Bold',
        'ExtraBold',
      ]) {
        font.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
      }
      await font.load();
      final packageConfig = File('.dart_tool/package_config.json');
      final packages =
          (jsonDecode(packageConfig.readAsStringSync()) as Map)['packages']
              as List;
      final flutter = packages.cast<Map>().firstWhere(
        (p) => p['name'] == 'flutter',
      );
      final flutterRoot = packageConfig.absolute.uri.resolve(
        '${flutter['rootUri']}/',
      );
      final icons = File.fromUri(
        flutterRoot.resolve(
          '../../bin/cache/artifacts/material_fonts/materialicons-regular.otf',
        ),
      ).readAsBytesSync();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(icons)))).load();
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final width in [390.0, 800.0]) {
        tester.view.physicalSize = Size(width, 1100);
        for (final state in [collecting, frozen]) {
          final key = GlobalKey();
          await tester.pumpWidget(panel(state, capture: key));
          await tester.pumpAndSettle();
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final img = await boundary.toImage(pixelRatio: 1);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            final dir = Directory('build/calibration-previews');
            await dir.create(recursive: true);
            await File('${dir.path}/${state['state']}-${width.round()}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
            img.dispose();
          });
        }
      }
    });
  }
}
