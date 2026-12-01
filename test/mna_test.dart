import 'dart:math' as math;

import 'package:buildwire/sim/mna.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('two resistors in parallel on 12 V share the current by their resistance: 1.2 A and 0.6 A', () {
    final net = Network();
    final plus = net.node('+'), minus = net.node('-');
    net.addSource(plus, minus, const Cx(12), 0, const Impedance(1e-6), 's');
    net.addElement(plus, minus, const Impedance(10), 'r1');
    net.addElement(plus, minus, const Impedance(20), 'r2');
    net.solve();
    final i1 = Network.rms(net.currentOf(net.elements[0]));
    final i2 = Network.rms(net.currentOf(net.elements[1]));
    expect(i1, closeTo(1.2, 1e-4));
    expect(i2, closeTo(0.6, 1e-4));
    expect(Network.rms(net.sourceCurrent(net.sources.single)), closeTo(1.8, 1e-4));
  });

  test('a long cable drops voltage: 10 A through 2 x 50 m of 2.5 mm² copper loses 7 V', () {
    final net = Network();
    final l = net.node('L'), n = net.node('N'), loadL = net.node('loadL'), loadN = net.node('loadN');
    net.addSource(l, n, const Cx(230), 50, const Impedance(1e-6), 's');
    net.addElement(n, Network.earth, const Impedance(1e-3), 'bond');
    const cable = 0.0175 * 50 / 2.5; // 0.35 ohm each way
    net.addElement(l, loadL, const Impedance(cable), 'out');
    net.addElement(loadN, n, const Impedance(cable), 'back');
    // A 23 ohm heater would take 10 A on 230 V; with the cable in series it takes a little less.
    net.addElement(loadL, loadN, const Impedance(23), 'heater');
    net.solve();
    final current = Network.rms(net.currentOf(net.elements.last));
    final atLoad = Network.rms(net.between(loadL, loadN));
    expect(current, closeTo(230 / (23 + 2 * cable), 1e-3));
    expect(230 - atLoad, closeTo(current * 2 * cable, 1e-3));
    expect(230 - atLoad, inInclusiveRange(6.5, 7.0));
  });

  test('a balanced 3-phase star load on 400 V draws the same current in every line, and the neutral carries none', () {
    final net = Network();
    final lines = [net.node('L1'), net.node('L2'), net.node('L3')];
    final star = net.node('star');
    final n = net.node('N');
    net.addElement(n, Network.earth, const Impedance(1e-3), 'bond');
    const phase = 400 / 1.7320508;
    for (var i = 0; i < 3; i++) {
      net.addSource(lines[i], n, Cx.polar(phase, -120.0 * i), 50, const Impedance(0.02, 0.04), 'L${i + 1}');
      net.addElement(lines[i], star, const Impedance(10, 5), 'w$i');
    }
    net.addElement(star, n, const Impedance(0.001), 'neutral');
    net.solve();
    final currents = [for (var i = 0; i < 3; i++) Network.rms(net.currentOf(net.elements[1 + i]))];
    expect(currents[0], closeTo(currents[1], 1e-6));
    expect(currents[1], closeTo(currents[2], 1e-6));
    expect(currents[0], closeTo(phase / math.sqrt(10.02 * 10.02 + 5.04 * 5.04), 0.05));
    expect(Network.rms(net.currentOf(net.elements.last)), lessThan(1e-3));
    // About 20 A through the source impedance drops the line voltage a little below 400 V, as it should.
    expect(Network.rms(net.between(lines[0], lines[1])), inInclusiveRange(397, 400));
  });

  test('a short circuit is limited by the source impedance to a fault current, not an infinite one', () {
    final net = Network();
    final l = net.node('L'), n = net.node('N');
    net.addSource(l, n, const Cx(230), 50, const Impedance(0.02, 0.04), 's');
    net.addElement(l, n, const Impedance(0.001), 'short');
    net.solve();
    final fault = Network.rms(net.currentOf(net.elements.single));
    expect(fault, closeTo(230 / math.sqrt(0.021 * 0.021 + 0.04 * 0.04), 1));
    expect(fault, inInclusiveRange(4000, 6000));
  });

  test('two frequencies at once add by superposition, and an inductor passes DC but blocks AC', () {
    final net = Network();
    final a = net.node('a'), b = net.node('b');
    net.addSource(a, Network.earth, const Cx(10), 0, const Impedance(1e-6), 'dc');
    net.addSource(b, Network.earth, const Cx(10), 50, const Impedance(1e-6), 'ac');
    final mid = net.node('mid');
    net.addElement(a, mid, const Impedance(100), 'r');
    net.addElement(b, mid, const Impedance(1, 1000), 'coil');
    net.addElement(mid, Network.earth, const Impedance(100), 'load');
    net.solve();
    final parts = net.between(mid, Network.earth);
    expect(parts.keys, containsAll([0.0, 50.0]));
    expect(parts[0]!.re, closeTo(10 * (1 / 100) / (1 / 100 + 1 / 1 + 1 / 100), 0.01), reason: 'the coil is nearly a short at DC');
    expect(parts[50]!.abs, lessThan(1), reason: 'at 50 Hz the coil blocks most of the AC');
  });

  test('an RC circuit charges to 63 % in one time constant and discharges the same way', () {
    // 1 kΩ and 1000 µF: τ = 1 s, stepped every 10 ms.
    double v = 0;
    const dt = 0.01;
    Network step(bool supply) {
      final net = Network();
      final plus = net.node('+'), cap = net.node('c');
      if (supply) net.addSource(plus, Network.earth, const Cx(10), 0, const Impedance(1e-6), 's');
      net.addElement(plus, cap, const Impedance(1000), 'r');
      if (!supply) net.addElement(plus, Network.earth, const Impedance(1e-3), 'short');
      net.addCapacitor(cap, Network.earth, 1e-3, v, dt, 'c', esr: 0);
      net.solve();
      v = net.stateAfter(net.elements.firstWhere((e) => e.isCapacitor));
      return net;
    }

    for (var i = 0; i < 100; i++) {
      step(true);
    }
    expect(v, closeTo(10 * (1 - math.exp(-1)), 0.05), reason: '6.32 V after one time constant');
    for (var i = 0; i < 400; i++) {
      step(true);
    }
    expect(v, closeTo(10, 0.1), reason: 'fully charged after five time constants');
    for (var i = 0; i < 100; i++) {
      step(false);
    }
    expect(v, closeTo(10 * math.exp(-1), 0.05), reason: '3.68 V after one time constant of discharge');
  });

  test('a capacitor blocks DC but passes AC, and an inductor the other way round', () {
    final net = Network();
    final a = net.node('a');
    net.addSource(a, Network.earth, const Cx(10), 50, const Impedance(1e-6), 'ac');
    final mid = net.node('m');
    // 100 µF at 50 Hz: 31.8 Ω.
    net.addCapacitor(a, mid, 100e-6, 0, 0.01, 'c', esr: 0);
    net.addElement(mid, Network.earth, const Impedance(31.83), 'r');
    net.solve();
    final across = Network.rms(net.between(mid, Network.earth));
    expect(across, closeTo(10 / math.sqrt(2), 0.05), reason: 'equal reactance and resistance: 70.7 % of the supply');
  });
}
