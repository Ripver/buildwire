import 'dart:math' as math;

import '../model/device_def.dart';
import '../model/project.dart';
import 'ladder.dart';
import 'mna.dart';
import 'plc.dart';
import 'protection.dart';
import 'script_frame.dart';

enum SimFault { none, shortCircuitTripped, shortCircuitUnprotected, unstable }

enum WarningCode { overvoltage, wrongSupply, undervoltage, singlePhasing, motorUnconnected, motorNoEarth, wrongFrequency, overpower }

/// Why a device is being destroyed.
enum DamageCause { overvoltage, wrongSupply, lowFrequency, highFrequency, lockedRotor, shortCircuit, overpower }

/// A device pushed past its rating. Held there continuously, it fails and explodes after [seconds].
class Stress {
  const Stress(this.seconds, this.cause, {this.volts = 0, this.rated = 0, this.hertz = 0});

  final double seconds;
  final DamageCause cause;

  /// What the device saw, and what it is rated for, for the explanation shown to people.
  final double volts;
  final double rated;
  final double hertz;
}

/// The state of a device that has exploded. It conducts nothing and stays this way until the simulation restarts.
const String kExploded = 'exploded';

class SimWarning {
  const SimWarning(this.deviceId, this.code);

  final int deviceId;
  final WarningCode code;
}

/// A voltage between two nets.
class Reading {
  const Reading(this.volts, this.supply, [this.hertz = 0, double? signed]) : _signed = signed;

  static const zero = Reading(0, 'none');

  final num volts;
  final String supply;
  final double hertz;
  final double? _signed;

  /// For DC, the voltage of the first terminal minus the second: negative when the polarity is reversed.
  double get signed => _signed ?? volts.toDouble();
}

/// Whether a device rated for [rated] accepts this kind of supply: 'both' takes AC or DC.
bool supplyMatches(RatedPair rated, Reading reading) => rated.supply == 'both' || reading.supply == rated.supply;

/// The voltage a DC label stands for: "DC-" is 0 V, "DC+24" is 24 V. Null for anything that is not DC.
double? dcVoltsOf(String? label) {
  if (label == null) return null;
  if (label == 'DC-') return 0;
  if (label.startsWith('DC+')) return double.tryParse(label.substring(3)) ?? 24;
  return null;
}

/// The label for a DC supply's positive terminal at [volts].
String dcPlusLabel(double volts) {
  final rounded = (volts * 10).roundToDouble() / 10;
  return 'DC+${rounded == rounded.roundToDouble() ? rounded.round() : rounded}';
}

/// What a device sees at the moment.
class Measure {
  const Measure({this.volts = 0, this.amps = 0, this.watts = 0, this.hertz = 0});

  final double volts;
  final double amps;
  final double watts;
  final double hertz;
}

class SimResult {
  const SimResult({
    required this.states,
    required this.potentials,
    required this.fault,
    required this.warnings,
    required this.readings,
    required this.measures,
    required this.plcTimers,
    this.plcMemory = const {},
    required this.wireAmps,
    required this.starMotors,
    this.channels = const {},
    this.stress = const {},
    this.trippedDeviceId,
    this.poleAmps = const {},
    this.probe,
    this.motorTorque = const {},
    this.instantTrips = const {},
    this.faultAmps = const {},
    this.residualAmps = const {},
    this.reactive = const {},
  });

  /// What each capacitor (its voltage) and inductor (its current) holds at the end of this solution, to carry into
  /// the next time step.
  final Map<int, double> reactive;

  /// The current leaking past each residual current device, in amperes.
  final Map<int, double> residualAmps;

  /// Protective devices that tripped at once in this solution, with the current that tripped them (amperes) and why:
  /// 'magnetik' for an instantaneous overcurrent release, 'bocor' for a residual current device.
  final Map<int, (double, String)> instantTrips;

  /// For a short circuit: the fault current each protective device carried before it opened, in amperes.
  final Map<int, double> faultAmps;

  /// Each induction motor's electromagnetic torque, per unit of its rated torque (negative turns it backwards).
  final Map<int, double> motorTorque;

  /// Current through each closed contact (or program-made connection) of each device, keyed by device id then pole.
  final Map<int, Map<String, double>> poleAmps;

  /// The voltage between two terminals of a device in this solution, for device programs to read.
  final Reading Function(int device, String a, String b)? probe;

  /// Devices running past their rating right now, keyed by device id.
  final Map<int, Stress> stress;

  /// Extra meter readings per device, keyed like "L1-L2": the voltage between two of its terminals.
  final Map<int, Map<String, double>> channels;

  /// Signed current per wire id, positive from the wire's end a to end b.
  final Map<int, double> wireAmps;

  /// Motors currently connected in star.
  final Set<int> starMotors;

  final Map<int, String> states;

  /// Keyed by [TerminalRef.key]: 'L1', 'L2', 'L3', 'N', 'PE', 'DC+', 'DC-' or 'short'. Missing means no potential.
  final Map<String, String> potentials;
  final SimFault fault;
  final List<SimWarning> warnings;
  final Map<int, Reading> readings;
  final Map<int, Measure> measures;

  /// Per PLC, the timer coils that are energized and their presets.
  final Map<int, Map<String, double>> plcTimers;

  /// What each running PLC remembers after this solution, for the app to keep until the next one.
  final Map<int, PlcMemory> plcMemory;
  final int? trippedDeviceId;

  String? at(TerminalRef ref) => potentials[ref.key];
}

/// External bits and finished timers for the PLCs in a project.
/// A PLC's real-time clock: the computer's time plus the offset set from its keypad (Set Clock).
DateTime plcClock(PlacedDevice plc, DateTime wall) => wall.add(Duration(seconds: (plc.data['rtc_offset_s'] as num?)?.round() ?? 0));

class PlcInputs {
  const PlcInputs({this.external = const {}, this.memory = const {}, this.now = 0, this.stopped = const {}, this.wall});

  /// The computer's local time; each PLC's real-time clock runs from it with its own offset (see [plcClock]).
  final DateTime? wall;

  /// Bits forced from outside the program: the PLC's arrow keys (Z1-Z4) and the inspector.
  final Map<int, Set<String>> external;

  /// What each PLC remembered after the last settled solution.
  final Map<int, PlcMemory> memory;

  /// Simulation time in seconds, for the timers.
  final double now;

  /// PLCs switched to STOP from their own keypad: powered, but the program does not run.
  final Set<int> stopped;
}

/// Steady-state solver at nominal voltage.
///
/// Wires, jumpers and closed contacts join terminals into nets, and sources label nets with a phase. Loads are
/// constant impedances, sized from their rated power. Current is added along the first path found from each load back
/// to its source, so this assumes a radial network: parallel paths are not shared, and voltage drop is not calculated.
class Solver {
  const Solver(this.defs);

  final Map<String, DeviceDef> defs;

  static const int _maxIterations = 40;

  Map<int, String> initialStates(Project project) => {
        for (final device in project.devices) device.id: defs[device.defId]!.defaultState,
      };

  /// [rotors] gives each induction motor's speed, per unit of 50 Hz synchronous speed (negative when turning
  /// backwards). A motor not listed is taken as running at its rated speed when it has supply: the steady state.
  SimResult solve(Project project, Map<int, String> input,
      {PlcInputs plc = const PlcInputs(), Map<int, ScriptFrame> scripts = const {}, Map<int, double>? rotors, Map<int, double> reactive = const {}, double dt = 1e-3}) {

    final states = Map<int, String>.of(input);
    final seen = <String>{};
    var fault = SimFault.none;
    int? tripped;
    final instant = <int, (double, String)>{};
    final faultAmps = <int, double>{};
    SimResult finish(_Nets nets, SimFault f, int? t) {
      final result = _finish(project, states, nets, f, t, plc, scripts);
      return SimResult(
        states: result.states,
        potentials: result.potentials,
        fault: result.fault,
        warnings: result.warnings,
        readings: result.readings,
        measures: result.measures,
        plcTimers: result.plcTimers,
        plcMemory: result.plcMemory,
        wireAmps: result.wireAmps,
        starMotors: result.starMotors,
        channels: result.channels,
        stress: result.stress,
        trippedDeviceId: result.trippedDeviceId,
        poleAmps: result.poleAmps,
        probe: result.probe,
        motorTorque: result.motorTorque,
        instantTrips: instant,
        faultAmps: faultAmps,
        reactive: {
          for (final e in nets.network.elements)
            if (e.isCapacitor || e.isInductor) int.parse(e.key.split(':')[1]): nets.network.stateAfter(e),
        },
        residualAmps: {
          for (final device in project.devices)
            if (residualTripOf(device, defs[device.defId]!) != null) device.id: nets.residualCurrent(device.id),
        },
      );
    }

    for (var iteration = 0; iteration < _maxIterations; iteration++) {
      var nets = _Nets.build(project, defs, states, scripts, rotors, reactive, dt);
      // An overcurrent past a breaker's magnetic release, or current leaking past a residual current device, opens
      // it at once. Each solution opens the most sensitive one first and looks again.
      final trip = _instantTrip(project, states, nets);
      if (trip != null) {
        final (id, amps, why) = trip;
        if (nets.hasShort) {
          fault = SimFault.shortCircuitTripped;
          for (final device in project.devices) {
            if (tripCurveOf(device, defs[device.defId]!) != null) {
              final a = nets.poleCurrent(device.id);
              if (a > 0) faultAmps[device.id] = a;
            }
          }
        }
        states[id] = 'tripped';
        instant[id] = (amps, why);
        tripped ??= id;
        continue;
      }
      if (nets.hasShort) {
        // A short that no magnetic release sees (a fault through a long thin cable): the first overcurrent device
        // that clears it opens, as the thermal release would in time.
        final breaker = _findBreakerToTrip(project, states, scripts);
        if (breaker == null) return finish(nets, SimFault.shortCircuitUnprotected, null);
        states[breaker] = 'tripped';
        tripped ??= breaker;
        fault = SimFault.shortCircuitTripped;
        nets = _Nets.build(project, defs, states, scripts, rotors, reactive, dt);
        if (nets.hasShort) continue;
      }

      var changed = false;
      for (final device in project.devices) {
        final def = defs[device.defId]!;
        final next = def.isAuxBlock ? _auxState(project, device, states) : _nextState(device, def, states[device.id]!, nets, plc, scripts[device.id]);
        if (next != states[device.id]) {
          states[device.id] = next;
          changed = true;
        }
      }
      if (!changed) return finish(nets, fault, tripped);

      final signature = (states.entries.map((e) => '${e.key}=${e.value}').toList()..sort()).join(',');
      if (!seen.add(signature)) {
        return finish(_Nets.build(project, defs, states, scripts, rotors, reactive, dt), SimFault.unstable, null);
      }
    }
    return finish(_Nets.build(project, defs, states, scripts, rotors, reactive, dt), SimFault.unstable, null);
  }

  /// The circuit in [states] as a solved network, for studies: [extra] may add elements first (a bolted fault).
  /// Motors are taken as running at rated slip.
  Network buildNetwork(Project project, Map<int, String> states, {void Function(Network net)? extra}) {
    final nets = _Nets.build(project, defs, states);
    final net = _NetworkBuilder(project, defs, states, const {}, nets, null, const {}, 1e-3).build();
    extra?.call(net);
    return net..solve();
  }

  /// The label (L1, N, DC+24 ...) on a terminal's net in [states].
  String? labelAt(Project project, Map<int, String> states, TerminalRef ref) => _Nets.build(project, defs, states).labelOf(ref.deviceId, ref.terminal);

  LadderProgram programOf(PlacedDevice device) => LadderProgram.of(device.data);

  /// An auxiliary block clipped onto a contactor (or MPCB, MCB) is "closed" while its host's main contacts are, and
  /// "on" (at rest) otherwise, including when it is not clipped onto anything.
  String _auxState(Project project, PlacedDevice block, Map<int, String> states) {
    final hostId = (block.data['mounted_on'] as num?)?.toInt();
    final host = hostId == null ? null : project.devices.where((d) => d.id == hostId).firstOrNull;
    if (host == null) return 'on';
    final hDef = defs[host.defId]!;
    final main = hDef.contacts.where((c) => c.a == '1' || c.b == '1').firstOrNull ?? hDef.contacts.firstOrNull;
    return main != null && main.closedIn.contains(states[host.id]) ? 'closed' : 'on';
  }

  LadderScan _scan(PlacedDevice device, String state, _Nets nets, PlcInputs plc) {
    final def = defs[device.defId]!;
    final supply = def.input!;
    final dc = supply.supply == 'dc';
    // An input is on above half the supply voltage, measured against the supply's return (N, or M / - on DC).
    final inputs = <String>{
      for (final name in def.plcInputs)
        if (dc ? nets.voltage(device.id, name, supply.b).signed >= supply.volts * 0.5 : nets.voltage(device.id, name, supply.b).volts >= supply.volts * 0.43) name,
    };
    // Without remembered state (a caller solving step by step), the outputs and relays shown in the PLC's state carry
    // over, which is what keeps a self-holding rung on.
    final memory = plc.memory[device.id] ?? PlcMemory(bits: plcBits(state).where((b) => !inputs.contains(b) && !b.startsWith('I')).toSet());
    return scanLadder(programOf(device), inputs: inputs, external: plc.external[device.id] ?? const {}, memory: memory, now: plc.now, clock: plc.wall == null ? null : plcClock(device, plc.wall!));
  }

  String _nextState(PlacedDevice device, DeviceDef def, String state, _Nets nets, PlcInputs plc, ScriptFrame? frame) {
    if (state == kExploded) return state;
    switch (def.kind) {
      case 'capacitor':
        return nets.voltage(device.id, '+', '-').volts >= 0.5 ? 'charged' : 'off';
      case 'inductor':
        return nets.voltage(device.id, '1', '2').volts >= 0.05 || (nets.network.find('${device.id}:1') != null && _inductorAmps(nets, device.id) > 0.01) ? 'on' : 'off';
      case 'resistor' || 'potentiometer':
        // Shown warm while it carries current.
        final (a, b) = def.kind == 'resistor' ? def.resistorTerminals : ('Z1', 'Z2');
        return nets.voltage(device.id, a, b).volts >= 0.5 ? 'on' : 'off';
      case 'script':
        // A programmed device's state is whatever its program decided for this step.
        return frame?.state ?? state;
      case 'coil':
        return nets.ratedPowered(device.id, def.coil!) ? 'closed' : 'open';
      case 'timer_on':
        final powered = nets.ratedPowered(device.id, def.coil!);
        if (!powered) return 'open';
        return state == 'open' ? 'timing' : state;
      case 'timer_off':
        final powered = nets.ratedPowered(device.id, def.coil!);
        if (powered) return 'closed';
        return state == 'closed' ? 'timing_off' : state;
      case 'load':
        return nets.ratedPowered(device.id, def.load!, minRatio: def.minRatio) ? 'on' : 'off';
      case 'motor_dc':
        // Turns from a quarter of its rating up; the polarity sets the direction, the voltage its speed.
        final reading = nets.voltage(device.id, def.load!.a, def.load!.b);
        if (reading.supply != 'dc' || reading.volts < def.load!.volts * 0.25) return 'stopped';
        return reading.signed > 0 ? 'run_fwd' : 'run_rev';
      case 'sensor_pnp':
        // A target in front of it (set by clicking) switches BK to BN, but only while the sensor is powered.
        final hasTarget = state == 'target' || state == 'on';
        if (!hasTarget) return 'idle';
        final supply = nets.voltage(device.id, 'BN', 'BU');
        return supply.supply == 'dc' && supply.signed >= 10 ? 'on' : 'target';
      case 'motor3':
        return nets.motorState(device.id).state;
      case 'psu' || 'hmi':
        return nets.ratedPowered(device.id, def.input!) ? 'on' : 'off';
      case 'plc':
        if (!nets.ratedPowered(device.id, def.input!)) return 'off';
        if (plc.stopped.contains(device.id)) return 'stop';
        return plcState(_scan(device, state, nets, plc).bits);
      default:
        return state;
    }
  }

  static double _inductorAmps(_Nets nets, int id) {
    for (final e in nets.network.elements) {
      if (e.key == 'l:$id:0') return Network.rms(nets.network.currentOf(e));
    }
    return 0;
  }

  /// A device's state in which its poles carry current: on, or normal (and held stop) for an overload relay.
  static bool _closed(String? state) => state == 'on' || state == 'normal' || state == 'stop';

  /// The protective device to open at once, with the current that opens it and why, or null. Of several, the one
  /// with the lowest threshold goes first: usually the one nearest the fault.
  (int, double, String)? _instantTrip(Project project, Map<int, String> states, _Nets nets) {
    (int, double, String)? best;
    var bestScore = double.infinity;
    for (final device in project.devices) {
      final def = defs[device.defId]!;
      if (def.protection == null || !_closed(states[device.id])) continue;
      final curve = tripCurveOf(device, def);
      final limit = curve?.instantAmps;
      if (limit != null) {
        final amps = nets.poleCurrent(device.id);
        if (amps >= limit && limit < bestScore) {
          bestScore = limit;
          best = (device.id, amps, 'magnetik');
        }
      }
      final residual = residualTripOf(device, def);
      if (residual != null) {
        final leak = nets.residualCurrent(device.id);
        // An RCD is slower than a magnetic release (tens of milliseconds), so any breaker that also sees the fault
        // opens first.
        if (leak >= residual.ian && best == null) best = (device.id, leak, 'bocor');
      }
    }
    return best;
  }

  /// Returns the first breaker that is on and whose opening clears the short. Upstream order follows placement.
  int? _findBreakerToTrip(Project project, Map<int, String> states, Map<int, ScriptFrame> scripts) {
    for (final device in project.devices) {
      final def = defs[device.defId]!;
      if (!def.isProtective || states[device.id] != 'on' || (def.protection != null && tripCurveOf(device, def) == null)) continue;
      final trial = Map<int, String>.of(states)..[device.id] = 'tripped';
      if (!_Nets.build(project, defs, trial, scripts).hasShort) return device.id;
    }
    return null;
  }

  /// The voltage to show for a device: across its rating for loads, line to line for a motor, line to neutral otherwise.
  Reading _deviceVoltage(PlacedDevice device, DeviceDef def, _Nets nets) {
    final rated = def.coil ?? def.load ?? def.input;
    if (rated != null) return nets.voltage(device.id, rated.a, rated.b);
    if (def.kind == 'motor3') return nets.voltage(device.id, 'U1', 'V1');
    if (def.kind == 'resistor') {
      final (a, b) = def.resistorTerminals;
      return nets.voltage(device.id, a, b);
    }
    if (def.kind == 'potentiometer') return nets.voltage(device.id, 'Z1', 'Z2');
    if (def.kind == 'capacitor') return nets.voltage(device.id, '+', '-');
    if (def.kind == 'inductor') return nets.voltage(device.id, '1', '2');
    for (final terminal in [...def.contacts.map((c) => c.a), ...def.outputs.keys]) {
      final reading = nets.toNeutral(device.id, terminal);
      if (reading.volts > 0) return reading;
    }
    return Reading.zero;
  }

  SimResult _finish(Project project, Map<int, String> states, _Nets nets, SimFault fault, int? tripped, PlcInputs plc, Map<int, ScriptFrame> scripts) {
    final warnings = <SimWarning>[];
    final readings = <int, Reading>{};
    final channels = <int, Map<String, double>>{};
    final measures = <int, Measure>{};
    final timers = <int, Map<String, double>>{};
    final memory = <int, PlcMemory>{};
    final flow = _Readout(project, defs, nets);
    final stress = <int, Stress>{};
    void strain(int id, Stress? next) {
      if (next == null) return;
      final current = stress[id];
      if (current == null || next.seconds < current.seconds) stress[id] = next;
    }

    for (final device in project.devices) {
      final def = defs[device.defId]!;
      if (states[device.id] == kExploded) continue;
      // A source feeding a short with nothing to clear it burns up.
      if (fault == SimFault.shortCircuitUnprotected && (def.kind == 'source' || def.kind == 'psu')) {
        if (def.outputs.keys.any((t) => nets.labelOf(device.id, t) == 'short')) strain(device.id, const Stress(0.4, DamageCause.shortCircuit));
      }
      final rated = def.coil ?? def.load ?? def.input;
      if (rated != null) {
        final reading = nets.voltage(device.id, rated.a, rated.b);
        strain(device.id, damageFor(def, rated, reading));
        if (reading.supply == 'ac' && _frequencyClass(def) != null && (reading.hertz < 45 || reading.hertz > 65)) {
          warnings.add(SimWarning(device.id, WarningCode.wrongFrequency));
        }
        if (reading.volts > 0 && !supplyMatches(rated, reading)) {
          warnings.add(SimWarning(device.id, WarningCode.wrongSupply));
        } else if (reading.volts > rated.volts * 1.15) {
          warnings.add(SimWarning(device.id, WarningCode.overvoltage));
        } else if (reading.volts > 0 && reading.volts < rated.volts * 0.85) {
          warnings.add(SimWarning(device.id, WarningCode.undervoltage));
        }
      }
      if (def.kind == 'capacitor') {
        // An electrolytic capacitor fails above its rated voltage, and quickly when charged the wrong way round.
        final v = nets.voltage(device.id, '+', '-');
        final rating = device.number('voltage_rating', def.volts);
        if (v.volts > rating * 1.1) {
          warnings.add(SimWarning(device.id, WarningCode.overvoltage));
          strain(device.id, _overvoltage(v.volts.toDouble(), rating));
        }
        if (v.supply == 'dc' && v.signed < -1.5) strain(device.id, Stress(2, DamageCause.wrongSupply, volts: v.signed.abs(), rated: rating));
        if (v.supply == 'ac' && v.volts > 1.5) strain(device.id, Stress(3, DamageCause.wrongSupply, volts: v.volts.toDouble(), rated: rating));
      }
      if (def.kind == 'resistor' || def.kind == 'potentiometer') {
        // A resistor turns its current into heat. Past its rating it runs hot; well past it, it burns out, sooner
        // the harder it is pushed.
        final watts = flow.loadWatts[device.id] ?? 0;
        final rating = device.number('watts_rating', def.powerRating);
        if (watts > rating) warnings.add(SimWarning(device.id, WarningCode.overpower));
        if (watts > rating * 1.5) {
          final ratio = watts / rating;
          strain(device.id, Stress((30 / (ratio * ratio)).clamp(0.3, 30.0), DamageCause.overpower, volts: watts, rated: rating));
        }
      }
      if (def.kind == 'motor3') {
        final motor = nets.motorState(device.id);
        if (motor.singlePhasing) warnings.add(SimWarning(device.id, WarningCode.singlePhasing));
        if (motor.unconnected) warnings.add(SimWarning(device.id, WarningCode.motorUnconnected));
        if (motor.state != 'stopped' && !nets.isEarthed(device.id, 'PE')) warnings.add(SimWarning(device.id, WarningCode.motorNoEarth));
        final line = nets.voltage(device.id, 'U1', 'V1');
        if (motor.singlePhasing) {
          // A stalled motor heats with the square of its current: a typical motor stands about 20 s at five times its
          // rated current, longer at less. Long enough for a correctly set overload relay to save it.
          final rated = device.number('power_w', def.ratedPower ?? 2200) / (math.sqrt(3) * 400 * 0.85 * 0.85);
          final ratio = (flow.loadAmps[device.id] ?? 0) / rated;
          if (ratio > 1.2) strain(device.id, Stress((20 * math.pow(5 / ratio, 2)).clamp(5.0, 300.0).toDouble(), DamageCause.lockedRotor));
        }
        if (motor.state != 'stopped') {
          strain(device.id, _overvoltage(line.volts.toDouble(), 400));
          strain(device.id, _frequency('rotor', line.hertz, line.volts.toDouble()));
          if (line.hertz < 45 || line.hertz > 65) warnings.add(SimWarning(device.id, WarningCode.wrongFrequency));
        }
      }
      if (def.kind == 'plc' && states[device.id] != 'off' && states[device.id] != 'stop') {
        final scan = _scan(device, states[device.id]!, nets, plc);
        memory[device.id] = scan.memory;
        final program = programOf(device);
        final active = {
          for (final e in scan.memory.timers.entries)
            if (e.value.since != null || e.value.edge != null) e.key: program.timer(e.key).preset,
        };
        if (active.isNotEmpty) timers[device.id] = active;
      }
      final meter = def.meter;
      if (meter != null && meter['a'] != null) {
        final reading = nets.voltage(device.id, meter['a'] as String, meter['b'] as String);
        readings[device.id] = reading;
      }
      for (final pair in def.meterChannels) {
        final ends = pair.split('-');
        (channels[device.id] ??= {})[pair] = nets.voltage(device.id, ends[0], ends[1]).volts.toDouble();
      }
    }

    for (final device in project.devices) {
      final def = defs[device.defId]!;
      if (states[device.id] == kExploded) {
        measures[device.id] = const Measure();
        continue;
      }
      final meter = def.meter;
      var amps = flow.currentOf(device.id);
      if (meter != null && meter['a'] != null) {
        final reading = readings[device.id] ?? Reading.zero;
        final threePhase = meter['three_phase'] == true;
        final watts = flow.wattsThrough(device.id);
        measures[device.id] = Measure(volts: threePhase && reading.volts > 0 ? reading.volts.toDouble() : reading.volts.toDouble(), amps: amps, watts: watts, hertz: reading.hertz);
      } else {
        final loadAmps = flow.loadAmps[device.id];
        if (loadAmps != null) amps = loadAmps;
        final reading = _deviceVoltage(device, def, nets);
        measures[device.id] = Measure(volts: reading.volts.toDouble(), amps: amps, watts: flow.loadWatts[device.id] ?? flow.wattsThrough(device.id), hertz: reading.hertz);
      }
    }

    return SimResult(
      states: states,
      potentials: nets.potentials(project, defs),
      fault: fault,
      warnings: warnings,
      readings: readings,
      measures: measures,
      plcTimers: timers,
      plcMemory: memory,
      wireAmps: flow.wireAmps,
      starMotors: {
        for (final device in project.devices)
          if (defs[device.defId]!.kind == 'motor3' && nets.motorState(device.id).isStar && states[device.id] != 'stopped' && states[device.id] != kExploded) device.id,
      },
      channels: channels,
      stress: stress,
      trippedDeviceId: tripped,
      poleAmps: flow.poles,
      motorTorque: flow.torque,
      probe: nets.voltage,
    );
  }
}

/// How a device with this rating suffers the voltage it sees, or null when it is safe.
Stress? damageFor(DeviceDef def, RatedPair rated, Reading reading) {
  final volts = reading.volts.toDouble();
  if (volts <= 0) return null;
  if (!supplyMatches(rated, reading)) {
    // Mains on DC electronics destroys them at once. DC on an AC coil has no reactance to limit it, so it cooks.
    if (volts < rated.volts * 0.5) return null;
    return Stress(rated.supply == 'dc' ? 0.5 : 2.0, DamageCause.wrongSupply, volts: volts, rated: rated.volts.toDouble());
  }
  final over = _overvoltage(volts, rated.volts.toDouble());
  final freq = reading.supply == 'ac' ? _frequency(_frequencyClass(def), reading.hertz, volts) : null;
  if (over == null) return freq;
  if (freq == null) return over;
  return freq.seconds < over.seconds ? freq : over;
}

/// Up to 15% over rating is tolerated. Beyond that it fails faster the further over it is:
/// about 4 s at +16%, 1.2 s at +30%, and almost at once at 400 V on a 230 V part.
Stress? _overvoltage(double volts, double rated) {
  if (rated <= 0 || volts <= rated * 1.15) return null;
  final seconds = (1.2 * math.pow(0.3 / (volts / rated - 1), 2)).clamp(0.3, 30.0).toDouble();
  return Stress(seconds, DamageCause.overvoltage, volts: volts, rated: rated);
}

/// Which way a device suffers off-frequency supply: iron cores and rotors care, resistive loads do not.
String? _frequencyClass(DeviceDef def) {
  if (def.kind == 'motor3' || def.rotor != null) return 'rotor';
  if (def.kind == 'coil' || def.isTimer) return 'coil';
  if (def.kind == 'psu' || def.kind == 'plc' || def.kind == 'hmi') return 'electronics';
  return null;
}

/// Rated for 50/60 Hz, tolerated from 45 to 65 Hz.
/// Lower: an inductor's reactance falls with frequency, so the current climbs and the winding overheats.
/// Higher: a motor overspeeds and flies apart, and a coil's iron heats from eddy losses. Electronics rectify the
/// supply first, so high frequency does them no harm, but very low frequency overloads their input capacitors.
Stress? _frequency(String? kind, double hertz, double volts) {
  if (kind == null || hertz <= 0 || volts <= 0 || (hertz >= 45 && hertz <= 65)) return null;
  double? seconds;
  if (hertz < 45) {
    final off = (45 - hertz) / 45;
    seconds = kind == 'electronics' ? (6 / off).clamp(1.5, 60.0) : (2 / off).clamp(0.6, 40.0);
  } else {
    final off = (hertz - 65) / 65;
    if (kind == 'rotor') seconds = (1.5 / off).clamp(0.8, 40.0);
    if (kind == 'coil') seconds = (5 / off).clamp(2.0, 60.0);
  }
  if (seconds == null) return null;
  return Stress(seconds, hertz < 45 ? DamageCause.lowFrequency : DamageCause.highFrequency, volts: volts, hertz: hertz);
}

/// What a battery holder gives: its cells in series, a cell put in backwards counting against the others; nothing
/// while any slot is empty, as the series chain is broken.
double batteryHolderVolts(Project project, Map<String, DeviceDef> defs, PlacedDevice holder) {
  final slots = defs[holder.defId]!.batterySlots;
  if (slots == null) return 0;
  final cells = <int, PlacedDevice>{
    for (final cell in project.devices)
      if ((cell.data['mounted_on'] as num?)?.toInt() == holder.id && cell.data['slot'] != null) (cell.data['slot'] as num).toInt(): cell,
  };
  if (cells.length < slots.length) return 0;
  var volts = 0.0;
  for (final cell in cells.values) {
    final v = defs[cell.defId]!.dcVolts;
    volts += cell.data['flipped'] == true ? -v : v;
  }
  return volts;
}

/// The contactor-to-relay connections of overload relays plugged under a contactor: its 2/4/6 terminals carry
/// straight on into the relay's 1/3/5 pins, with no wire drawn, as in a real starter.
Iterable<(String, String)> seatedLinks(Project project) sync* {
  for (final tor in project.devices) {
    final contactor = (tor.data['seated_on'] as num?)?.toInt();
    if (contactor == null) continue;
    yield ('$contactor:2', '${tor.id}:1');
    yield ('$contactor:4', '${tor.id}:3');
    yield ('$contactor:6', '${tor.id}:5');
  }
}

/// Currents and power read from the solved network: per wire, per contact (pole), per load.
class _Readout {
  _Readout(this.project, this.defs, this.nets) {
    final net = nets.network;
    for (final e in net.elements) {
      final parts = net.currentOf(e);
      var amps = Network.rms(parts);
      // What leaks through the solver's tiny conductance to earth is not a current anyone would measure.
      if (amps < 1e-4) amps = 0;
      final key = e.key.split(':');
      switch (key[0]) {
        case 'w':
          wireAmps[int.parse(key[1])] = amps * _direction(net, e, parts);
        case 'p':
          final device = int.parse(key[1]);
          final pole = key.sublist(2).join(':');
          final poles = _poles.putIfAbsent(device, () => {});
          poles[pole] = (poles[pole] ?? 0) + amps;
          // The power a pole passes on, from the line side: its voltage to earth times its current.
          _watts[device] = (_watts[device] ?? 0) + _power(net.between(e.a, Network.earth), parts).abs();
        case 'l':
          final device = int.parse(key[1]);
          loadWatts[device] = (loadWatts[device] ?? 0) + _power(net.between(e.a, e.b), parts);
          loadAmps[device] = (loadAmps[device] ?? 0) + amps;
        case 'm':
          final device = int.parse(key[1]);
          if (key[3] == 's') loadWatts[device] = (loadWatts[device] ?? 0) + _power(net.between(e.a, net.find('$device:${const ['U2', 'V2', 'W2'][int.parse(key[2])]}') ?? e.b), parts);
          if (key[3] == 'r') {
            // Air-gap power 3 |I2|² R2/s, one winding at a time: the electromagnetic torque.
            final slip = double.parse(key.sublist(4).join(':'));
            _airGap[device] = (_airGap[device] ?? 0) + amps * amps * e.z.r * (slip < 0 ? -1 : 1) * (slip.abs() < 1e-9 ? 0 : 1);
          }
      }
    }
    for (final s in net.sources) {
      final key = s.key.split(':');
      if (key[0] != 'ac' && key[0] != 'dc') continue;
      final parts = net.sourceCurrent(s);
      var amps = Network.rms(parts);
      if (amps < 1e-4) amps = 0;
      final device = int.parse(key[1]);
      final pole = key.length > 2 ? key[2] : 'DC';
      final poles = _poles.putIfAbsent(device, () => {});
      poles[pole] = (poles[pole] ?? 0) + amps;
      _watts[device] = (_watts[device] ?? 0) + _power(net.between(s.a, s.b), parts);
    }
    for (final device in project.devices) {
      final def = defs[device.defId]!;
      if (def.kind != 'motor3') continue;
      // Line current: what the supply cables bring into U1, V1 and W1. Links between the motor's own terminals (a
      // star or delta bridge) are inside its terminal box, so star and delta both come out right.
      final own = {for (final t in def.terminals) net.find('${device.id}:${t.id}')}..remove(null);
      var line = 0.0;
      for (final t in const ['U1', 'V1', 'W1']) {
        final node = net.find('${device.id}:$t');
        if (node == null) continue;
        final total = <double, Cx>{};
        for (final e in net.elements) {
          if (e.a != node && e.b != node) continue;
          final other = e.a == node ? e.b : e.a;
          if (own.contains(other) || e.key.startsWith('m:${device.id}:')) continue;
          net.currentOf(e).forEach((hz, i) => total[hz] = (total[hz] ?? Cx.zero) + (e.a == node ? i : -i));
        }
        line = math.max(line, Network.rms(total));
      }
      loadAmps[device.id] = line < 1e-4 ? 0 : line;
      final motor = InductionMotor.of(device, def);
      final gap = _airGap[device.id];
      // Summed over the three windings, so against three times one winding's rated air-gap power.
      if (gap != null) torque[device.id] = gap / (3 * motor.ratedAirGapPerWinding);
    }
    // A meter's current is what passes through its current transformer terminal: half of what the wires there carry.
    for (final device in project.devices) {
      final def = defs[device.defId]!;
      final meter = def.meter;
      if (meter == null || !def.terminals.any((t) => t.id == 'CT')) continue;
      final ct = net.find('${device.id}:CT');
      if (ct == null) continue;
      var sum = 0.0;
      Map<double, Cx>? first;
      for (final e in net.elements) {
        if (e.a != ct && e.b != ct) continue;
        final parts = net.currentOf(e);
        sum += Network.rms(parts);
        first ??= e.a == ct ? parts : {for (final p in parts.entries) p.key: -p.value};
      }
      _meterAmps[device.id] = sum / 2;
      final a = net.find('${device.id}:${meter['a']}'), b = net.find('${device.id}:${meter['b']}');
      if (first != null && a != null && b != null) _meterWatts[device.id] = _power(net.between(a, b), first).abs();
    }
  }

  final Project project;
  final Map<String, DeviceDef> defs;
  final _Nets nets;

  /// Signed current per wire id, positive from the wire's end a to end b (for AC: the way the power flows).
  final Map<int, double> wireAmps = {};

  /// Current per contact, so each pole of a multi-pole device is counted on its own.
  final Map<int, Map<String, double>> _poles = {};
  final Map<int, double> _watts = {};
  final Map<int, double> _airGap = {};

  /// Per unit of rated torque.
  final Map<int, double> torque = {};
  final Map<int, double> _meterAmps = {};
  final Map<int, double> _meterWatts = {};
  final Map<int, double> loadAmps = {};
  final Map<int, double> loadWatts = {};

  /// Real power from a voltage and a current given per frequency.
  static double _power(Map<double, Cx> volts, Map<double, Cx> amps) {
    var p = 0.0;
    amps.forEach((hz, i) {
      final v = volts[hz] ?? Cx.zero;
      p += hz == 0 ? v.re * i.re : (v * i.conj).re;
    });
    return p;
  }

  /// +1 when current (DC) or power (AC) goes from the element's a to its b, -1 the other way.
  static double _direction(Network net, NetElement e, Map<double, Cx> parts) {
    final dc = parts[0]?.re ?? 0;
    var ac = 0.0;
    parts.forEach((hz, i) {
      if (hz != 0) ac += (net.volt(e.a, hz) * i.conj).re;
    });
    final useDc = dc.abs() >= Network.rms({for (final p in parts.entries) if (p.key != 0) p.key: p.value});
    return (useDc ? dc : ac) < 0 ? -1 : 1;
  }

  /// The largest current through any one pole of a device (or through a meter's current transformer).
  double currentOf(int device) {
    final meter = _meterAmps[device];
    if (meter != null) return meter;
    final poles = _poles[device];
    if (poles == null || poles.isEmpty) return 0;
    return poles.values.reduce((a, b) => a > b ? a : b);
  }

  double wattsThrough(int device) => _meterWatts[device] ?? _watts[device] ?? 0;

  /// Each pole's current, for device programs to read.
  Map<int, Map<String, double>> get poles => {for (final e in _poles.entries) e.key: Map.of(e.value)};
}

class _MotorResult {
  const _MotorResult(this.state, {this.singlePhasing = false, this.unconnected = false, this.isStar = false});

  final String state;
  final bool singlePhasing;
  final bool unconnected;
  final bool isStar;
}

/// Union-find over terminals for one set of device states.
class _Nets {
  _Nets._(this._project, this._defs, this._states, this._scripts, this._rotors, this._reactive, this._dt);

  final Map<int, double>? _rotors;
  final Map<int, double> _reactive;
  final double _dt;
  final Project _project;
  final Map<String, DeviceDef> _defs;
  final Map<int, String> _states;
  final Map<int, ScriptFrame> _scripts;
  Network? _network;

  /// The largest current through any of a device's closed poles, in amperes.
  double poleCurrent(int device) {
    var best = 0.0;
    for (final e in network.elements) {
      if (!e.key.startsWith('p:$device:')) continue;
      best = math.max(best, Network.rms(network.currentOf(e)));
    }
    return best;
  }

  /// What goes out through a device's poles and does not come back through them: the sum of the pole currents, each
  /// taken from its supply side. Zero for a healthy circuit; a fault to earth beyond the device makes it large.
  double residualCurrent(int device) {
    final total = <double, Cx>{};
    for (final e in network.elements) {
      if (!e.key.startsWith('p:$device:')) continue;
      network.currentOf(e).forEach((hz, i) => total[hz] = (total[hz] ?? Cx.zero) + i);
    }
    final value = Network.rms(total);
    return value < 1e-4 ? 0 : value;
  }

  /// The circuit as a network of impedances and sources, solved on first use. Searching for a breaker to trip only
  /// needs the topology, so it never pays for this.
  Network get network => _network ??= (_NetworkBuilder(_project, _defs, _states, _scripts, this, _rotors, _reactive, _dt).build()..solve());

  final Map<String, String> _parent = {};
  final Map<String, Set<String>> _labels = {};
  final Map<String, double> _phaseVolts = {};
  double _hertz = 50;

  /// The frequency of lines a device program puts out, which need not be the mains frequency.
  final Map<String, double> _lineHertz = {};

  /// A device program's output labels its nets. Its AC lines are named for the device ("L1~7"), so they never merge
  /// with the mains phases: tying one to the mains is a short, as it would be.
  void _addScriptOutput(int id, ScriptOutput out) {
    final t = out.terminals;
    if (out.volts == 0 || t.isEmpty) return;
    void label(String terminal, String name) => _labels.putIfAbsent(_find('$id:$terminal'), () => {}).add(name);
    if (out.hertz <= 0) {
      final volts = out.volts.abs();
      final positive = out.volts > 0 ? 0 : 1;
      if (positive < t.length) label(t[positive], dcPlusLabel(volts));
      if (1 - positive < t.length) label(t[1 - positive], 'DC-');
      return;
    }
    final lines = t.length >= 3 ? 3 : 1;
    // Three terminals carry line-to-line volts, scaled by the solver's 400/230 ratio so the reading comes back exact.
    final phase = lines == 3 ? out.volts.abs() * 230 / 400 : out.volts.abs();
    for (var i = 0; i < lines; i++) {
      final name = 'L${i + 1}~$id';
      label(t[i], name);
      _phaseVolts[name] = phase;
      _lineHertz[name] = out.hertz;
    }
    if (t.length > lines) label(t[lines], 'N');
  }

  double _hertzOf(String line) => _lineHertz[line] ?? _hertz;

  factory _Nets.build(Project project, Map<String, DeviceDef> defs, Map<int, String> states,
      [Map<int, ScriptFrame> scripts = const {}, Map<int, double>? rotors, Map<int, double> reactive = const {}, double dt = 1e-3]) {
    final nets = _Nets._(project, defs, states, scripts, rotors, reactive, dt);
    for (final wire in project.wires) {
      nets._union(wire.a.key, wire.b.key);
    }
    for (final (a, b) in seatedLinks(project)) {
      nets._union(a, b);
    }
    for (final device in project.devices) {
      final def = defs[device.defId]!;
      final state = states[device.id];
      for (final contact in def.contacts) {
        if (contact.closedIn.contains(state)) nets._union('${device.id}:${contact.a}', '${device.id}:${contact.b}');
      }
      if (def.kind == 'plc') {
        final bits = plcBits(state);
        for (final name in def.plcOutputs) {
          final (a, b) = plcOutputTerminals(def, name);
          if (bits.contains(name)) nets._union('${device.id}:$a', '${device.id}:$b');
        }
      }
      final frame = scripts[device.id];
      if (frame != null && state != kExploded) {
        for (final (a, b) in frame.closed) {
          nets._union('${device.id}:$a', '${device.id}:$b');
        }
      }
    }
    for (final device in project.devices) {
      final frame = scripts[device.id];
      if (frame != null && states[device.id] != kExploded) {
        for (final out in frame.outputs) {
          nets._addScriptOutput(device.id, out);
        }
      }
      final def = defs[device.defId]!;
      if (def.kind == 'psu' && states[device.id] != 'on') continue;
      if (states[device.id] == kExploded) continue;
      // A cell in a holder supplies through the holder.
      if (def.isBattery && device.data['mounted_on'] != null) continue;
      double? holder;
      if (def.batterySlots != null) {
        holder = batteryHolderVolts(project, defs, device);
        if (holder == 0) continue;
      }
      def.outputs.forEach((terminal, given) {
        var label = given;
        // More cells backwards than forwards: the holder's polarity is reversed.
        if (holder != null && holder < 0) label = given == 'DC+' ? 'DC-' : 'DC+';
        if (label == 'DC+') {
          // Each DC supply's positive is labelled with its voltage, so 12, 24 and 48 V nets stay apart.
          final volts = holder?.abs() ?? (def.isAdjustable ? device.number('voltage', def.dcVolts) : def.dcVolts);
          if (volts <= 0) return;
          label = dcPlusLabel(volts);
        }
        nets._labels.putIfAbsent(nets._find('${device.id}:$terminal'), () => {}).add(label);
        if (label.startsWith('L')) {
          nets._phaseVolts[label] = def.isAdjustable ? device.number('voltage', 230) : 230;
        }
      });
      if (def.isAdjustable) nets._hertz = device.number('frequency', 50);
    }
    return nets;
  }

  static const _ac = {'L1', 'L2', 'L3', 'N', 'PE'};

  bool _conflict(Set<String> labels) {
    if (labels.length < 2) return false;
    final lines = labels.where((l) => l.startsWith('L')).length;
    final positives = labels.where((l) => l.startsWith('DC+')).length;
    // Positive to negative, or two supplies at different voltages tied together.
    final dc = (positives >= 1 && labels.contains('DC-')) || positives >= 2;
    final mixed = labels.any(_ac.contains) && labels.any((l) => l.startsWith('DC'));
    final lineToNeutral = lines >= 1 && (labels.contains('N') || labels.contains('PE'));
    return lines >= 2 || dc || mixed || lineToNeutral;
  }

  bool get hasShort => _labels.values.any(_conflict);

  String _find(String key) {
    var current = key;
    while (true) {
      final parent = _parent[current];
      if (parent == null || parent == current) return current;
      current = parent;
    }
  }

  void _union(String first, String second) {
    final a = _find(first);
    final b = _find(second);
    if (a != b) _parent[a] = b;
  }

  /// The label on a terminal's net. N and PE together count as neutral, which is a normal TN bond.
  String? labelOf(int deviceId, String terminal) {
    final labels = _labels[_find('$deviceId:$terminal')];
    if (labels == null || labels.isEmpty) return null;
    if (_conflict(labels)) return 'short';
    return labels.contains('N') ? 'N' : labels.first;
  }

  /// The voltage between two terminals of a device, from the solved network: the real value, with the drops in
  /// cables and sources. AC is given as its RMS (and the frequency carrying most of it), DC signed.
  Reading voltage(int deviceId, String a, String b) {
    final net = network;
    final na = net.find('$deviceId:$a'), nb = net.find('$deviceId:$b');
    if (na == null || nb == null) return Reading.zero;
    return _reading(net.between(na, nb));
  }

  static Reading _reading(Map<double, Cx> parts) {
    final dc = parts[0]?.re ?? 0;
    var acSquares = 0.0, dominant = 0.0, largest = 0.0;
    parts.forEach((hz, v) {
      if (hz == 0) return;
      final m = v.abs;
      acSquares += m * m;
      if (m > largest) {
        largest = m;
        dominant = hz;
      }
    });
    final ac = math.sqrt(acSquares);
    if (ac >= 1 && ac >= dc.abs()) return Reading((ac * 10).roundToDouble() / 10, 'ac', dominant);
    if (dc.abs() >= 0.05) {
      final rounded = (dc * 100).roundToDouble() / 100;
      return Reading(rounded.abs(), 'dc', 0, rounded);
    }
    return Reading.zero;
  }

  /// The label-only voltage, kept for nets the network has no node for.
  // ignore: unused_element
  Reading _labelVoltage(int deviceId, String a, String b) => _between(labelOf(deviceId, a), labelOf(deviceId, b));

  Reading _between(String? a, String? b) {
    if (a == null || b == null || a == b || a == 'short' || b == 'short') return Reading.zero;
    final dcA = dcVoltsOf(a);
    final dcB = dcVoltsOf(b);
    if (dcA != null && dcB != null) return Reading((dcA - dcB).abs(), 'dc', 0, dcA - dcB);
    if (dcA != null || dcB != null) return Reading.zero;
    final lineA = a.startsWith('L');
    final lineB = b.startsWith('L');
    // Line voltage uses the nominal 400/230 ratio, so a standard supply reads exactly 400 V.
    if (lineA && lineB) return Reading(((_phaseVolts[a] ?? 230) * 400 / 230).roundToDouble(), 'ac', _hertzOf(a));
    if (lineA) return Reading(_phaseVolts[a] ?? 230, 'ac', _hertzOf(a));
    if (lineB) return Reading(_phaseVolts[b] ?? 230, 'ac', _hertzOf(b));
    return Reading.zero; // N to PE.
  }

  /// A terminal's voltage against neutral, or the DC supply's voltage.
  Reading toNeutral(int deviceId, String terminal) {
    final label = labelOf(deviceId, terminal);
    if (label == null || label == 'short' || label == 'N' || label == 'PE') return Reading.zero;
    final dc = dcVoltsOf(label);
    if (dc != null) return dc == 0 ? Reading.zero : Reading(dc, 'dc', 0, dc);
    final node = network.find('$deviceId:$terminal');
    if (node == null) return Reading.zero;
    return _reading(network.between(node, Network.earth));
  }

  /// Pulls in from a share of the rated voltage. Above rating it still works, and warns.
  bool ratedPowered(int deviceId, RatedPair rated, {double minRatio = 0.8}) {
    final reading = voltage(deviceId, rated.a, rated.b);
    return supplyMatches(rated, reading) && reading.volts >= rated.volts * minRatio;
  }

  bool isEarthed(int deviceId, String terminal) {
    final labels = _labels[_find('$deviceId:$terminal')];
    return labels != null && (labels.contains('PE') || labels.contains('N'));
  }

  _MotorResult motorState(int id) {
    String root(String terminal) => _find('$id:$terminal');
    // A drive's lines ("L1~7") turn a motor the same way as the mains phases they are named after.
    final phases = [for (final t in const ['U1', 'V1', 'W1']) labelOf(id, t)?.split('~').first];
    final lines = {for (final p in phases) if (p != null && p.startsWith('L')) p};
    final star = root('U2') == root('V2') && root('V2') == root('W2');
    final deltaA = root('U1') == root('W2') && root('V1') == root('U2') && root('W1') == root('V2');
    final deltaB = root('U1') == root('V2') && root('V1') == root('W2') && root('W1') == root('U2');
    final connected = star || deltaA || deltaB;
    if (lines.isEmpty) return const _MotorResult('stopped');
    if (!connected) return const _MotorResult('stopped', unconnected: true);
    if (lines.length < 3) return const _MotorResult('stopped', singlePhasing: true);
    const forward = [
      ['L1', 'L2', 'L3'],
      ['L2', 'L3', 'L1'],
      ['L3', 'L1', 'L2'],
    ];
    final isForward = forward.any((order) => order[0] == phases[0] && order[1] == phases[1] && order[2] == phases[2]);
    return _MotorResult(isForward ? 'run_fwd' : 'run_rev', isStar: star);
  }

  Map<String, String> potentials(Project project, Map<String, DeviceDef> defs) {
    final result = <String, String>{};
    for (final device in project.devices) {
      for (final terminal in defs[device.defId]!.terminals) {
        final label = labelOf(device.id, terminal.id);
        // The screen colours a drive's lines like the mains phases they stand for.
        if (label != null) result['${device.id}:${terminal.id}'] = label.split('~').first;
      }
    }
    return result;
  }
}

/// The two terminals a PLC output relay switches: Q1A and Q1B on the starter PLC, Q1.1 and Q1.2 on a Siemens LOGO.
(String, String) plcOutputTerminals(DeviceDef def, String output) {
  final pair = def.plcOutputPair(output);
  if (pair != null && pair.length == 2) return (pair[0], pair[1]);
  if (def.terminals.any((t) => t.id == '$output.1')) return ('$output.1', '$output.2');
  return ('${output}A', '${output}B');
}

/// Turns a project into a [Network]: a node per terminal, wires as copper, closed contacts as contact resistance,
/// loads, resistors and windings as impedances, and supplies as sources with an internal impedance.
class _NetworkBuilder {
  _NetworkBuilder(this.project, this.defs, this.states, this.scripts, this.nets, this.rotors, this.reactive, this.dt);

  final Map<int, double>? rotors;
  final Map<int, double> reactive;
  final double dt;

  final Project project;
  final Map<String, DeviceDef> defs;
  final Map<int, String> states;
  final Map<int, ScriptFrame> scripts;
  final _Nets nets;
  final net = Network();

  /// Copper resistivity in ohm mm² per metre (at 20 °C).
  static const double copper = 0.0175;

  /// A closed contact, a jumper, a clip-on link.
  static const Impedance contact = Impedance(0.001);
  static const Impedance link = Impedance(0.0002);

  /// The mains as seen from the panel: about 5 kA of fault current on 230 V.
  static const Impedance mains = Impedance(0.02, 0.04);

  int _n(int device, String terminal) => net.node('$device:$terminal');

  Network build() {
    for (final wire in project.wires) {
      final z = wire.isJumper ? link : Impedance(copper * _lengthM(wire) / (wire.gauge <= 0 ? 1.5 : wire.gauge));
      net.addElement(_n(wire.a.deviceId, wire.a.terminal), _n(wire.b.deviceId, wire.b.terminal), z, 'w:${wire.id}');
    }
    for (final (a, b) in seatedLinks(project)) {
      net.addElement(net.node(a), net.node(b), link, 's:$a');
    }
    for (final device in project.devices) {
      final def = defs[device.defId]!;
      final state = states[device.id];
      if (state == kExploded) continue;
      final id = device.id;
      for (final c in def.contacts) {
        if (c.closedIn.contains(state)) net.addElement(_n(id, c.a), _n(id, c.b), contact, 'p:$id:${c.a}');
      }
      if (def.kind == 'plc') {
        final bits = plcBits(state);
        for (final name in def.plcOutputs) {
          final (a, b) = plcOutputTerminals(def, name);
          if (bits.contains(name)) net.addElement(_n(id, a), _n(id, b), contact, 'p:$id:$name');
        }
      }
      final frame = scripts[id];
      if (frame != null) {
        for (final (a, b) in frame.closed) {
          net.addElement(_n(id, a), _n(id, b), contact, 'p:$id:$a-$b');
        }
        for (final (i, out) in frame.outputs.indexed) {
          _scriptOutput(id, i, out);
        }
      }
      _loads(device, def);
      _sources(device, def, state);
    }
    return net;
  }

  /// A wire's length: its route if it has one, otherwise the distance along the axes between its terminals.
  double _lengthM(Wire wire) {
    final length = wire.lengthM;
    if (length != null && length > 0) return length;
    final a = _point(wire.a), b = _point(wire.b);
    if (a == null || b == null) return 0.5;
    final points = [a, for (final p in wire.points ?? const <WirePoint>[]) (p.x, p.y), b];
    var px = 0.0;
    for (var i = 1; i < points.length; i++) {
      px += (points[i].$1 - points[i - 1].$1).abs() + (points[i].$2 - points[i - 1].$2).abs();
    }
    return math.max(px / DeviceDef.pxPerMm / 1000, 0.05);
  }

  (double, double)? _point(TerminalRef ref) {
    final device = project.devices.where((d) => d.id == ref.deviceId).firstOrNull;
    if (device == null) return null;
    final def = defs[device.defId]!;
    final terminal = def.terminals.where((t) => t.id == ref.terminal).firstOrNull;
    if (terminal == null) return null;
    final scale = device.number('scale', 1);
    return (device.x + terminal.x * def.width * scale, device.y + terminal.y * def.height * scale);
  }

  void _loads(PlacedDevice device, DeviceDef def) {
    final id = device.id;
    final rated = def.coil ?? def.load ?? def.input;
    if (rated != null && def.kind != 'resistor') {
      net.addElement(_n(id, rated.a), _n(id, rated.b), Impedance(def.impedance(device, rated)), 'l:$id:0');
    }
    switch (def.kind) {
      case 'resistor':
        final ohms = math.max(device.number('resistance', def.resistance), 1e-3);
        final (a, b) = def.resistorTerminals;
        net.addElement(_n(id, a), _n(id, b), Impedance(ohms), 'l:$id:0');
      case 'capacitor':
        final farads = device.number('capacitance_uf', def.farads * 1e6) * 1e-6;
        net.addCapacitor(_n(id, '+'), _n(id, '-'), farads, reactive[id] ?? 0, dt, 'l:$id:0');
      case 'inductor':
        final henries = device.number('inductance_mh', def.henries * 1e3) * 1e-3;
        final ohms = device.number('winding_ohms', def.resistance);
        net.addInductor(_n(id, '1'), _n(id, '2'), henries, ohms, reactive[id] ?? 0, dt, 'l:$id:0');
      case 'potentiometer':
        final ohms = math.max(device.number('resistance', def.resistance), 1e-3);
        final position = (device.number('position', 50) / 100).clamp(0.0, 1.0);
        net.addElement(_n(id, 'Z1'), _n(id, 'Signal'), Impedance(math.max(ohms * position, ohms * 1e-4)), 'l:$id:0');
        net.addElement(_n(id, 'Signal'), _n(id, 'Z2'), Impedance(math.max(ohms * (1 - position), ohms * 1e-4)), 'l:$id:1');
      case 'motor3':
        final motor = InductionMotor.of(device, def);
        final running = nets.motorState(id);
        final slip = motor.slipFor(running.state, running.singlePhasing, rotors?[id], _supplyHertz(id));
        for (final (k, (a, b)) in const [('U1', 'U2'), ('V1', 'V2'), ('W1', 'W2')].indexed) {
          // Stator, then the air gap: the magnetising branch beside the rotor, whose resistance grows as slip falls.
          final gap = net.node('$id:~gap$k');
          net.addElement(_n(id, a), gap, motor.stator, 'm:$id:$k:s');
          net.addElement(gap, _n(id, b), motor.magnetising, 'm:$id:$k:m');
          net.addElement(gap, _n(id, b), motor.rotor(slip), 'm:$id:$k:r:$slip');
        }
    }
  }

  /// The frequency feeding a motor's U1, from its label (mains, or a drive's own lines).
  double _supplyHertz(int id) {
    final label = nets.labelOf(id, 'U1');
    if (label == null || !label.startsWith('L')) return 50;
    return nets._hertzOf(label);
  }

  void _sources(PlacedDevice device, DeviceDef def, String? state) {
    final id = device.id;
    if (def.outputs.isEmpty) return;
    if (def.kind == 'psu' && state != 'on') return;
    if (def.isBattery && device.data['mounted_on'] != null) return;
    double? holder;
    if (def.batterySlots != null) {
      holder = batteryHolderVolts(project, defs, device);
      if (holder == 0) return;
    }
    final byLabel = <String, List<String>>{};
    def.outputs.forEach((terminal, label) => byLabel.putIfAbsent(label, () => []).add(terminal));
    // Terminals that share a label (DC+1 and DC+2) are joined inside the device.
    byLabel.forEach((_, terminals) {
      for (var i = 1; i < terminals.length; i++) {
        net.addElement(_n(id, terminals[0]), _n(id, terminals[i]), link, 'i:$id:${terminals[i]}');
      }
    });
    final positive = byLabel['DC+']?.first, negative = byLabel['DC-']?.first;
    if (positive != null && negative != null) {
      final volts = holder ?? (def.isAdjustable ? device.number('voltage', def.dcVolts) : def.dcVolts);
      // An adjustable supply turned down to 0 V still holds its output terminals together through its output stage.
      if (volts == 0 && !def.isAdjustable) return;
      // Cells have a few tenths of an ohm each; electronic supplies far less.
      final internal = def.isBattery ? 0.15 : (holder != null ? 0.15 * def.batterySlots!.length : 0.02);
      net.addSource(_n(id, positive), _n(id, negative), Cx(volts), 0, Impedance(internal), 'dc:$id');
      return;
    }
    final neutral = byLabel['N']?.first;
    final reference = neutral == null ? Network.earth : _n(id, neutral);
    // The supply's neutral (and earth) are bonded to earth at the source, as in a TN system.
    if (neutral != null) net.addElement(_n(id, neutral), Network.earth, contact, 'b:$id:N');
    final pe = byLabel['PE']?.first;
    if (pe != null) net.addElement(_n(id, pe), Network.earth, contact, 'b:$id:PE');
    final lines = [for (final l in const ['L1', 'L2', 'L3']) if (byLabel.containsKey(l)) l];
    final threePhase = lines.length == 3;
    final phase = def.isAdjustable ? device.number('voltage', 230) : (threePhase ? 400 / math.sqrt(3) : 230.0);
    final hertz = def.isAdjustable ? device.number('frequency', 50) : 50.0;
    for (final line in lines) {
      final angle = switch (line) { 'L2' => -120.0, 'L3' => 120.0, _ => 0.0 };
      net.addSource(_n(id, byLabel[line]!.first), reference, Cx.polar(phase, angle), hertz, mains, 'ac:$id:$line');
    }
  }

  /// A programmed device's output: DC between its first two terminals, or AC on one line, line and neutral, or three
  /// lines (with an optional neutral) whose order sets the rotation.
  void _scriptOutput(int id, int index, ScriptOutput out) {
    final t = out.terminals;
    if (out.volts == 0 || t.isEmpty) return;
    if (out.hertz <= 0) {
      final minus = t.length > 1 ? _n(id, t[1]) : Network.earth;
      net.addSource(_n(id, t[0]), minus, Cx(out.volts), 0, const Impedance(0.02), 'so:$id:$index');
      return;
    }
    if (t.length >= 3) {
      final star = t.length >= 4 ? _n(id, t[3]) : net.node('$id:~star$index');
      final phase = out.volts.abs() / math.sqrt(3);
      for (var i = 0; i < 3; i++) {
        net.addSource(_n(id, t[i]), star, Cx.polar(phase, -120.0 * i), out.hertz, const Impedance(0.05, 0.05), 'so:$id:$index:$i');
      }
      return;
    }
    final back = t.length == 2 ? _n(id, t[1]) : Network.earth;
    net.addSource(_n(id, t[0]), back, Cx(out.volts.abs()), out.hertz, const Impedance(0.05, 0.05), 'so:$id:$index');
  }
}

/// A three-phase induction motor as its per-phase equivalent circuit, scaled to its rating.
///
/// Each winding is R1 + jX1 in series with the air gap, where the magnetising reactance Xm sits beside the rotor
/// branch R2/s + jX2. The per-unit values are typical of small industrial motors: about 5 times rated current and
/// 1.7 times rated torque at standstill, rated current at 6 % slip with a power factor near 0.87. The windings are
/// rated for 400 V, so the motor runs in delta on a 400 V supply and in star (at a third of the power) on the same.
class InductionMotor {
  InductionMotor._(this.base);

  factory InductionMotor.of(PlacedDevice device, DeviceDef def) {
    final power = device.number('power_w', def.ratedPower ?? 2200);
    // Rated winding current at efficiency and power factor 0.85, and the base impedance it gives on 400 V.
    final phaseAmps = power / (3 * 400 * 0.85 * 0.85);
    // Scaled so the motor draws exactly its rated current at rated slip.
    return InductionMotor._(400 / phaseAmps / _ratedImpedancePu);
  }

  static const double r1 = 0.04, x1 = 0.09, x2 = 0.09, xm = 2.5, r2 = 0.06;

  /// Rated slip: where the rotor branch's resistance R2/s is 1 per unit.
  static const double ratedSlip = r2;

  /// Base impedance per winding, in ohms.
  final double base;

  Impedance get stator => Impedance(r1 * base, x1 * base);
  Impedance get magnetising => Impedance(0, xm * base);
  Impedance rotor(double slip) => Impedance(r2 * base / _clampSlip(slip), x2 * base);

  static double _clampSlip(double s) => s.abs() < 1e-3 ? (s < 0 ? -1e-3 : 1e-3) : s;

  /// The air-gap power of one winding at rated slip on 400 V, in watts: the reference for torque per unit.
  double get ratedAirGapPerWinding {
    final i2 = 400 / base * _rotorCurrentPu(ratedSlip);
    return i2 * i2 * r2 * base / ratedSlip;
  }

  /// The slip to use: from the rotor's speed when known, otherwise rated slip for a motor with three phases (the
  /// steady state) and a standstill for one missing a phase, which cannot start.
  double slipFor(String state, bool singlePhasing, double? speed, double hertz) {
    final direction = state == 'run_fwd' ? 1.0 : (state == 'run_rev' ? -1.0 : 0.0);
    final sync = hertz / 50;
    if (speed == null) {
      if (singlePhasing || direction == 0) return 1;
      return ratedSlip;
    }
    if (direction == 0 || sync <= 0) {
      // A pulsating field (one phase missing) drives a turning rotor along at its own speed, and a still one not at all.
      return speed.abs() < 0.01 ? 1 : math.max(ratedSlip, 1 - speed.abs());
    }
    return (direction * sync - speed) / (direction * sync);
  }

  /// Torque at slip [s] on rated voltage, per unit of rated torque. Positive drives the rotor along the field.
  static double torquePu(double s) {
    final i2 = _rotorCurrentPu(s);
    final rated = _rotorCurrentPu(ratedSlip);
    return i2 * i2 * (r2 / _clampSlip(s)) / (rated * rated * (r2 / ratedSlip));
  }

  static double get _ratedImpedancePu => _impedancePu(ratedSlip).abs;

  static Cx _impedancePu(double s) {
    final rotorBranch = Cx(r2 / _clampSlip(s), x2);
    final gap = const Cx(1) / (const Cx(1) / rotorBranch + const Cx(1) / const Cx(0, xm));
    return const Cx(r1, x1) + gap;
  }

  /// Rotor current per unit of voltage over base impedance: 1 V across impedances of r1, x1 ... ohms.
  static double _rotorCurrentPu(double s) {
    final i1 = const Cx(1) / _impedancePu(s);
    final gapVoltage = const Cx(1) - i1 * const Cx(r1, x1);
    return (gapVoltage / Cx(r2 / _clampSlip(s), x2)).abs;
  }
}
