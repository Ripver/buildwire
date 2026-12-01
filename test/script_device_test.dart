import 'dart:convert';
import 'dart:io';

import 'package:buildwire/ai/ai_settings.dart';
import 'package:buildwire/app_state.dart';
import 'package:buildwire/model/device_def.dart';
import 'package:buildwire/model/project.dart';
import 'package:buildwire/sim/scripted.dart';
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

/// A device type driven by a Sakti program, with the given terminals.
DeviceDef scriptDef(String id, List<String> terminals, String script, {List<Map<String, dynamic>> controls = const []}) => DeviceDef.fromJson({
      'id': id,
      'name': id,
      'designator': 'X',
      'category': 'custom',
      'size_mm': {'width': 20, 'height': 40},
      'ratings': <String, dynamic>{},
      'terminals': [
        for (var i = 0; i < terminals.length; i++) {'id': terminals[i], 'x': (i + 1) / (terminals.length + 1), 'y': 0.9, 'side': 'bottom', 'class': 'power'},
      ],
      'states': {'off': ''},
      'default_state': 'off',
      'behavior': {'kind': 'script', 'script': script, 'controls': controls},
      'sounds': <String, dynamic>{},
    });

class Circuit {
  final project = Project();
  var _next = 1;

  int add(String defId) {
    final id = _next++;
    project.devices.add(PlacedDevice(id: id, defId: defId, tag: '$defId$id', x: 0, y: 0));
    return id;
  }

  PlacedDevice device(int id) => project.devices.firstWhere((d) => d.id == id);

  void wire(int a, String at, int b, String bt) => project.wires.add(Wire(id: _next++, a: TerminalRef(a, at), b: TerminalRef(b, bt)));
}

/// Steps programs and the solver together, the way the app does every 0.1 s.
class Sim {
  Sim(this.defs, this.circuit) : solver = Solver(defs) {
    states = solver.initialStates(circuit.project);
    runtime.start(circuit.project, defs);
    result = solver.solve(circuit.project, states, scripts: runtime.frames);
    states = result.states;
  }

  final Map<String, DeviceDef> defs;
  final Circuit circuit;
  final Solver solver;
  final runtime = ScriptRuntime();
  late Map<int, String> states;
  late SimResult result;

  void tick([double dt = 0.1]) {
    runtime.step(result, dt);
    _solve();
  }

  void click(int id) {
    runtime.click(id, result);
    _solve();
  }

  void _solve() {
    result = solver.solve(circuit.project, states, scripts: runtime.frames);
    states = result.states;
  }
}

const mcb = '''
keadaan: mati, nyala, trip
tetap RATING = 10 A
simpan panas = 0

saat diklik:
    jika nyala: jadi mati
    selain itu:
        jadi nyala
        panas = 0

sambung 1 ke 2 saat nyala

I = arus 1-2
jika I > 5 * RATING:
    jadi trip
panas = batasi(panas + ((I / RATING) ^ 2 - 1) * nilai(dt), 0, 100)
jika panas > 30:
    jadi trip
''';

void main() {
  final catalog = loadDefs();

  test('a breaker written in Sakti switches a lamp, and its contact carries the lamp current', () {
    final defs = {...catalog, 'sakti_mcb': scriptDef('sakti_mcb', ['1', '2'], mcb)};
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final breaker = c.add('sakti_mcb');
    final lamp = c.add('abb_cl2_502r');
    c.wire(mains, 'L', breaker, '1');
    c.wire(breaker, '2', lamp, 'L');
    c.wire(lamp, 'N', mains, 'N');

    final sim = Sim(defs, c);
    expect(sim.states[breaker], 'mati');
    expect(sim.states[lamp], 'off');

    sim.click(breaker);
    expect(sim.states[breaker], 'nyala');
    expect(sim.states[lamp], 'on');
    sim.tick();
    expect(sim.result.poleAmps[breaker]?['1-2'], greaterThan(0), reason: 'the program reads the lamp current through 1-2');

    sim.click(breaker);
    expect(sim.states[breaker], 'mati');
    expect(sim.states[lamp], 'off');
  });

  test('the same breaker heats up from the current through its own contact', () {
    final defs = {...catalog, 'sakti_mcb': scriptDef('sakti_mcb', ['1', '2'], mcb)};
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final breaker = c.add('sakti_mcb');
    // A single-phase motor draws more than a lamp; whether that heats a 10 A bimetal depends on its rating.
    final motor = c.add('motor_monofasico');
    c.wire(mains, 'L', breaker, '1');
    c.wire(breaker, '2', motor, 'U1');
    c.wire(motor, 'U2', mains, 'N');
    final sim = Sim(defs, c);
    sim.click(breaker);
    expect(sim.states[breaker], 'nyala');
    final amps = sim.result.poleAmps[breaker]?['1-2'] ?? 0;
    expect(amps, greaterThan(0));
    // Ten seconds at whatever the motor draws: below 10 A nothing happens, above it the bimetal heats.
    for (var i = 0; i < 100; i++) {
      sim.tick();
    }
    expect(sim.states[breaker], amps > 10 ? 'trip' : 'nyala');
  });

  test('a programmed DC supply puts its voltage out and a 24 V relay pulls in from it', () {
    final defs = {
      ...catalog,
      'sakti_psu': scriptDef('sakti_psu', ['+', '-'], 'keluarkan slider "volt" * 1 V di "+" "-"', controls: [
        {'key': 'volt', 'label': 'Tegangan', 'unit': 'V', 'min': 0, 'max': 48, 'default': 24},
      ]),
    };
    final c = Circuit();
    final psu = c.add('sakti_psu');
    final relay = c.add('schneider_rxm4ab2bd');
    c.wire(psu, '+', relay, 'A1');
    c.wire(psu, '-', relay, 'A2');
    final sim = Sim(defs, c);
    sim.tick();
    expect(sim.result.at(TerminalRef(psu, '+')), 'DC+24');
    expect(sim.states[relay], 'closed');

    c.device(psu).data['volt'] = 5;
    sim.tick();
    expect(sim.result.at(TerminalRef(psu, '+')), 'DC+5');
    expect(sim.states[relay], 'open', reason: '5 V is too little for a 24 V coil');
  });

  test('a programmed drive turns a motor at its own frequency, and backwards when it swaps two lines', () {
    const drive = '''
keadaan: maju, mundur
saat diklik:
    jadi mundur jika maju selain itu maju
f = slider "hz" * 1 Hz
jika maju:
    keluarkan 400 V * f / 50 Hz, f di U V W
selain itu:
    keluarkan 400 V * f / 50 Hz, f di U W V
''';
    final defs = {
      ...catalog,
      'sakti_vfd': scriptDef('sakti_vfd', ['U', 'V', 'W'], drive, controls: [
        {'key': 'hz', 'label': 'Frekuensi', 'unit': 'Hz', 'min': 0, 'max': 50, 'default': 25},
      ]),
    };
    final c = Circuit();
    final vfd = c.add('sakti_vfd');
    final motor = c.add('motor_6_terminales');
    c.wire(vfd, 'U', motor, 'U1');
    c.wire(vfd, 'V', motor, 'V1');
    c.wire(vfd, 'W', motor, 'W1');
    // Star: U2, V2 and W2 together.
    c.wire(motor, 'U2', motor, 'V2');
    c.wire(motor, 'V2', motor, 'W2');
    final sim = Sim(defs, c);
    sim.tick();
    expect(sim.states[motor], 'run_fwd');
    final reading = sim.result.probe!(motor, 'U1', 'V1');
    expect(reading.volts, closeTo(200, 0.5));
    expect(reading.hertz, 25);
    expect(sim.result.at(TerminalRef(vfd, 'U')), 'L1', reason: 'the screen colours drive lines like mains phases');

    sim.click(vfd);
    sim.tick();
    expect(sim.states[motor], 'run_rev');
  });

  test('tying a programmed drive output to the mains is a short', () {
    final defs = {...catalog, 'sakti_out': scriptDef('sakti_out', ['L'], 'keluarkan 230 V, 60 Hz di L')};
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final out = c.add('sakti_out');
    c.wire(mains, 'L', out, 'L');
    final sim = Sim(defs, c);
    sim.tick();
    expect(sim.result.fault, isNot(SimFault.none));
  });

  test('a program reads inputs and voltages from the circuit', () {
    const script = '''
keadaan: diam, jalan
jika masukan START dan tegangan L-N > 200 V:
    jadi jalan
selain itu:
    jadi diam
tampil "{bulat(tegangan L-N)}" di layar 1
''';
    final defs = {...catalog, 'sakti_in': scriptDef('sakti_in', ['L', 'N', 'START'], script)};
    final c = Circuit();
    final mains = c.add('generic_source_ac');
    final dev = c.add('sakti_in');
    c.wire(mains, 'L', dev, 'L');
    c.wire(mains, 'N', dev, 'N');
    final sim = Sim(defs, c);
    sim.tick();
    expect(sim.states[dev], 'diam');
    expect(sim.runtime.frames[dev]!.screens[1], '230 V');
    c.wire(mains, 'L', dev, 'START');
    // A program reads the solution before this step, so a new input shows one step later.
    sim.tick();
    sim.tick();
    expect(sim.states[dev], 'jalan');
  });

  test('a program that fails keeps its error and stops changing', () {
    final defs = {...catalog, 'sakti_bad': scriptDef('sakti_bad', ['1', '2'], 'keadaan: a, b\nsimpan n = 0\nn += 1\njika n > 2:\n    x = 1 / 0\njadi b')};
    final c = Circuit();
    final dev = c.add('sakti_bad');
    final sim = Sim(defs, c);
    sim.tick();
    sim.tick();
    expect(sim.runtime.frames[dev]!.error, isNull);
    sim.tick();
    expect(sim.runtime.frames[dev]!.error, contains('nol'));
    final before = sim.states[dev];
    sim.tick();
    expect(sim.states[dev], before);

    final broken = {...catalog, 'sakti_syntax': scriptDef('sakti_syntax', ['1'], 'jika x\n    y')};
    final c2 = Circuit()..add('sakti_syntax');
    final sim2 = Sim(broken, c2);
    expect(sim2.runtime.frames[1]!.error, contains('Sintaks'));
  });

  test('in the app, clicking a Sakti breaker lights its lamp, the program runs every tick, and its errors are reported', () {
    final app = AppState({...catalog, 'sakti_mcb': scriptDef('sakti_mcb', ['1', '2'], '$mcb\ntampil "{bulat(I, 2)}" di layar 1')}, null,
        sound: Quiet(), secrets: MemorySecretStore());
    addTearDown(app.dispose);
    final mains = app.aiPlaceDevice('generic_source_ac', tag: 'G1', x: 0, y: 0);
    final breaker = app.aiPlaceDevice('sakti_mcb', tag: 'Q1', x: 200, y: 0);
    final lamp = app.aiPlaceDevice('abb_cl2_502r', tag: 'H1', x: 400, y: 0);
    app.aiConnect(TerminalRef(mains.id, 'L'), TerminalRef(breaker.id, '1'));
    app.aiConnect(TerminalRef(breaker.id, '2'), TerminalRef(lamp.id, 'L'));
    app.aiConnect(TerminalRef(lamp.id, 'N'), TerminalRef(mains.id, 'N'));

    app.startSimulation();
    expect(app.simStates[breaker.id], 'mati');
    app.clickDevice(breaker);
    expect(app.simStates[breaker.id], 'nyala');
    expect(app.simStates[lamp.id], 'on');
    app.advance(0.1);
    expect(app.screensOf(breaker)[1], endsWith('mA'), reason: 'the program reads the lamp current every tick');
    app.pressDevice(breaker, true);
    app.pressDevice(breaker, false);
    expect(app.simStates[breaker.id], 'mati', reason: 'a press and release is a click');
    expect(app.simStates[lamp.id], 'off');
    app.stopSimulation();

    breaker.data['script'] = 'keadaan: a\nx = 1 / 0';
    app.startSimulation();
    app.advance(0.1);
    expect(app.scriptErrorOf(breaker), contains('nol'));
    expect(app.events.any((e) => e.contains('Q1') && e.contains('berhenti')), isTrue);
    app.stopSimulation();
  });
}
