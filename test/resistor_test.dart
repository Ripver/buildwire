import 'package:buildwire/ai/ai_settings.dart';
import 'package:buildwire/app_state.dart';
import 'package:buildwire/model/project.dart';
import 'package:buildwire/sim/solver.dart';
import 'package:buildwire/ui/device_art.dart';
import 'package:buildwire/ui/panels.dart';
import 'package:flutter_test/flutter_test.dart';

import 'motor_test.dart' show Quiet, loadDefs;
import 'script_device_test.dart' show Circuit;

void main() {
  final defs = loadDefs();
  final sim = Solver(defs);

  SimResult solve(Circuit c) => sim.solve(c.project, sim.initialStates(c.project));

  /// An adjustable DC source set to [volts].
  int source(Circuit c, double volts) {
    final g = c.add('generic_source_dc_adjustable');
    c.device(g).data['voltage'] = volts;
    return g;
  }

  int resistor(Circuit c, double ohms, {double watts = 50}) {
    final r = c.add('resistor_6_6kohm');
    c.device(r).data
      ..['resistance'] = ohms
      ..['watts_rating'] = watts;
    return r;
  }

  test('10 Ω and 20 Ω in parallel on 12 V take 1.2 A and 0.6 A, and the source gives 1.8 A', () {
    final c = Circuit();
    final g = source(c, 12);
    final r1 = resistor(c, 10), r2 = resistor(c, 20);
    for (final r in [r1, r2]) {
      c.wire(g, '+', r, 'A');
      c.wire(r, 'B', g, '-');
    }
    final result = solve(c);
    expect(result.measures[r1]!.amps, closeTo(1.2, 0.01));
    expect(result.measures[r2]!.amps, closeTo(0.6, 0.01));
    expect(result.measures[g]!.amps, closeTo(1.8, 0.02));
    expect(result.measures[r1]!.watts, closeTo(14.4, 0.2), reason: 'P = V² / R');
    expect(result.states[r1], 'on');
  });

  test('a voltage divider: 1 kΩ over 3 kΩ on 24 V leaves 18 V across the lower one', () {
    final c = Circuit();
    final g = source(c, 24);
    final top = resistor(c, 1000), bottom = resistor(c, 3000);
    c.wire(g, '+', top, 'A');
    c.wire(top, 'B', bottom, 'A');
    c.wire(bottom, 'B', g, '-');
    final result = solve(c);
    expect(result.measures[bottom]!.volts, closeTo(18, 0.05));
    expect(result.measures[top]!.volts, closeTo(6, 0.05));
    expect(result.measures[top]!.amps, closeTo(0.006, 0.0001), reason: '24 V / 4 kΩ, the same through both');
  });

  test('a potentiometer divides by its wiper: at 25 % the wiper sits at 18 V of 24 V', () {
    final c = Circuit();
    final g = source(c, 24);
    final p = c.add('potenciometro_lineal_10kohm_2w');
    c.device(p).data['position'] = 25;
    c.wire(g, '+', p, 'Z1');
    c.wire(p, 'Z2', g, '-');
    final volt = c.add('oumik_m72_voltmeter');
    c.wire(p, 'Signal', volt, 'IN1');
    c.wire(p, 'Z2', volt, 'IN2');
    expect(solve(c).readings[volt]!.volts, closeTo(18, 0.05));
    c.device(p).data['position'] = 90;
    expect(solve(c).readings[volt]!.volts, closeTo(2.4, 0.05));
  });

  test('a resistor past its power rating warns, and well past it burns out', () {
    final app = AppState(defs, null, sound: Quiet(), secrets: MemorySecretStore());
    addTearDown(app.dispose);
    final g = app.aiPlaceDevice('generic_source_dc_adjustable', tag: 'G1', x: 0, y: 0);
    g.data['voltage'] = 12.0;
    final r = app.aiPlaceDevice('resistor_6_6kohm', tag: 'R1', x: 300, y: 0);
    r.data['resistance'] = 100.0; // 1.44 W in a 0.25 W resistor
    app.aiConnect(TerminalRef(g.id, '+'), TerminalRef(r.id, 'A'));
    app.aiConnect(TerminalRef(r.id, 'B'), TerminalRef(g.id, '-'));
    app.startSimulation();
    expect(app.simResult!.warnings.any((w) => w.deviceId == r.id && w.code == WarningCode.overpower), isTrue);
    for (var i = 0; i < 30; i++) {
      app.advance(0.1);
    }
    expect(app.stateOf(r), 'exploded');
    expect(app.events.any((e) => e.contains('R1') && e.contains('rating')), isTrue);
  });

  test('colour bands, preferred values and typed values', () {
    expect(ResistorPainter.bands(6600), (6, 6, 2));
    expect(ResistorPainter.bands(220), (2, 2, 1));
    expect(ResistorPainter.bands(4.7), (4, 7, -1));
    expect(ResistorPainter.bands(1e6), (1, 0, 5));
    expect(formatOhms(6600), '6.6k');
    expect(formatOhms(220), '220');
    expect(formatOhms(1500000), '1.5M');
    expect(snapToSeries(6600, 'E12'), 6800);
    expect(snapToSeries(1000, 'E12'), 1000);
    expect(snapToSeries(43, 'E12'), 47);
    expect(snapToSeries(0.3, 'power'), 0.25);
    expect(parseSiValue('4k7'), 4700);
    expect(parseSiValue('4,7 k'), 4700);
    expect(parseSiValue('1M'), 1e6);
    expect(parseSiValue('220'), 220);
    expect(parseSiValue('abc'), isNull);
  });
}
