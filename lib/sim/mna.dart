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
  NetElement(this.a, this.b, this.z, this.key);

  final int a;
  final int b;
  final Impedance z;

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
        stamp(e.a, e.b, const Cx(1) / _safe(e.z.at(hz)));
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
  Map<double, Cx> currentOf(NetElement e) => {for (final hz in _volts.keys) hz: (volt(e.a, hz) - volt(e.b, hz)) / _safe(e.z.at(hz))};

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
