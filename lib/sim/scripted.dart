import 'package:sakti/sakti.dart';

import '../model/device_def.dart';
import '../model/project.dart';
import 'script_frame.dart';
import 'solver.dart';

/// The Sakti program that drives a device: the placed device's own, or its type's.
String? scriptOf(PlacedDevice device, DeviceDef def) => device.data['script'] as String? ?? def.behavior['script'] as String?;

/// Runs the Sakti programs of the devices in a project, one step at a time.
///
/// Each step, a program reads the circuit as the last solution left it (currents, voltages, inputs) and its controls,
/// then decides its connections, outputs, screens and picture. Those decisions are a [ScriptFrame], which the solver
/// takes as fixed while it settles the next solution.
class ScriptRuntime {
  final Map<int, _Running> _running = {};

  /// The latest decision of every programmed device.
  Map<int, ScriptFrame> get frames => {for (final e in _running.entries) e.key: e.value.frame};

  bool get isEmpty => _running.isEmpty;

  /// What the programs printed since the last call, with the device each line came from.
  List<(int, String)> takePrinted() {
    final lines = <(int, String)>[];
    for (final e in _running.entries) {
      lines.addAll(e.value.host.printed.map((line) => (e.key, line)));
      e.value.host.printed.clear();
    }
    return lines;
  }

  /// Compiles and starts the program of every programmed device. A program that fails to compile or start keeps its
  /// error in its frame and does nothing else.
  void start(Project project, Map<String, DeviceDef> defs) {
    _running.clear();
    for (final device in project.devices) {
      final def = defs[device.defId];
      if (def == null || def.kind != 'script') continue;
      final source = scriptOf(device, def) ?? '';
      final host = _Host(device, def);
      final running = _Running(host);
      _running[device.id] = running;
      try {
        running.device = SaktiDevice(source, host: host)..start();
        running.capture();
      } on SaktiError catch (e) {
        running.fail(e);
      }
    }
  }

  void stop() => _running.clear();

  /// Runs every program for [dt] seconds against [result], the last solution.
  void step(SimResult? result, double dt) {
    for (final running in _running.values) {
      running.run(result, (device) {
        // Outputs hold for one step: the program says again what it puts out, so a drive that stops stops.
        running.host.outputs.clear();
        device.step(dt);
      });
    }
  }

  /// The user clicked, pressed or released a programmed device. Returns false when [id] is not one.
  bool click(int id, SimResult? result) => _event(id, result, (d) => d.click());
  bool press(int id, SimResult? result) => _event(id, result, (d) => d.press());
  bool release(int id, SimResult? result) => _event(id, result, (d) => d.release());

  bool _event(int id, SimResult? result, void Function(SaktiDevice) action) {
    final running = _running[id];
    if (running == null) return false;
    // A zero-length step after the handler lets the main part answer at once: a breaker switched on connects now.
    running.run(result, (device) {
      action(device);
      running.host.outputs.clear();
      device.step(0);
    });
    return true;
  }
}

class _Running {
  _Running(this.host);

  final _Host host;
  SaktiDevice? device;
  ScriptFrame frame = const ScriptFrame();

  void run(SimResult? result, void Function(SaktiDevice) action) {
    final program = device;
    if (program == null || frame.error != null) return;
    host.result = result;
    try {
      action(program);
      capture();
    } on SaktiError catch (e) {
      fail(e);
    }
  }

  void capture() {
    frame = ScriptFrame(
      state: device?.state,
      closed: Set.of(host.closed),
      outputs: List.of(host.outputs.values),
      screens: Map.of(host.screens),
      picture: host.picture,
    );
  }

  void fail(SaktiError error) {
    frame = ScriptFrame(
      state: frame.state,
      closed: frame.closed,
      outputs: frame.outputs,
      screens: frame.screens,
      picture: frame.picture,
      error: error.toString(),
    );
  }
}

/// BuildWire as a Sakti program sees it.
class _Host implements SaktiHost {
  _Host(this.device, this.def);

  final PlacedDevice device;
  final DeviceDef def;
  SimResult? result;

  final Set<(String, String)> closed = {};

  /// Keyed by the terminals, so writing to the same terminals again replaces the earlier output.
  final Map<String, ScriptOutput> outputs = {};
  final Map<int, String> screens = {};
  String? picture;
  final List<String> printed = [];

  Reading _probe(String a, String b) => result?.probe?.call(device.id, a, b) ?? Reading.zero;

  @override
  double current(String a, String b) {
    final poles = result?.poleAmps[device.id];
    if (poles == null) return 0;
    return poles['$a-$b'] ?? poles['$b-$a'] ?? poles[a] ?? poles[b] ?? 0;
  }

  @override
  double voltage(String a, String b) {
    final reading = _probe(a, b);
    return reading.supply == 'dc' ? reading.signed : reading.volts.toDouble();
  }

  @override
  double frequency(String a, String b) => _probe(a, b).hertz.toDouble();

  /// An input is on when its terminal is live: a line or a DC positive, not neutral, earth or a negative.
  @override
  bool input(String name) {
    final label = result?.potentials['${device.id}:$name'];
    return label != null && label != 'N' && label != 'PE' && label != 'DC-' && label != 'short';
  }

  @override
  double control(String name) {
    final known = def.controls.where((c) => c.key == name).firstOrNull;
    return device.number(name, known?.fallback ?? 0);
  }

  @override
  void connect(String a, String b, bool isClosed) {
    closed.remove((a, b));
    closed.remove((b, a));
    if (isClosed) closed.add((a, b));
  }

  @override
  void output(List<String> terminals, double volts, double hertz) {
    outputs[terminals.join(' ')] = ScriptOutput(List.of(terminals), volts, hertz);
  }

  @override
  void show(int screen, String text) => screens[screen] = text;

  @override
  void image(String name) => picture = name;

  @override
  void print(String text) => printed.add(text);
}
