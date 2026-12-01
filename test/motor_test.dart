import 'dart:convert';
import 'dart:io';

import 'package:buildwire/ai/ai_settings.dart';
import 'package:buildwire/app_state.dart';
import 'package:buildwire/model/device_def.dart';
import 'package:buildwire/model/project.dart';
import 'package:buildwire/sim/solver.dart';
import 'package:buildwire/sound.dart';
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

Map<String, DeviceDef> loadDefs() {
  final list = jsonDecode(File('assets/devices/index.json').readAsStringSync()) as List<dynamic>;
  return {for (final item in list) (item as Map<String, dynamic>)['id'] as String: DeviceDef.fromJson(item)};
}

void main() {
  final defs = loadDefs();

  test('the motor model: about 5 times rated current and 1.7 times rated torque at standstill, rated torque at rated slip', () {
    expect(InductionMotor.torquePu(InductionMotor.ratedSlip), closeTo(1, 1e-9));
    expect(InductionMotor.torquePu(1), inInclusiveRange(1.4, 2.2));
    // The breakdown torque, somewhere between standstill and rated speed, is the highest.
    final peak = [for (var s = 0.06; s <= 1; s += 0.01) InductionMotor.torquePu(s)].reduce((a, b) => a > b ? a : b);
    expect(peak, inInclusiveRange(2, 4));
    expect(InductionMotor.torquePu(-0.05), lessThan(0), reason: 'above synchronous speed it brakes, as a generator');
  });

  /// A 3-phase source straight to a motor in delta or star, run in the app so its shaft turns.
  (AppState, PlacedDevice) bench({bool star = false, bool missingPhase = false}) {
    final app = AppState(defs, null, sound: Quiet(), secrets: MemorySecretStore());
    final g = app.aiPlaceDevice('generic_source_ac3', tag: 'G1', x: 0, y: 0);
    final m = app.aiPlaceDevice('motor_6_terminales', tag: 'M1', x: 300, y: 0);
    m.data['power_w'] = 2200;
    app.aiConnect(TerminalRef(g.id, 'L1'), TerminalRef(m.id, 'U1'));
    app.aiConnect(TerminalRef(g.id, 'L2'), TerminalRef(m.id, 'V1'));
    if (!missingPhase) app.aiConnect(TerminalRef(g.id, 'L3'), TerminalRef(m.id, 'W1'));
    if (star) {
      app.aiConnect(TerminalRef(m.id, 'U2'), TerminalRef(m.id, 'V2'));
      app.aiConnect(TerminalRef(m.id, 'V2'), TerminalRef(m.id, 'W2'));
    } else {
      app.aiConnect(TerminalRef(m.id, 'U1'), TerminalRef(m.id, 'W2'));
      app.aiConnect(TerminalRef(m.id, 'V1'), TerminalRef(m.id, 'U2'));
      app.aiConnect(TerminalRef(m.id, 'W1'), TerminalRef(m.id, 'V2'));
    }
    return (app, m);
  }

  test('a direct-on-line start: a high inrush that falls as the motor runs up to near synchronous speed', () {
    final (app, m) = bench();
    addTearDown(app.dispose);
    app.startSimulation();
    const rated = 2200 / (1.7320508 * 400 * 0.85 * 0.85);
    final inrush = app.simResult!.measures[m.id]!.amps;
    expect(inrush, inInclusiveRange(4 * rated, 6.5 * rated), reason: 'standstill: locked-rotor current');
    expect(app.motorSpeed(m), 0);
    final speeds = <double>[];
    for (var i = 0; i < 30; i++) {
      app.advance(0.1);
      speeds.add(app.motorSpeed(m));
    }
    expect(speeds[2], greaterThan(0.05), reason: 'it accelerates');
    expect(speeds.last, inInclusiveRange(0.9, 0.97), reason: 'and settles a few percent below synchronous speed');
    final running = app.simResult!.measures[m.id]!.amps;
    expect(running, closeTo(rated, rated * 0.15), reason: 'at speed it draws about its rated current');
    expect(running, lessThan(inrush / 3));
    app.stopSimulation();
  });

  test('star draws about a third of delta at standstill, and runs slower under the same load', () {
    final (delta, md) = bench();
    final (star, ms) = bench(star: true);
    addTearDown(delta.dispose);
    addTearDown(star.dispose);
    delta.startSimulation();
    star.startSimulation();
    final ratio = star.simResult!.measures[ms.id]!.amps / delta.simResult!.measures[md.id]!.amps;
    expect(ratio, closeTo(1 / 3, 0.02));
    for (var i = 0; i < 40; i++) {
      delta.advance(0.1);
      star.advance(0.1);
    }
    expect(star.motorSpeed(ms), lessThan(delta.motorSpeed(md)));
    expect(star.motorSpeed(ms), greaterThan(0.5));
  });

  test('a motor missing a phase cannot start: it stays still and draws a large current', () {
    final (app, m) = bench(missingPhase: true);
    addTearDown(app.dispose);
    app.startSimulation();
    for (var i = 0; i < 20; i++) {
      app.advance(0.1);
    }
    expect(app.motorSpeed(m), 0);
    const rated = 2200 / (1.7320508 * 400 * 0.85 * 0.85);
    expect(app.simResult!.measures[m.id]!.amps, greaterThan(3 * rated));
    expect(app.simResult!.warnings.any((w) => w.deviceId == m.id && w.code == WarningCode.singlePhasing), isTrue);
  });

  test('swapping two phases reverses it: it brakes, stops and runs up the other way', () {
    final (app, m) = bench();
    addTearDown(app.dispose);
    app.startSimulation();
    for (var i = 0; i < 30; i++) {
      app.advance(0.1);
    }
    expect(app.motorSpeed(m), greaterThan(0.9));
    app.stopSimulation();
    final l1 = app.project.wires.firstWhere((w) => w.b.terminal == 'U1' && w.b.deviceId == m.id);
    final l2 = app.project.wires.firstWhere((w) => w.b.terminal == 'V1' && w.b.deviceId == m.id);
    app.project.wires
      ..remove(l1)
      ..remove(l2)
      ..add(Wire(id: 900, a: l1.a, b: l2.b))
      ..add(Wire(id: 901, a: l2.a, b: l1.b));
    app.startSimulation();
    for (var i = 0; i < 40; i++) {
      app.advance(0.1);
    }
    expect(app.motorSpeed(m), lessThan(-0.9));
  });
}
