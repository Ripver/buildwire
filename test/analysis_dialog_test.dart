import 'dart:io';
import 'dart:ui' as ui;

import 'package:buildwire/main.dart';
import 'package:buildwire/templates.dart';
import 'package:buildwire/ui/analysis_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'device_maker_test.dart' as base;

void main() {
  testWidgets('the installation study opens and lists loads, protection and its assumptions', (tester) async {
    final shotDir = Platform.environment['SHOT_DIR'];
    if (shotDir != null) {
      await tester.runAsync(() async {
        for (final (family, path) in [
          ('Inter', 'assets/fonts/Inter.ttf'),
          ('MaterialIcons', '/Users/User/tools/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf'),
        ]) {
          await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())))).load();
        }
      });
    }
    tester.view.physicalSize = const Size(1440, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = base.buildApp()..openBuilder();
    app.applyTemplate(kTemplates.firstWhere((t) => t.id == 'dol'));
    await tester.pumpWidget(RepaintBoundary(child: BuildWireApp(app: app)));
    await tester.pump();
    app.startSimulation();
    app.clickDevice(app.project.devices.firstWhere((d) => d.tag == 'QF1'));
    app.clickDevice(app.project.devices.firstWhere((d) => d.tag == 'F2'));
    app.pressDevice(app.project.devices.firstWhere((d) => d.tag == 'S1'), true);
    app.pressDevice(app.project.devices.firstWhere((d) => d.tag == 'S1'), false);
    for (var i = 0; i < 40; i++) {
      app.advance(0.1);
    }
    await tester.pump();

    // Opened as the Tools menu does. The simulation keeps animating, so frames are pumped for a set time.
    showAnalysis(tester.element(find.byType(Scaffold).first), app);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Analisis instalasi'), findsWidgets);
    expect(find.byKey(const ValueKey('analysis-summary')), findsOneWidget);
    expect(find.textContaining('M1'), findsWidgets, reason: 'the running motor is in the load list');
    expect(find.textContaining('QF1'), findsWidgets, reason: 'the main breaker is in the protection list');
    if (shotDir != null) {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
      final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
      final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
      File('$shotDir/analysis.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    }
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pump(const Duration(milliseconds: 400));
    app.stopSimulation();
    await tester.pump(const Duration(milliseconds: 300));
  });
}
