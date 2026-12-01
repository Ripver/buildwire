import 'package:buildwire/ai/ai_settings.dart';
import 'package:buildwire/app_state.dart';
import 'package:buildwire/model/project.dart';
import 'package:buildwire/sim/protection.dart';
import 'package:buildwire/sim/solver.dart';
import 'package:flutter_test/flutter_test.dart';

import 'motor_test.dart' show Quiet, loadDefs;
import 'script_device_test.dart' show Circuit;

void main() {
  final defs = loadDefs();
  final sim = Solver(defs);

  TripCurve curveOf(String id, [Map<String, dynamic> data = const {}]) =>
      tripCurveOf(PlacedDevice(id: 1, defId: id, tag: 'Q1', x: 0, y: 0, data: Map.of(data)), defs[id]!)!;

  group('IEC 60898-1 MCB, C16', () {
    final c16 = curveOf('schneider_acti9_ic60n_1p_c16');

    test('reads In and the curve from the product', () {
      expect(c16.ir, 16);
      expect(c16.label, 'MCB kurva C');
      expect(c16.standard, 'IEC 60898-1');
    });

    test('1.13 In: never trips (conventional non-tripping current)', () {
      expect(c16.tripTime(1.13 * 16), isNull);
      expect(c16.band(1.13 * 16), isNull, reason: 'not even the fastest device the standard allows trips here');
    });

    test('1.45 In: trips within an hour (conventional tripping current)', () {
      expect(c16.tripTime(1.45 * 16), lessThan(3600));
      expect(c16.band(1.45 * 16)!.$2, lessThan(3600), reason: 'even the slowest allowed device');
    });

    test('2.55 In: trips between 1 and 60 s', () {
      expect(c16.tripTime(2.55 * 16), inInclusiveRange(1, 60));
    });

    test('curve C: no instantaneous trip at 5 In, an instantaneous trip by 10 In', () {
      expect(c16.instMin! * 16, 80);
      expect(c16.instMax! * 16, 160);
      expect(c16.tripTime(4.9 * 16), greaterThan(1), reason: 'thermal only below the band');
      expect(c16.tripTime(10 * 16), 0.01);
    });

    test('curves B and D move the magnetic band, and the placed device can choose its letter', () {
      expect(curveOf('schneider_acti9_ic60n_1p_c16', {'curve': 'B'}).instantAmps, 4 * 16);
      expect(curveOf('schneider_acti9_ic60n_1p_c16', {'curve': 'D'}).instantAmps, 15 * 16);
    });
  });

  test('IEC 60947-4-1 class 10 overload relay: no trip at 1.05 Ir, trips at 1.2 Ir within 2 h, at 7.2 Ir in 2-10 s', () {
    final tor = curveOf('abb_tf42', {'rated_current_a': 10.0});
    expect(tor.tripTime(10.5), isNull);
    expect(tor.tripTime(12), lessThan(7200));
    expect(tor.tripTime(72), inInclusiveRange(2, 10));
    expect(tor.instantAmps, isNull, reason: 'an overload relay has no magnetic release');
  });

  test('IEC 60947-2 MCCB: the magnetic threshold comes from its trip unit, Ir from its dial', () {
    final mccb = curveOf('abb_tmax_t2s160_tmd125_1250', {'ir_ratio': 0.8});
    expect(mccb.ir, 100);
    expect(mccb.instantAmps, 1250);
    expect(mccb.tripTime(105), isNull, reason: '1.05 Ir');
    expect(mccb.tripTime(130), lessThan(7200), reason: '1.3 Ir');
  });

  test('a short circuit trips the breaker by its magnetic release, with the fault current it carried', () {
    final c = Circuit();
    final g = c.add('generic_source_ac');
    final q = c.add('schneider_acti9_ic60n_1p_c16');
    c.wire(g, 'L', q, '1');
    c.wire(q, '2', g, 'N');
    final result = sim.solve(c.project, {...sim.initialStates(c.project), q: 'on'});
    expect(result.states[q], 'tripped');
    expect(result.fault, SimFault.shortCircuitTripped);
    expect(result.instantTrips[q]!.$2, 'magnetik');
    expect(result.faultAmps[q], greaterThan(1000), reason: 'a bolted fault next to the supply: kiloamperes');
  });

  test('of a main breaker and a branch breaker, a fault on the branch opens the branch one (the lower threshold)', () {
    final c = Circuit();
    final g = c.add('generic_source_ac3');
    final main = c.add('schneider_c120n_3p_c125');
    final branch = c.add('schneider_acti9_ic60n_1p_c16');
    c.wire(g, 'L1', main, '1');
    c.wire(main, '2', branch, '1');
    c.wire(branch, '2', g, 'N');
    final result = sim.solve(c.project, {...sim.initialStates(c.project), main: 'on', branch: 'on'});
    expect(result.states[branch], 'tripped');
    expect(result.states[main], 'on');
  });

  /// A 3-phase source feeding a 7.5 kW motor in delta through a 3-pole breaker of the given curve.
  (AppState, PlacedDevice) motorOn(String curve) {
    final app = AppState(defs, null, sound: Quiet(), secrets: MemorySecretStore());
    final g = app.aiPlaceDevice('generic_source_ac3', tag: 'G1', x: 0, y: 0);
    final q = app.aiPlaceDevice('schneider_acti9_ic60n_3p_c16', tag: 'Q1', x: 200, y: 0);
    q.data['curve'] = curve;
    final m = app.aiPlaceDevice('motor_6_terminales', tag: 'M1', x: 400, y: 0);
    m.data['power_w'] = 7500;
    for (final (i, (s, t)) in const [('L1', 'U1'), ('L2', 'V1'), ('L3', 'W1')].indexed) {
      app.aiConnect(TerminalRef(g.id, s), TerminalRef(q.id, '${2 * i + 1}'));
      app.aiConnect(TerminalRef(q.id, '${2 * i + 2}'), TerminalRef(m.id, t));
    }
    app.aiConnect(TerminalRef(m.id, 'U1'), TerminalRef(m.id, 'W2'));
    app.aiConnect(TerminalRef(m.id, 'V1'), TerminalRef(m.id, 'U2'));
    app.aiConnect(TerminalRef(m.id, 'W1'), TerminalRef(m.id, 'V2'));
    app.startSimulation();
    return (app, q);
  }

  test('a 7.5 kW motor start (about 75 A inrush, 15 A running) trips a B16 at once, but not a C16 or D16', () {
    for (final (curve, trips) in const [('B', true), ('C', false), ('D', false)]) {
      final (app, q) = motorOn(curve);
      app.clickDevice(q);
      expect(app.stateOf(q), trips ? 'tripped' : 'on', reason: 'curve $curve');
      if (trips) expect(app.status, contains('magnetik'));
      app.dispose();
    }
  });

  test('a fault from line to earth beyond an RCD trips it on the leakage, not a breaker', () {
    final c = Circuit();
    final g = c.add('generic_source_ac3');
    final rcd = c.add('id_2p_25a_30ma');
    final lamp = c.add('abb_cl2_502r');
    c.wire(g, 'L1', rcd, '1');
    c.wire(g, 'N', rcd, 'N1');
    c.wire(rcd, '2', lamp, 'L');
    c.wire(lamp, 'N', rcd, 'N2');
    var result = sim.solve(c.project, {...sim.initialStates(c.project), rcd: 'on'});
    expect(result.states[rcd], 'on');
    expect(result.residualAmps[rcd], lessThan(0.001), reason: 'a healthy circuit returns all its current');
    // A leak to earth through a person-like 2 kΩ: about 115 mA, well over 30 mA.
    final leak = c.add('resistor_6_6kohm');
    c.device(leak).data['resistance'] = 2000.0;
    c.device(leak).data['watts_rating'] = 50.0;
    c.wire(rcd, '2', leak, 'A');
    c.wire(leak, 'B', g, 'PE');
    result = sim.solve(c.project, {...sim.initialStates(c.project), rcd: 'on'});
    expect(result.states[rcd], 'tripped');
    expect(result.instantTrips[rcd]!.$2, 'bocor');
    expect(result.instantTrips[rcd]!.$1, closeTo(0.115, 0.01));
  });

  test('an RCD does not trip on a plain overload or a line-to-neutral short: that is a breaker\'s job', () {
    final c = Circuit();
    final g = c.add('generic_source_ac');
    final rcd = c.add('id_2p_25a_30ma');
    c.wire(g, 'L', rcd, '1');
    c.wire(g, 'N', rcd, 'N1');
    c.wire(rcd, '2', rcd, 'N2');
    final result = sim.solve(c.project, {...sim.initialStates(c.project), rcd: 'on'});
    expect(result.instantTrips[rcd], isNull);
  });
}
