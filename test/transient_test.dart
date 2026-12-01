import 'dart:math' as math;

import 'package:buildwire/ai/ai_settings.dart';
import 'package:buildwire/app_state.dart';
import 'package:buildwire/model/project.dart';
import 'package:flutter_test/flutter_test.dart';

import 'motor_test.dart' show Quiet, loadDefs;

void main() {
  final defs = loadDefs();

  /// A 12 V supply, a switch, 1 kΩ and a 1000 µF capacitor in series: τ = 1 s.
  (AppState, PlacedDevice, PlacedDevice) rc() {
    final app = AppState(defs, null, sound: Quiet(), secrets: MemorySecretStore());
    final g = app.aiPlaceDevice('generic_source_dc_adjustable', tag: 'G1', x: 0, y: 0);
    g.data['voltage'] = 12.0;
    final r = app.aiPlaceDevice('resistor_6_6kohm', tag: 'R1', x: 300, y: 0);
    r.data['resistance'] = 1000.0;
    final c = app.aiPlaceDevice('capacitor_electrolytic', tag: 'C1', x: 600, y: 0);
    c.data['capacitance_uf'] = 1000.0;
    app.aiConnect(TerminalRef(g.id, '+'), TerminalRef(r.id, 'A'));
    app.aiConnect(TerminalRef(r.id, 'B'), TerminalRef(c.id, '+'));
    app.aiConnect(TerminalRef(c.id, '-'), TerminalRef(g.id, '-'));
    return (app, c, g);
  }

  test('a capacitor charges through a resistor: 63 % after one time constant, nearly full after five', () {
    final (app, c, _) = rc();
    addTearDown(app.dispose);
    app.startSimulation();
    expect(app.simResult!.measures[c.id]!.volts, lessThan(0.5), reason: 'it starts empty');
    expect(app.simResult!.measures[c.id]!.amps, closeTo(0.012, 0.001), reason: 'and at first passes 12 V / 1 kΩ');
    for (var i = 0; i < 10; i++) {
      app.advance(0.1);
    }
    expect(app.simResult!.measures[c.id]!.volts, closeTo(12 * (1 - math.exp(-1)), 0.4));
    for (var i = 0; i < 40; i++) {
      app.advance(0.1);
    }
    expect(app.simResult!.measures[c.id]!.volts, closeTo(12, 0.15));
    expect(app.simResult!.measures[c.id]!.amps, lessThan(0.0002), reason: 'charged, it passes no DC');
    expect(app.stateOf(c), 'charged');
  });

  test('a charged capacitor discharges through the resistor when the supply is taken away', () {
    final (app, c, g) = rc();
    addTearDown(app.dispose);
    app.startSimulation();
    for (var i = 0; i < 60; i++) {
      app.advance(0.1);
    }
    expect(app.simResult!.measures[c.id]!.volts, closeTo(12, 0.1));
    // The supply goes to 0 V: it shorts the chain, and the capacitor empties through the resistor.
    app.setControl(g, 'voltage', 0);
    for (var i = 0; i < 10; i++) {
      app.advance(0.1);
    }
    expect(app.simResult!.measures[c.id]!.volts, closeTo(12 * math.exp(-1), 0.4));
  });

  test('an electrolytic capacitor fails above its voltage rating, and when charged the wrong way round', () {
    final (app, c, g) = rc();
    addTearDown(app.dispose);
    c.data['voltage_rating'] = 6.3;
    app.startSimulation();
    for (var i = 0; i < 80 && app.stateOf(c) != 'exploded'; i++) {
      app.advance(0.1);
    }
    expect(app.stateOf(c), 'exploded');
    app.stopSimulation();

    final (back, c2, g2) = rc();
    addTearDown(back.dispose);
    // Swap the capacitor's leads: '+' to the supply's negative side.
    back.project.wires.removeWhere((w) => w.a.deviceId == c2.id || w.b.deviceId == c2.id);
    final r = back.project.devices.firstWhere((d) => d.tag == 'R1');
    back.aiConnect(TerminalRef(r.id, 'B'), TerminalRef(c2.id, '-'));
    back.aiConnect(TerminalRef(c2.id, '+'), TerminalRef(g2.id, '-'));
    back.startSimulation();
    for (var i = 0; i < 80 && back.stateOf(c2) != 'exploded'; i++) {
      back.advance(0.1);
    }
    expect(back.stateOf(c2), 'exploded');
    expect(g.id, isNot(-1));
  });

  test('an inductor lets DC through after a delay: L/R sets how fast the current builds', () {
    final app = AppState(defs, null, sound: Quiet(), secrets: MemorySecretStore());
    addTearDown(app.dispose);
    final g = app.aiPlaceDevice('generic_source_dc_adjustable', tag: 'G1', x: 0, y: 0);
    g.data['voltage'] = 10.0;
    final l = app.aiPlaceDevice('inductor_choke', tag: 'L1', x: 300, y: 0);
    l.data['inductance_mh'] = 10000.0; // 10 H
    l.data['winding_ohms'] = 10.0; // τ = L / R = 1 s, final current 1 A
    app.aiConnect(TerminalRef(g.id, '+'), TerminalRef(l.id, '1'));
    app.aiConnect(TerminalRef(l.id, '2'), TerminalRef(g.id, '-'));
    app.startSimulation();
    expect(app.simResult!.measures[l.id]!.amps, lessThan(0.05));
    for (var i = 0; i < 10; i++) {
      app.advance(0.1);
    }
    expect(app.simResult!.measures[l.id]!.amps, closeTo(1 - math.exp(-1), 0.05));
    for (var i = 0; i < 50; i++) {
      app.advance(0.1);
    }
    expect(app.simResult!.measures[l.id]!.amps, closeTo(1, 0.02));
  });
}
