import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:autopulse_ai/core/theme/app_theme.dart';
import 'package:autopulse_ai/core/theme/app_colors.dart';
import 'package:autopulse_ai/core/widgets/calibration_health_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final collecting = <String, dynamic>{'state': 'collecting', 'progress': 62};
  final frozen = <String, dynamic>{'state': 'frozen', 'reference_version': 1};
  Widget panel(
    Map<String, dynamic> calibration, {
    double scale = 1,
    GlobalKey? capture,
    Map<String, dynamic>? latest,
    Widget? selector,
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
              latestRun: latest,
              runSelector: selector,
            ),
          ),
        ),
      ),
    ),
  );
  testWidgets(
    'only selected run is shown with no detail menus or daily fallback',
    (tester) async {
      await tester.pumpWidget(panel(collecting));
      expect(find.text('62%'), findsOneWidget);
      await tester.pumpWidget(panel(frozen));
      expect(find.text('No saved runs yet'), findsOneWidget);
      expect(find.text('100'), findsNothing);
      await tester.pumpWidget(
        panel(
          frozen,
          latest: {'started_at': '2026-11-22T10:00:00Z', 'score': 100},
        ),
      );
      expect(find.text('100'), findsOneWidget);
      expect(find.byType(ExpansionTile), findsNothing);
      for (final title in [
        'Daily history',
        'Assessment details',
        'Baseline details',
        'Learned baseline',
      ]) {
        expect(find.text(title), findsNothing);
      }
    },
  );
  testWidgets('missing latest evidence never creates a numerical score', (
    tester,
  ) async {
    await tester.pumpWidget(
      panel(
        frozen,
        latest: {
          'started_at': '2026-11-22T10:00:00Z',
          'status': 'insufficient',
          'score': null,
        },
      ),
    );
    expect(find.text('Score unavailable'), findsOneWidget);
    expect(find.text('100'), findsNothing);
  });
  testWidgets('preview provenance remains accessible and 100 is green', (
    tester,
  ) async {
    await tester.pumpWidget(
      panel(
        frozen,
        latest: {
          'started_at': '2026-11-22T10:00:00Z',
          'status': 'reference',
          'preview': {'score': 100, 'reference_replay': true},
        },
      ),
    );
    expect(find.text('100'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(
      find.byTooltip(
        'Reference replay; not an independent assessment. Uses relaxed reliability, duration and coverage requirements.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .color,
      AppColors.success,
    );
    await tester.pumpWidget(
      panel(
        frozen,
        latest: {'started_at': '2026-11-22T10:00:00Z', 'score': 91},
      ),
    );
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .color,
      AppColors.warning,
    );
  });
  testWidgets('phone/tablet and large text do not overflow', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final width in [320.0, 390.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1200);
      await tester.pumpWidget(
        panel(
          frozen,
          scale: 2,
          latest: {'started_at': '2026-11-22T10:00:00Z', 'score': 100},
        ),
      );
      expect(tester.takeException(), isNull);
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
        for (final state in [
          collecting,
          {
            ...collecting,
            'restoring': true,
            'restore_progress': .49,
            'message': 'Restoring saved history...',
          },
          frozen,
          {
            ...frozen,
            'context_model': 'baseline-snapshot-v2-load',
            'score_pid': 4,
            'modeled_pids': [4],
            'score_contexts': ['idling:ordinary'],
            'limited_contexts': ['cityCruising:ordinary'],
          },
        ]) {
          final key = GlobalKey();
          await tester.pumpWidget(
            panel(
              state,
              capture: key,
              selector: state['state'] == 'frozen'
                  ? DropdownButtonFormField<int>(
                      initialValue: 1,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Saved run',
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 1,
                          child: Text('Sun, Nov 22 · 3:00 PM'),
                        ),
                      ],
                      onChanged: (_) {},
                    )
                  : null,
              latest: {
                'started_at': '2026-11-22T10:00:00Z',
                'status': state['score_pid'] == 4 ? 'insufficient' : 'ready',
                'score': state['score_pid'] == 4 ? null : 98,
                'assessed_seconds': state['score_pid'] == 4 ? 200.0 : 1800.0,
                'coverage': state['score_pid'] == 4 ? .07 : .95,
                if (state['score_pid'] == 4)
                  'preview': {
                    'score': 100,
                    'experimental': true,
                    'reference_replay': true,
                    'assessed_seconds': 760.0,
                    'coverage': .82,
                  },
              },
            ),
          );
          await tester.pumpAndSettle();
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final img = await boundary.toImage(pixelRatio: 1);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            final dir = Directory('build/calibration-previews');
            await dir.create(recursive: true);
            await File(
              '${dir.path}/${state['restoring'] == true ? 'restoring' : state['baseline_profile'] ?? state['score_pid'] ?? state['state']}-${width.round()}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            img.dispose();
          });
        }
      }
    });
  }
}
