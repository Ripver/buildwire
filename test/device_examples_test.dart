import 'package:buildwire/model/custom_device.dart';
import 'package:buildwire/model/device_def.dart';
import 'package:buildwire/model/device_examples.dart';
import 'package:buildwire/model/project.dart';
import 'package:buildwire/sim/solver.dart';
import 'package:flutter_test/flutter_test.dart';

import 'script_device_test.dart' show Circuit, Sim, loadDefs;

void main() {
  final catalog = loadDefs();

  DeviceExample example(String label) => kDeviceExamples.firstWhere((e) => e.label == label);

  /// The catalogue plus one example as a device type, and its id.
  (Map<String, DeviceDef>, String) withExample(String label) {
    final id = 'custom_${label.hashCode.abs()}';
    return ({...catalog, id: DeviceDef.fromJson(example(label).toSpec(id: id).toJson())}, id);
  }

  void run(Sim sim, double seconds) {
    for (var t = 0.0; t < seconds - 1e-9; t += 0.1) {
      sim.tick();
    }
  }

  test('every example is a valid device: its program reads, and it only uses terminals it has', () {
    for (final e in kDeviceExamples) {
      final spec = e.toSpec();
      final check = checkScript(spec.script);
      expect(check.ok, isTrue, reason: '${e.label}: ${check.error}');
      final ids = {for (final t in spec.terminals) t.id};
      // Comments mention words like "tegangan nominal"; only the code counts.
      final code = spec.script.split('\n').map((l) => l.split('#').first).join('\n');
      expect(ids.length, spec.terminals.length, reason: '${e.label}: terminal names repeat');
      // Every terminal named in a reading, a connection or an output exists.
      final used = RegExp(r'(?:arus|tegangan|masukan|sambung)\s+"?([A-Za-z0-9+]+)"?(?:\s*(?:-|ke)\s*"?([A-Za-z0-9+]+)"?)?');
      for (final m in used.allMatches(code)) {
        for (final g in [m.group(1), m.group(2)]) {
          if (g != null) expect(ids, contains(g), reason: '${e.label} uses terminal $g');
        }
      }
      for (final m in RegExp(r'^\s*keluarkan .* di ((?:[A-Za-z0-9"+\-]+ ?)+)$', multiLine: true).allMatches(code)) {
        for (final t in m.group(1)!.trim().split(' ')) {
          expect(ids, contains(t.replaceAll('"', '')), reason: '${e.label} outputs on $t');
        }
      }
    }
  });

  test('contactor: a 230 V coil pulls in, the main contacts light a lamp, and the auxiliary NC opens', () {
    final (defs, id) = withExample('Kontaktor 3 kutub');
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final km = c.add(id);
    final lamp = c.add('abb_cl2_502r');
    final nc = c.add('abb_cl2_502g');
    c.wire(mains, 'L', km, '1');
    c.wire(km, '2', lamp, 'L');
    c.wire(lamp, 'N', mains, 'N');
    c.wire(mains, 'L', km, '21');
    c.wire(km, '22', nc, 'L');
    c.wire(nc, 'N', mains, 'N');
    final sim = Sim(defs, c);
    sim.tick();
    expect(sim.states[km], 'lepas');
    expect(sim.states[lamp], 'off');
    expect(sim.states[nc], 'on');
    c.wire(mains, 'L', km, 'A1');
    c.wire(mains, 'N', km, 'A2');
    run(sim, 0.3);
    expect(sim.states[km], 'narik');
    expect(sim.states[lamp], 'on');
    expect(sim.states[nc], 'off');
  });

  test('on-delay timer: 15-18 closes after the set time, and its screen counts down', () {
    final (defs, id) = withExample('Timer tunda nyala');
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final kt = c.add(id);
    final lamp = c.add('abb_cl2_502r');
    c.wire(mains, 'L', kt, 'A1');
    c.wire(mains, 'N', kt, 'A2');
    c.wire(mains, 'L', kt, '15');
    c.wire(kt, '18', lamp, 'L');
    c.wire(lamp, 'N', mains, 'N');
    c.device(kt).data['waktu'] = 2;
    final sim = Sim(defs, c);
    run(sim, 1);
    expect(sim.states[kt], 'menghitung');
    expect(sim.states[lamp], 'off');
    expect(sim.runtime.frames[kt]!.screens[1], endsWith('s'));
    run(sim, 1.5);
    expect(sim.states[kt], 'habis');
    expect(sim.states[lamp], 'on');
  });

  test('float switch: the pump runs through NC while the tank is low, and stops at the top with hysteresis', () {
    final (defs, id) = withExample('Float switch (pelampung)');
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final ls = c.add(id);
    final pump = c.add('abb_cl2_502r');
    c.wire(mains, 'L', ls, 'COM');
    c.wire(ls, 'NC', pump, 'L');
    c.wire(pump, 'N', mains, 'N');
    c.device(ls).data['level'] = 20;
    final sim = Sim(defs, c);
    sim.tick();
    expect(sim.states[pump], 'on');
    c.device(ls).data['level'] = 60;
    sim.tick();
    expect(sim.states[pump], 'on', reason: 'between the marks it keeps filling');
    c.device(ls).data['level'] = 95;
    sim.tick();
    expect(sim.states[pump], 'off');
    c.device(ls).data['level'] = 60;
    sim.tick();
    expect(sim.states[pump], 'off', reason: 'and stays off until the level falls below the low mark');
  });

  test('flasher: blinks once a second with power, four times as fast after a click, and goes dark without power', () {
    final (defs, id) = withExample('Lampu kedip');
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final h = c.add(id);
    c.wire(mains, 'L', h, 'X1');
    c.wire(mains, 'N', h, 'X2');
    final sim = Sim(defs, c);
    var changes = 0;
    var last = sim.states[h];
    void count(double seconds) {
      for (var t = 0.0; t < seconds - 1e-9; t += 0.1) {
        sim.tick();
        if (sim.states[h] != last) changes++;
        last = sim.states[h];
      }
    }

    count(4);
    expect(changes, inInclusiveRange(3, 5));
    sim.click(h);
    changes = 0;
    count(4);
    expect(changes, inInclusiveRange(14, 17));
    c.project.wires.clear();
    run(sim, 0.3);
    expect(sim.states[h], 'padam');
  });

  test('VFD: RUN ramps a motor up to the set speed, REV turns it backwards, and losing RUN slows it to a stop', () {
    final (defs, id) = withExample('VFD (inverter)');
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final vfd = c.add(id);
    final motor = c.add('motor_6_terminales');
    c.wire(mains, 'L', vfd, 'L');
    c.wire(mains, 'N', vfd, 'N');
    for (final (a, b) in [('U', 'U1'), ('V', 'V1'), ('W', 'W1')]) {
      c.wire(vfd, a, motor, b);
    }
    c.wire(motor, 'U2', motor, 'V2');
    c.wire(motor, 'V2', motor, 'W2');
    c.device(vfd).data['kecepatan'] = 30;
    final sim = Sim(defs, c);
    run(sim, 0.5);
    expect(sim.states[vfd], 'diam');
    expect(sim.states[motor], 'stopped');

    final run1 = Wire(id: 900, a: TerminalRef(mains, 'L'), b: TerminalRef(vfd, 'RUN'));
    c.project.wires.add(run1);
    run(sim, 1);
    expect(sim.states[vfd], 'maju');
    expect(sim.states[motor], 'run_fwd');
    final early = sim.result.probe!(motor, 'U1', 'V1').hertz;
    expect(early, inExclusiveRange(0, 30), reason: 'it ramps rather than jumping to speed');
    run(sim, 4);
    expect(sim.result.probe!(motor, 'U1', 'V1').hertz, closeTo(30, 0.01));
    expect(sim.result.probe!(motor, 'U1', 'V1').volts, closeTo(240, 1), reason: 'constant V/f: 400 V at 50 Hz');
    expect(sim.runtime.frames[vfd]!.screens[1], '30 Hz');

    c.project.wires.remove(run1);
    c.wire(mains, 'L', vfd, 'REV');
    run(sim, 6);
    expect(sim.states[vfd], 'mundur');
    expect(sim.states[motor], 'run_rev');

    c.project.wires.removeWhere((w) => w.b.terminal == 'REV');
    run(sim, 3);
    expect(sim.states[vfd], 'diam');
    expect(sim.states[motor], 'stopped');
  });

  test('soft starter: the motor gets a rising voltage, then the bypass takes it straight to the mains', () {
    final (defs, id) = withExample('Soft starter');
    final c = Circuit();
    final mains = c.add('generic_source_ac3');
    final ss = c.add(id);
    final motor = c.add('motor_6_terminales');
    for (final p in ['1', '2', '3']) {
      c.wire(mains, 'L$p', ss, 'L$p');
    }
    for (final (a, b) in [('T1', 'U1'), ('T2', 'V1'), ('T3', 'W1')]) {
      c.wire(ss, a, motor, b);
    }
    c.wire(motor, 'U2', motor, 'V2');
    c.wire(motor, 'V2', motor, 'W2');
    final sim = Sim(defs, c);
    run(sim, 0.5);
    expect(sim.states[ss], 'diam');
    expect(sim.states[motor], 'stopped');

    c.wire(mains, 'L1', ss, 'START');
    run(sim, 1.2);
    expect(sim.states[ss], 'start');
    expect(sim.states[motor], 'run_fwd');
    final reduced = sim.result.probe!(motor, 'U1', 'V1').volts;
    expect(reduced, inExclusiveRange(100, 300), reason: 'a reduced voltage while starting');
    run(sim, 8);
    expect(sim.states[ss], 'jalan');
    expect(sim.states[motor], 'run_fwd');
    expect(sim.result.probe!(motor, 'U1', 'V1').volts, closeTo(400, 1), reason: 'bypassed to the mains');
    expect(sim.result.fault, SimFault.none);
  });

  test('PID controller: the tank warms towards the setpoint and the SSR contact switches a heater lamp', () {
    final (defs, id) = withExample('Pengendali suhu PID');
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final tc = c.add(id);
    final heater = c.add('abb_cl2_502r');
    c.wire(mains, 'L', tc, 'OUT1');
    c.wire(tc, 'OUT2', heater, 'L');
    c.wire(heater, 'N', mains, 'N');
    final sim = Sim(defs, c);
    var heaterOn = 0;
    for (var t = 0.0; t < 120; t += 0.1) {
      sim.tick();
      if (sim.states[heater] == 'on') heaterOn++;
    }
    expect(heaterOn, greaterThan(0));
    final pv = double.parse(sim.runtime.frames[tc]!.screens[1]!.replaceAll('PV ', ''));
    expect(pv, inInclusiveRange(45, 65), reason: 'from 25 °C towards the 60 °C setpoint');
    expect(sim.runtime.frames[tc]!.screens[2], 'SV 60');
  });
}
