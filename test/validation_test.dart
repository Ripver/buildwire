// Validation: each case is worked by hand in its comment, and the solver and the installation study must agree.
//
// Constants used by the hand calculations:
//   copper resistivity ρ = 0.0175 Ω mm²/m; mains source impedance Zs = 0.02 + j0.04 Ω; contact resistance 1 mΩ;
//   the source's neutral bonded to earth through 1 mΩ.
import 'dart:math' as math;

import 'package:buildwire/model/project.dart';
import 'package:buildwire/sim/analysis.dart';
import 'package:buildwire/sim/protection.dart';
import 'package:buildwire/sim/solver.dart';
import 'package:flutter_test/flutter_test.dart';

import 'motor_test.dart' show loadDefs;
import 'script_device_test.dart' show Circuit;

const rho = 0.0175;

void main() {
  final defs = loadDefs();
  final sim = Solver(defs);

  /// Mains, a C16 breaker, then [length] metres of [gauge] mm² out and back to a heater of [watts].
  (Circuit, int, int, int) feeder({double length = 50, double gauge = 2.5, double watts = 2000, String breaker = 'schneider_acti9_ic60n_1p_c16'}) {
    final c = Circuit();
    final g = c.add('generic_source_ac');
    final q = c.add(breaker);
    final h = c.add('abb_cl2_502r');
    c.device(h).data['power_w'] = watts;
    c.wire(g, 'L', q, '1');
    c.project.wires.last.lengthM = 0.5;
    c.wire(q, '2', h, 'L');
    c.project.wires.last
      ..lengthM = length
      ..gauge = gauge;
    c.wire(h, 'N', g, 'N');
    c.project.wires.last
      ..lengthM = length
      ..gauge = gauge;
    return (c, g, q, h);
  }

  Map<int, String> closed(Circuit c, int q) => {...sim.initialStates(c.project), q: 'on'};

  test('voltage drop: 2 kW over 2 x 50 m of 2.5 mm² copper', () {
    // R heater = 230² / 2000 = 26.45 Ω. R cable = 0.0175 x 50 / 2.5 = 0.35 Ω each way, 0.70 Ω in all.
    // Feed cable 0.5 m of 1.5 mm²: 0.0175 x 0.5 / 1.5 = 0.00583 Ω; contact 0.001 Ω; neutral 0 (the heater's N
    // runs straight back to the source's N, which is the return); Zs = 0.02 + j0.04 Ω.
    // Loop: R = 26.45 + 0.70 + 0.00583 + 0.001 + 0.02 = 27.1768 Ω, X = 0.04 Ω.
    // I = 230 / 27.17683 = 8.4631 A. Heater voltage = 8.4631 x 26.45 = 223.85 V; drop 6.15 V = 2.67 %.
    final (c, _, q, h) = feeder();
    final result = sim.solve(c.project, closed(c, q));
    expect(result.measures[h]!.amps, closeTo(8.4631, 0.002));
    expect(result.measures[h]!.volts, closeTo(223.86, 0.1));
    final report = analyzeInstallation(sim, c.project, closed(c, q));
    final load = report.loads.single;
    expect(load.dropPercent, closeTo(2.67, 0.05));
    expect(load.ok, isTrue, reason: 'below 5 % for a heater');
    final cable = report.cables.firstWhere((x) => x.lengthM > 10);
    expect(cable.dropV, closeTo(8.4631 * 0.35, 0.01));
  });

  test('short circuit at the end of 50 m of 2.5 mm²: about 615 A, enough for a C16 to trip magnetically', () {
    // Fault from the heater's line terminal to earth, back through the source's neutral-earth bond:
    // R = 0.02 + 0.00583 (feed) + 0.001 (contact) + 0.35 + 0.001 (fault) + 0.001 (bond) = 0.37883 Ω, X = 0.04 Ω.
    // |Z| = √(0.37883² + 0.04²) = 0.38094 Ω. Ik = 230 / 0.38094 = 603.8 A. C16 surely trips by 10 In = 160 A.
    final (c, _, q, _) = feeder();
    final report = analyzeInstallation(sim, c.project, closed(c, q));
    final breaker = report.protection.single;
    expect(breaker.ikMin, closeTo(603.8, 1));
    expect(breaker.disconnectionOk, isTrue);
    // At the breaker itself: R = 0.02 + 0.00583 + 0.001 + 0.001 + 0.001 = 0.02883 Ω, X = 0.04 Ω, |Z| = 0.04931 Ω.
    // Ik = 230 / 0.04931 = 4665 A, within the 6 kA breaking capacity assumed for an MCB.
    expect(breaker.ikMax, closeTo(4665, 15));
    expect(breaker.breakingOk, isTrue);
  });

  test('a circuit too long for its breaker: 200 m of 1.5 mm² leaves too little fault current for the magnetic release', () {
    // R cable = 0.0175 x 200 / 1.5 = 2.3333 Ω one way. Loop R = 0.02883 + 2.3333 = 2.3622 Ω, X = 0.04 Ω.
    // Ik = 230 / 2.3625 = 97.4 A < 160 A (10 In): disconnection within 0.4 s is not ensured; it would take the
    // thermal release. With a B16 (5 In = 80 A) it would be.
    final (c, _, q, _) = feeder(length: 200, gauge: 1.5, watts: 500);
    final report = analyzeInstallation(sim, c.project, closed(c, q));
    final breaker = report.protection.single;
    expect(breaker.ikMin, closeTo(97.4, 0.5));
    expect(breaker.disconnectionOk, isFalse);
    expect(breaker.slowTrip, greaterThan(1));
    c.device(q).data['curve'] = 'B';
    expect(analyzeInstallation(sim, c.project, closed(c, q)).protection.single.disconnectionOk, isTrue);
  });

  test('Ib ≤ In ≤ Iz: a 20 A breaker on 1.5 mm² (Iz 17.5 A) does not protect its cable', () {
    final (c, _, q, _) = feeder(length: 10, gauge: 1.5);
    c.device(q).data['rated_current_a'] = 20.0;
    final row = analyzeInstallation(sim, c.project, closed(c, q)).protection.single;
    expect(row.iz, 17.5);
    expect(row.coordinationOk, isFalse);
    c.project.wires.where((w) => (w.lengthM ?? 0) > 5).forEach((w) => w.gauge = 2.5);
    expect(analyzeInstallation(sim, c.project, closed(c, q)).protection.single.coordinationOk, isTrue, reason: '2.5 mm²: Iz 24 A');
  });

  test('a cable carrying more than its capacity is flagged with a size that would do', () {
    // 5 kW at 230 V: about 21.7 A on 1.5 mm² (17.5 A). 4 mm² (32 A) would do; 2.5 mm² (24 A) too.
    final (c, _, q, _) = feeder(length: 5, gauge: 1.5, watts: 5000, breaker: 'schneider_ic60n_1p_c10');
    c.device(q).data['rated_current_a'] = 32.0;
    final report = analyzeInstallation(sim, c.project, closed(c, q));
    final cable = report.cables.firstWhere((x) => x.gauge == 1.5);
    expect(cable.ok, isFalse);
    expect(cableFor(cable.amps), 2.5);
  });

  test('selectivity: a C16 under a C125 is selective only up to the C125\'s magnetic threshold, 625 A', () {
    // C125: instantaneous band 5-10 In = 625-1250 A. C16: 80-160 A. A fault right after the C16 is about 4.8 kA,
    // above 625 A, so both may trip: selective only up to 625 A (current discrimination).
    final c = Circuit();
    final g = c.add('generic_source_ac3');
    final main = c.add('schneider_c120n_3p_c125');
    final branch = c.add('schneider_acti9_ic60n_1p_c16');
    final h = c.add('abb_cl2_502r');
    c.wire(g, 'L1', main, '1');
    c.wire(main, '2', branch, '1');
    c.wire(branch, '2', h, 'L');
    c.wire(h, 'N', g, 'N');
    final report = analyzeInstallation(sim, c.project, {...sim.initialStates(c.project), main: 'on', branch: 'on'});
    final pair = report.selectivity.single;
    expect(pair.upstream, c.device(main).tag);
    expect(pair.downstream, c.device(branch).tag);
    expect(pair.verdict, 'parsial');
    expect(pair.limitA, closeTo(625, 0.01));
  });

  test('a running 2.2 kW motor draws its rated current, about 4.4 A, at a power factor near 0.85', () {
    // I = P / (√3 x 400 x η x cos φ) = 2200 / (1.732 x 400 x 0.85 x 0.85) = 4.39 A, taken as η = cos φ = 0.85.
    final c = Circuit();
    final g = c.add('generic_source_ac3');
    final m = c.add('motor_6_terminales');
    c.device(m).data['power_w'] = 2200;
    for (final (s, t) in const [('L1', 'U1'), ('L2', 'V1'), ('L3', 'W1')]) {
      c.wire(g, s, m, t);
    }
    c.wire(m, 'U1', m, 'W2');
    c.wire(m, 'V1', m, 'U2');
    c.wire(m, 'W1', m, 'V2');
    final result = sim.solve(c.project, sim.initialStates(c.project));
    expect(result.measures[m]!.amps, closeTo(2200 / (math.sqrt(3) * 400 * 0.85 * 0.85), 0.25));
    final source = analyzeInstallation(sim, c.project, sim.initialStates(c.project)).sources.single;
    expect(source.pf, inInclusiveRange(0.78, 0.92));
    expect(source.p, inInclusiveRange(2200 / 0.95, 2200 / 0.75), reason: 'input power: shaft power over efficiency');
  });

  test('power: a 2 kW heater and a 1 kW heater on one source add to the power the source gives', () {
    final c = Circuit();
    final g = c.add('generic_source_ac');
    final a = c.add('abb_cl2_502r'), b = c.add('abb_cl2_502r');
    c.device(a).data['power_w'] = 2000;
    c.device(b).data['power_w'] = 1000;
    for (final h in [a, b]) {
      c.wire(g, 'L', h, 'L');
      c.wire(h, 'N', g, 'N');
    }
    final report = analyzeInstallation(sim, c.project, sim.initialStates(c.project));
    final total = report.loads.fold(0.0, (sum, l) => sum + l.watts);
    expect(report.sources.single.p, closeTo(total, total * 0.002), reason: 'what the source gives is what the loads take, plus copper loss');
    expect(report.sources.single.pf, closeTo(1, 0.001), reason: 'heaters are resistive');
    expect(total, closeTo(3000, 30));
  });

  test('the trip curves meet the standards at their defining points (summary)', () {
    final c16 = tripCurveOf(PlacedDevice(id: 1, defId: 'schneider_acti9_ic60n_1p_c16', tag: 'Q1', x: 0, y: 0), defs['schneider_acti9_ic60n_1p_c16']!)!;
    expect(c16.tripTime(1.13 * 16), isNull, reason: 'IEC 60898-1: 1.13 In, no trip within 1 h');
    expect(c16.tripTime(1.45 * 16), lessThan(3600), reason: '1.45 In, trip within 1 h');
    expect(c16.tripTime(2.55 * 16), inInclusiveRange(1, 60), reason: '2.55 In, 1-60 s');
    expect(c16.tripTime(5 * 16), greaterThan(0.1), reason: 'C: no instantaneous trip at 5 In');
    expect(c16.tripTime(10 * 16), lessThanOrEqualTo(0.1), reason: 'C: instantaneous by 10 In');
  });
}
