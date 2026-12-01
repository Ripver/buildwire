import 'dart:math' as math;

/// A complex number, for AC phasors (RMS magnitude and phase) and impedances.
class Cx {
  const Cx(this.re, [this.im = 0]);

  factory Cx.polar(double magnitude, double degrees) {
    final r = degrees * math.pi / 180;
    return Cx(magnitude * math.cos(r), magnitude * math.sin(r));
  }

  static const zero = Cx(0);

  final double re;
  final double im;

  Cx operator +(Cx o) => Cx(re + o.re, im + o.im);
  Cx operator -(Cx o) => Cx(re - o.re, im - o.im);
  Cx operator -() => Cx(-re, -im);
  Cx operator *(Cx o) => Cx(re * o.re - im * o.im, re * o.im + im * o.re);
  Cx scale(double k) => Cx(re * k, im * k);

  Cx operator /(Cx o) {
    final d = o.re * o.re + o.im * o.im;
    return Cx((re * o.re + im * o.im) / d, (im * o.re - re * o.im) / d);
  }

  Cx get conj => Cx(re, -im);
  double get abs => math.sqrt(re * re + im * im);
  bool get isZero => re == 0 && im == 0;

  /// Phase in degrees.
  double get angle => math.atan2(im, re) * 180 / math.pi;

  @override
  String toString() => '${re.toStringAsFixed(4)}${im >= 0 ? '+' : '-'}${im.abs().toStringAsFixed(4)}j';
}

/// An impedance that may depend on frequency: R, plus a reactance given at 50 Hz that scales with frequency
/// (positive for inductive). At 0 Hz (DC) only R is left.
class Impedance {
  const Impedance(this.r, [this.x50 = 0]);

  final double r;
  final double x50;

  Cx at(double hertz) => Cx(r, x50 * hertz / 50);
}

/// A passive two-terminal element: a wire, a closed contact, a load, a resistor, a winding.
class NetElement {
  NetElement(this.a, this.b, this.z, this.key, {this.farads = 0, this.henries = 0, this.previous = 0, this.dt = 0});

  final int a;
  final int b;
  final Impedance z;

  /// A capacitor (in series with [z]'s resistance) or an inductor. In AC they are reactances. For DC they are
  /// stepped in time by backward Euler over [dt] seconds, from [previous]: the capacitor's voltage or the
  /// inductor's current at the end of the last step.
  final double farads;
  final double henries;
  final double previous;
  final double dt;

  bool get isCapacitor => farads > 0;
  bool get isInductor => henries > 0;

  /// The element's impedance at [hertz] (AC only for capacitors and inductors).
  Cx impedanceAt(double hertz) {
    var z = this.z.at(hertz);
    final w = 2 * math.pi * hertz;
    if (isInductor) z = z + Cx(0, w * henries);
    if (isCapacitor) z = z + Cx(0, -1 / (w * farads));
    return z;
  }

  /// What the element is, for reading its current back: `w:wire`, `p:device:pole`, `l:device:n` and so on.
  final String key;
}

/// An ideal voltage source with an internal impedance (a Thévenin source), from [b] to [a]: [a] is [v] above [b].
/// Its frequency sets which solution it belongs to; 0 is DC.
class NetSource {
  NetSource(this.a, this.b, this.v, this.hertz, this.z, this.key);

  final int a;
  final int b;

  /// RMS phasor for AC; the signed voltage (imaginary part 0) for DC.
  final Cx v;
  final double hertz;
  final Impedance z;
  final String key;
}

/// A linear network solved by nodal analysis, once per frequency present, and the results added (superposition).
///
/// Node -1 is the reference (earth). Every other node also leaks to earth through [gmin], so a part of the network
/// that touches nothing else (an isolated DC supply, a loose wire) still has defined voltages. Sources are turned
/// into Norton equivalents, so their internal impedance limits a short circuit to a finite fault current, and the
/// nodal admittance matrix stays diagonally dominant: it is solved without pivoting.
class Network {
  static const double gmin = 1e-9;
  static const int earth = -1;

  final Map<String, int> _nodes = {};
  final List<NetElement> elements = [];
  final List<NetSource> sources = [];
  final Map<double, List<Cx>> _volts = {};

  /// The node for [key], made on first use. 'E' is earth.
  int node(String key) => key == 'E' ? earth : _nodes.putIfAbsent(key, () => _nodes.length);

  int? find(String key) => key == 'E' ? earth : _nodes[key];

  int get nodeCount => _nodes.length;

  void addElement(int a, int b, Impedance z, String key) {
    if (a == b) return;
    elements.add(NetElement(a, b, z, key));
  }

  /// A capacitor of [farads] that held [volts] (a to b) at the end of the last step, which lasted [dt] seconds.
  void addCapacitor(int a, int b, double farads, double volts, double dt, String key, {double esr = 0.01}) {
    if (a == b) return;
    elements.add(NetElement(a, b, Impedance(esr), key, farads: farads, previous: volts, dt: dt));
  }

  /// An inductor of [henries] with winding resistance [r], that carried [amps] (a to b) at the end of the last step.
  void addInductor(int a, int b, double henries, double r, double amps, double dt, String key) {
    if (a == b) return;
    elements.add(NetElement(a, b, Impedance(r), key, henries: henries, previous: amps, dt: dt));
  }

  void addSource(int a, int b, Cx v, double hertz, Impedance z, String key) => sources.add(NetSource(a, b, v, hertz, z, key));

  /// The frequencies with at least one source.
  Iterable<double> get frequencies => _volts.keys;

  void solve() {
    _volts.clear();
    final groups = <double, List<NetSource>>{};
    for (final s in sources) {
      if (s.v.isZero) continue;
      groups.putIfAbsent(s.hertz, () => []).add(s);
    }
    // A charged capacitor or a current-carrying inductor drives the DC network even with no DC source.
    if (elements.any((e) => (e.isCapacitor || e.isInductor) && e.previous != 0)) groups.putIfAbsent(0, () => []);
    final n = _nodes.length;
    for (final entry in groups.entries) {
      final hz = entry.key;
      final rows = List.generate(n, (_) => <int, Cx>{});
      final rhs = List.filled(n, Cx.zero);
      void stamp(int a, int b, Cx y) {
        if (a >= 0) rows[a][a] = (rows[a][a] ?? Cx.zero) + y;
        if (b >= 0) rows[b][b] = (rows[b][b] ?? Cx.zero) + y;
        if (a >= 0 && b >= 0) {
          rows[a][b] = (rows[a][b] ?? Cx.zero) - y;
          rows[b][a] = (rows[b][a] ?? Cx.zero) - y;
        }
      }

      for (var i = 0; i < n; i++) {
        rows[i][i] = (rows[i][i] ?? Cx.zero) + const Cx(gmin);
      }
      for (final e in elements) {
        if (hz == 0 && (e.isCapacitor || e.isInductor)) {
          final (g, source) = _companion(e);
          stamp(e.a, e.b, Cx(g));
          // The companion current source pushes [source] amperes into a (and out of b).
          if (e.a >= 0) rhs[e.a] = rhs[e.a] + Cx(source);
          if (e.b >= 0) rhs[e.b] = rhs[e.b] - Cx(source);
          continue;
        }
        stamp(e.a, e.b, const Cx(1) / _safe(e.impedanceAt(hz)));
      }
      // Every source is in the network as its internal impedance; only this frequency's sources drive it.
      for (final s in sources) {
        final y = const Cx(1) / _safe(s.z.at(hz));
        stamp(s.a, s.b, y);
        if (s.hertz != hz || s.v.isZero) continue;
        final current = s.v * y;
        if (s.a >= 0) rhs[s.a] = rhs[s.a] + current;
        if (s.b >= 0) rhs[s.b] = rhs[s.b] - current;
      }
      _volts[hz] = _solveSparse(rows, rhs);
    }
  }

  static Cx _safe(Cx z) => z.abs < 1e-9 ? const Cx(1e-9) : z;

  /// Backward Euler for DC: a capacitor is a conductance C/dt with a source holding its last voltage; an inductor a
  /// conductance dt/L with a source carrying its last current. Each in series with its resistance, folded in as a
  /// Norton equivalent. Returns the conductance and the source current into a.
  static (double, double) _companion(NetElement e) {
    final dt = e.dt <= 0 ? 1e-6 : e.dt;
    final r = math.max(e.z.r, 1e-6);
    if (e.isCapacitor) {
      // Series R and the capacitor's companion (G = C/dt, holding V0): Thévenin V0 behind R + dt/C.
      final rTotal = r + dt / e.farads;
      return (1 / rTotal, e.previous / rTotal);
    }
    // Inductor: Norton I0 in parallel with dt/L, in series with R, folded into one conductance and source.
    final gL = dt / e.henries;
    final g = 1 / (r + 1 / gL);
    return (g, -e.previous * g / gL);
  }

  /// A capacitor's voltage or an inductor's current at the end of this step (DC part), to carry into the next.
  double stateAfter(NetElement e) {
    final v = volt(e.a, 0) - volt(e.b, 0);
    if (e.isCapacitor) {
      final i = currentOf(e)[0]?.re ?? 0;
      // The capacitor's own voltage is the terminal voltage less the drop across its series resistance.
      return v.re - i * e.z.r;
    }
    if (e.isInductor) return currentOf(e)[0]?.re ?? e.previous;
    return 0;
  }

  /// Gaussian elimination in minimum-degree order on a sparse, diagonally dominant matrix.
  static List<Cx> _solveSparse(List<Map<int, Cx>> rows, List<Cx> rhs) {
    final n = rows.length;
    final done = List.filled(n, false);
    final order = <int>[];
    final pivots = <int, Map<int, Cx>>{};
    for (var step = 0; step < n; step++) {
      var p = -1, best = 1 << 30;
      for (var i = 0; i < n; i++) {
        if (!done[i] && rows[i].length < best) {
          best = rows[i].length;
          p = i;
        }
      }
      done[p] = true;
      order.add(p);
      final row = rows[p];
      final diag = row[p]!;
      for (final i in row.keys.toList()) {
        if (i == p) continue;
        final target = rows[i];
        final a = target.remove(p);
        if (a == null) continue;
        final factor = a / diag;
        for (final e in row.entries) {
          if (e.key == p) continue;
          target[e.key] = (target[e.key] ?? Cx.zero) - factor * e.value;
        }
        rhs[i] = rhs[i] - factor * rhs[p];
      }
      // The pivot row now only holds later nodes: kept for back substitution.
      pivots[p] = row;
      for (final j in row.keys) {
        if (j != p) rows[j].remove(p);
      }
    }
    final x = List.filled(n, Cx.zero);
    for (final p in order.reversed) {
      final row = pivots[p]!;
      var sum = rhs[p];
      for (final e in row.entries) {
        if (e.key != p) sum = sum - e.value * x[e.key];
      }
      x[p] = sum / row[p]!;
    }
    return x;
  }

  /// A node's phasor at [hertz] (0 when there is no solution at that frequency).
  Cx volt(int node, double hertz) {
    if (node < 0) return Cx.zero;
    final v = _volts[hertz];
    return v == null ? Cx.zero : v[node];
  }

  /// The phasor of [a] relative to [b], per frequency.
  Map<double, Cx> between(int a, int b) => {for (final hz in _volts.keys) hz: volt(a, hz) - volt(b, hz)};

  /// An element's current from its a to its b, per frequency.
  Map<double, Cx> currentOf(NetElement e) => {
        for (final hz in _volts.keys)
          hz: hz == 0 && (e.isCapacitor || e.isInductor) ? _companionCurrent(e) : (volt(e.a, hz) - volt(e.b, hz)) / _safe(e.impedanceAt(hz)),
      };

  Cx _companionCurrent(NetElement e) {
    final (g, source) = _companion(e);
    final v = volt(e.a, 0) - volt(e.b, 0);
    return Cx(v.re * g - source);
  }

  /// A source's current out of its a terminal, per frequency.
  Map<double, Cx> sourceCurrent(NetSource s) => {
        for (final hz in _volts.keys) hz: ((s.hertz == hz ? s.v : Cx.zero) - (volt(s.a, hz) - volt(s.b, hz))) / _safe(s.z.at(hz)),
      };

  /// The RMS of a quantity made of several frequencies: DC and every AC part add as a root sum of squares.
  static double rms(Map<double, Cx> parts) {
    var sum = 0.0;
    parts.forEach((hz, v) => sum += hz == 0 ? v.re * v.re : v.abs * v.abs);
    return math.sqrt(sum);
  }
}
