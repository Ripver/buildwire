import 'dart:convert';
import 'dart:io';

import 'package:buildwire/app_state.dart';
import 'package:buildwire/main.dart';
import 'package:buildwire/model/custom_device.dart';
import 'package:buildwire/model/device_def.dart';
import 'package:buildwire/model/project.dart';
import 'package:buildwire/sound.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Quiet extends SoundPlayer {
  @override
  Future<void> play(String name, bool enabled) async {}
  @override
  Future<void> setLoops(Set<String> names) async {}
  @override
  Future<void> mixLoop(String name, double volume, double rate) async {}
  @override
  Future<void> preload(Iterable<String> names) async {}
  @override
  Future<void> stopShots() async {}
}

AppState buildApp() {
  final list = jsonDecode(File('assets/devices/index.json').readAsStringSync()) as List<dynamic>;
  final defs = {for (final item in list) (item as Map<String, dynamic>)['id'] as String: DeviceDef.fromJson(item)};
  return AppState(defs, null, sound: Quiet());
}

CustomDeviceSpec relaySpec() => CustomDeviceSpec(
      id: 'custom_test_relay',
      name: 'Relay uji',
      designator: 'K',
      terminals: [CustomTerminal('A1', 0.2, 0.05), CustomTerminal('A2', 0.8, 0.05), CustomTerminal('11', 0.3, 0.95), CustomTerminal('14', 0.7, 0.95)],
      controls: [CustomControl('ambang', 'Ambang', unit: 'V', min: 0, max: 250, fallback: 180)],
      script: 'keadaan: lepas, narik\n'
          'jika tegangan A1-A2 >= slider "ambang" * 1 V:\n'
          '    jadi narik\n'
          'selain itu:\n'
          '    jadi lepas\n'
          'sambung 11 ke 14 saat narik\n',
    );

void main() {
  test('a spec becomes a definition with its program, controls and states, and reads back the same', () {
    final spec = relaySpec();
    final json = spec.toJson();
    expect(json['art'], 'custom');
    expect((json['states'] as Map).keys, ['lepas', 'narik']);
    expect(json['default_state'], 'lepas');
    final def = DeviceDef.fromJson(json);
    expect(def.isCustom, isTrue);
    expect(def.isProgrammed, isTrue);
    expect(def.designator, 'K');
    expect(def.terminals.map((t) => t.id), ['A1', 'A2', '11', '14']);
    expect(def.terminals.first.side, 'top');
    expect(def.terminals.last.side, 'bottom');
    expect(def.controls.single.live, isTrue);
    expect(jsonEncode(CustomDeviceSpec.fromJson(json).toJson()), jsonEncode(json));
  });

  test('checking a program names its states, or says what is wrong and where', () {
    expect(checkScript('keadaan: a, b\njadi b').states, ['a', 'b']);
    final bad = checkScript('keadaan: a\njika x > 1\n    jadi a');
    expect(bad.ok, isFalse);
    expect(bad.line, 2);
    expect(bad.error, contains('Sintaks'));
  });

  test('a saved device works in the circuit, travels in the project file, and is adopted by another app', () {
    final app = buildApp();
    addTearDown(app.dispose);
    app.saveCustomDevice(relaySpec());
    expect(app.customDefs.map((d) => d.id), ['custom_test_relay']);

    final mains = app.aiPlaceDevice('generic_source_ac', tag: 'G1', x: 0, y: 0);
    final relay = app.aiPlaceDevice('custom_test_relay', tag: 'K1', x: 200, y: 0);
    final lamp = app.aiPlaceDevice('abb_cl2_502r', tag: 'H1', x: 400, y: 0);
    app.aiConnect(TerminalRef(mains.id, 'L'), TerminalRef(relay.id, 'A1'));
    app.aiConnect(TerminalRef(mains.id, 'N'), TerminalRef(relay.id, 'A2'));
    app.aiConnect(TerminalRef(mains.id, 'L'), TerminalRef(relay.id, '11'));
    app.aiConnect(TerminalRef(relay.id, '14'), TerminalRef(lamp.id, 'L'));
    app.aiConnect(TerminalRef(lamp.id, 'N'), TerminalRef(mains.id, 'N'));

    app.startSimulation();
    expect(app.simStates[relay.id], 'narik', reason: '230 V is above the 180 V threshold');
    expect(app.simStates[lamp.id], 'on');
    relay.data['ambang'] = 240;
    app.advance(0.1);
    expect(app.simStates[relay.id], 'lepas', reason: 'the slider raised the threshold above 230 V');
    expect(app.simStates[lamp.id], 'off');
    app.stopSimulation();

    final file = jsonDecode(app.exportJson()) as Map<String, dynamic>;
    expect(file['schemaVersion'], 3);
    expect((file['customDevices'] as Map).keys, ['custom_test_relay']);

    final other = buildApp();
    addTearDown(other.dispose);
    expect(other.importJson(app.exportJson()), isNull);
    expect(other.project.devices.map((d) => d.tag), containsAll(['G1', 'K1', 'H1']));
    expect(other.customLibrary.keys, contains('custom_test_relay'), reason: 'opening the project adds its device to the library');
    expect(other.project.wires, hasLength(5));
  });

  test('a project without custom devices is still written as version 2, and editing a device drops wires to removed terminals', () {
    final app = buildApp();
    addTearDown(app.dispose);
    app.aiPlaceDevice('generic_source_ac', tag: 'G1', x: 0, y: 0);
    expect((jsonDecode(app.exportJson()) as Map)['schemaVersion'], 2);

    app.saveCustomDevice(relaySpec());
    final mains = app.project.devices.first;
    final relay = app.aiPlaceDevice('custom_test_relay', tag: 'K1', x: 200, y: 0);
    app.aiConnect(TerminalRef(mains.id, 'L'), TerminalRef(relay.id, '11'));
    app.aiConnect(TerminalRef(mains.id, 'L'), TerminalRef(relay.id, 'A1'));
    final edited = app.specOf('custom_test_relay')!..terminals.removeWhere((t) => t.id == '11');
    app.saveCustomDevice(edited);
    expect(app.project.wires.map((w) => w.b.terminal), ['A1']);

    app.deleteCustomDevice('custom_test_relay');
    expect(app.customLibrary, isEmpty);
    expect(app.defs.containsKey('custom_test_relay'), isTrue, reason: 'the project still places it');
    app.undo();
    expect(app.defs.containsKey('custom_test_relay'), isTrue);
  });

  test('a shared .bwdevice file goes into the library; anything else is refused', () {
    final app = buildApp();
    addTearDown(app.dispose);
    app.saveCustomDevice(relaySpec());
    final shared = app.exportCustomDevice('custom_test_relay');
    final other = buildApp();
    addTearDown(other.dispose);
    expect(other.importCustomDevice(shared), isNull);
    expect(other.defs['custom_test_relay']!.name, 'Relay uji');
    expect(other.importCustomDevice('{"id": "mcb_10a"}'), isNotNull);
    expect(other.importCustomDevice('not json'), isNotNull);
  });

  testWidgets('the maker: start from the breaker example, name it, save, place it and switch it on', (tester) async {
    tester.view.physicalSize = const Size(1500, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = buildApp()..openBuilder();
    await tester.pumpWidget(BuildWireApp(app: app));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('library-make-device')));
    await tester.pumpAndSettle();
    expect(find.text('BuildDevice'), findsOneWidget, reason: 'the maker is a page of its own');

    await tester.tap(find.byKey(const ValueKey('maker-starters')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MCB 1 kutub').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Keadaan: mati, nyala, trip'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('maker-name')), 'MCB saya');
    await tester.enterText(find.byKey(const ValueKey('maker-designator')), 'Q');

    // A mistake in the program blocks saving and says why.
    final code = find.byKey(const ValueKey('maker-code'));
    await tester.enterText(code, 'keadaan: a\njika x\n    jadi a');
    await tester.pump();
    expect(find.textContaining('Sintaks di baris 2'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('maker-save')));
    await tester.pump();
    expect(find.byKey(const ValueKey('maker-message')), findsOneWidget);
    expect(app.customLibrary, isEmpty);

    await tester.tap(find.byKey(const ValueKey('maker-starters')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MCB 1 kutub').last);
    await tester.pumpAndSettle();

    // A click on the picture adds a terminal.
    await tester.tap(find.byKey(const ValueKey('maker-preview')));
    await tester.pumpAndSettle();
    expect(find.text('Terminal (3)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline).last);
    await tester.pumpAndSettle();

    // Try it before saving: switch it on with no circuit, and its contact closes.
    await tester.tap(find.byKey(const ValueKey('maker-tab-test')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bench-start')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const ValueKey('bench-state'))).data, 'mati');
    await tester.tap(find.byKey(const ValueKey('bench-click')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const ValueKey('bench-state'))).data, 'nyala');
    expect(tester.widget<Text>(find.byKey(const ValueKey('bench-closed'))).data, '1-2');

    // Tidy every terminal onto the 2.5 mm grid.
    await tester.tap(find.byKey(const ValueKey('maker-tidy')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('maker-save')));
    await tester.pumpAndSettle();
    final id = app.customLibrary.keys.single;
    for (final t in app.defs[id]!.terminals) {
      for (final mm in [t.x * 17.5, t.y * 80]) {
        expect((mm / 2.5 - (mm / 2.5).round()).abs(), lessThan(0.02), reason: 'terminal ${t.id} sits on the grid');
      }
    }
    expect(app.defs[id]!.name, 'MCB saya');
    expect(app.defs[id]!.terminals.map((t) => t.id), ['1', '2']);
    expect(find.byKey(ValueKey('build-device-item-$id')), findsOneWidget, reason: 'the page lists it under "Device saya"');

    // A change not saved yet is asked about on the way out.
    await tester.enterText(find.byKey(const ValueKey('maker-name')), 'MCB saya 2');
    await tester.tap(find.byKey(const ValueKey('build-device-back')));
    await tester.pumpAndSettle();
    expect(find.text('Simpan perubahan?'), findsOneWidget);
    await tester.tap(find.text('Buang'));
    await tester.pumpAndSettle();
    expect(app.defs[id]!.name, 'MCB saya');
    expect(find.byKey(ValueKey('library-$id')), findsOneWidget, reason: 'the new device shows in the library');

    await tester.tap(find.byKey(ValueKey('library-$id')));
    await tester.pumpAndSettle();
    final placed = app.project.devices.single;
    expect(placed.tag, 'Q1');
    app.startSimulation();
    app.clickDevice(placed);
    expect(app.simStates[placed.id], 'nyala');
    app.stopSimulation();
    await tester.pumpAndSettle();
  });
}
