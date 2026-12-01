import 'dart:math' as math;

import '../model/device_def.dart';
import '../model/project.dart';
import 'mna.dart';
import 'protection.dart';
import 'solver.dart';

/// Current-carrying capacity of PVC-insulated copper cable, clipped direct (installation method C), three loaded
/// conductors, 30 °C ambient: IEC 60364-5-52, Table B.52.4. Amperes by cross-section in mm². Smaller control
/// wiring is not in the table and is not judged.
final Map<double, double> kAmpacityMethodC = {
  1.5: 17.5, 2.5: 24, 4: 32, 6: 41, 10: 57, 16: 76, 25: 96, 35: 119, 50: 144, 70: 184, 95: 223, 120: 259,
};

/// The smallest cross-section in [kAmpacityMethodC] that carries [amps], or null when none does.
double? cableFor(double amps) {
  for (final e in kAmpacityMethodC.entries) {
    if (e.value >= amps) return e.key;
  }
  return null;
}

class LoadRow {
  const LoadRow(this.tag, this.name, this.volts, this.nominal, this.amps, this.watts, this.limit);

  final String tag;
  final String name;
  final double volts;
  final double nominal;
  final double amps;
  final double watts;

  /// The recommended largest drop, in percent: 3 for lighting, 5 for other loads (IEC 60364-5-52, Annex G).
  final double limit;

  double get dropPercent => nominal <= 0 || volts <= 0 ? 0 : (nominal - volts) / nominal * 100;
  bool get ok => dropPercent <= limit;
}

class SourceRow {
  const SourceRow(this.tag, this.p, this.q);

  final String tag;
  final double p;
  final double q;

  double get s => math.sqrt(p * p + q * q);
  double get pf => s <= 0 ? 1 : p / s;
}

class CableRow {
  const CableRow(this.from, this.to, this.gauge, this.lengthM, this.amps, this.dropV);

  final String from;
  final String to;
  final double gauge;
  final double lengthM;
  final double amps;
  final double dropV;

  double? get iz => kAmpacityMethodC[gauge];
  bool get ok => iz == null || amps <= iz!;
}

class ProtectionRow {
  ProtectionRow(this.tag, this.label, this.inA, this.ib, this.iz, this.ikMax, this.icn, this.instMaxA, {this.breaks = true});

  /// Whether it interrupts short circuits at all. An overload relay does not: the breaker or fuse before it does.
  final bool breaks;

  final String tag;
  final String label;
  final double inA;

  /// The operating current through it.
  final double ib;

  /// The smallest capacity of the cables leaving it, or null when none are rated.
  final double? iz;

  /// The prospective fault current at its outgoing terminals, in amperes.
  final double ikMax;
  final double icn;

  /// The current that surely trips its magnetic release (the top of the band), or null for none.
  final double? instMaxA;

  /// The smallest fault current at the far end of a circuit it protects, in amperes.
  double? ikMin;

  /// Its thermal trip time at [ikMin] when that is below the magnetic band.
  double? slowTrip;

  bool get breakingOk => !breaks || ikMax <= icn;
  bool get coordinationOk => ib <= inA && (iz == null || inA <= iz!);
  bool get disconnectionOk => ikMin == null || instMaxA == null || ikMin! >= instMaxA!;
  bool get ok => breakingOk && coordinationOk && disconnectionOk;
}

class SelectivityRow {
  const SelectivityRow(this.upstream, this.downstream, this.verdict, this.limitA);

  final String upstream;
  final String downstream;

  /// 'penuh' (full, by current), 'parsial' (up to [limitA]) or 'tidak'.
  final String verdict;
  final double? limitA;
}

class InstallationReport {
  InstallationReport({required this.loads, required this.sources, required this.cables, required this.protection, required this.selectivity, required this.notes});

  final List<LoadRow> loads;
  final List<SourceRow> sources;
  final List<CableRow> cables;
  final List<ProtectionRow> protection;
  final List<SelectivityRow> selectivity;

  /// What the study assumed and could not check.
  final List<String> notes;

  int get problems =>
      loads.where((l) => !l.ok).length + cables.where((c) => !c.ok).length + protection.where((p) => !p.ok).length + selectivity.where((s) => s.verdict == 'tidak').length;

  static String _n(double v) => v >= 100 ? v.toStringAsFixed(0) : (v >= 10 ? v.toStringAsFixed(1) : v.toStringAsFixed(2));

  /// The report as plain text, to copy into a document.
  String toText(String project) {
    final b = StringBuffer('Analisis instalasi: $project\n\n');
    b.writeln('BEBAN DAN JATUH TEGANGAN');
    for (final l in loads) {
      b.writeln('  ${l.tag} ${l.name}: ${_n(l.volts)} V dari ${_n(l.nominal)} V, turun ${l.dropPercent.toStringAsFixed(2)} % (batas ${_n(l.limit)} %), ${_n(l.amps)} A, ${_n(l.watts)} W${l.ok ? '' : '  [MELEBIHI]'}');
    }
    b.writeln('\nSUMBER');
    for (final s in sources) {
      b.writeln('  ${s.tag}: P ${_n(s.p / 1000)} kW, Q ${_n(s.q / 1000)} kvar, S ${_n(s.s / 1000)} kVA, cos φ ${s.pf.toStringAsFixed(2)}');
    }
    b.writeln('\nKABEL (IEC 60364-5-52 tabel B.52.4, metode C, PVC, 30 °C)');
    for (final c in cables) {
      b.writeln('  ${c.from} → ${c.to}: ${_n(c.gauge)} mm², ${_n(c.lengthM)} m, ${_n(c.amps)} A${c.iz == null ? ' (di luar tabel)' : ' dari KHA ${_n(c.iz!)} A'}, turun ${_n(c.dropV)} V${c.ok ? '' : '  [KELEBIHAN ARUS]'}');
    }
    b.writeln('\nPENGAMAN');
    for (final p in protection) {
      b.writeln('  ${p.tag} ${p.label} ${_n(p.inA)} A: Ib ${_n(p.ib)} A${p.iz == null ? '' : ', Iz ${_n(p.iz!)} A'}${p.breaks ? ', Ik maks ${_n(p.ikMax / 1000)} kA (kapasitas ${_n(p.icn / 1000)} kA)' : ''}'
          '${p.ikMin == null ? '' : ', Ik min ujung sirkuit ${_n(p.ikMin!)} A'}${p.ok ? '' : '  [PERIKSA]'}');
      if (!p.breakingOk) b.writeln('    Arus hubung singkat melebihi kapasitas putusnya.');
      if (!p.coordinationOk) b.writeln('    Tidak memenuhi Ib ≤ In ≤ Iz.');
      if (!p.disconnectionOk) b.writeln('    Arus gangguan di ujung sirkuit terlalu kecil untuk trip magnetik pasti${p.slowTrip == null ? '' : ' (trip termal ${_n(p.slowTrip!)} s)'}.');
    }
    if (selectivity.isNotEmpty) {
      b.writeln('\nSELEKTIVITAS');
      for (final s in selectivity) {
        final text = switch (s.verdict) { 'penuh' => 'selektif penuh', 'parsial' => 'selektif sampai ${_n(s.limitA! / 1000)} kA', _ => 'tidak selektif' };
        b.writeln('  ${s.downstream} (hilir) dengan ${s.upstream} (hulu): $text');
      }
    }
    b.writeln('\nCATATAN');
    for (final n in notes) {
      b.writeln('  - $n');
    }
    return b.toString();
  }
}

/// Studies the installation as it stands in [states]: the load flow (voltages, drops, powers), the cables against
/// their capacity, the prospective short-circuit current at every breaker against its breaking capacity, whether a
/// fault at the end of each circuit is large enough to trip its breaker magnetically, and selectivity.
InstallationReport analyzeInstallation(Solver solver, Project project, Map<int, String> states) {
  final defs = solver.defs;
  // Studies assume every breaker closed, as designed.
  final design = Map<int, String>.of(states);
  for (final d in project.devices) {
    final def = defs[d.defId]!;
    if (def.protection != null && (design[d.id] == 'tripped' || design[d.id] == 'off')) {
      design[d.id] = def.protection!['type'] == 'overload' ? 'normal' : 'on';
    }
  }
  final net = solver.buildNetwork(project, design);
  String tag(int id) => project.devices.firstWhere((d) => d.id == id).tag;
  int? node(int device, String terminal) => net.find('$device:$terminal');

  // ------------------------------------------------------------------------------------------- loads
  final loads = <LoadRow>[];
  for (final d in project.devices) {
    final def = defs[d.defId]!;
    if (def.kind == 'motor3') {
      final a = node(d.id, 'U1'), b = node(d.id, 'V1');
      if (a == null || b == null) continue;
      final v = Network.rms(net.between(a, b));
      if (v < 1) continue;
      // Each winding's power: its whole voltage (U1 to U2 ...) times the current through its stator branch.
      var p = 0.0, va = 0.0;
      for (final (k, end) in const ['U2', 'V2', 'W2'].indexed) {
        final stator = net.elements.where((e) => e.key == 'm:${d.id}:$k:s').firstOrNull;
        final far = node(d.id, end);
        if (stator == null || far == null) continue;
        final i = net.currentOf(stator);
        final volts = net.between(stator.a, far);
        volts.forEach((hz, u) => p += (u * (i[hz] ?? Cx.zero).conj).re);
        va += Network.rms(volts) * Network.rms(i);
      }
      // Line current from the apparent power: right for star and delta alike.
      loads.add(LoadRow(d.tag, def.name, v, 400, va / (math.sqrt(3) * v), p, 5));
      continue;
    }
    final rated = def.load;
    if (rated == null) continue;
    final element = net.elements.where((e) => e.key == 'l:${d.id}:0').firstOrNull;
    if (element == null) continue;
    final v = Network.rms(net.between(element.a, element.b));
    if (v < 0.5) continue;
    final amps = Network.rms(net.currentOf(element));
    final lighting = def.glow != null || def.group == 'Lampu indikator dan buzzer' || def.name.toLowerCase().contains('lamp');
    loads.add(LoadRow(d.tag, def.name, v, rated.volts.toDouble(), amps, v * amps, lighting ? 3 : 5));
  }

  // ------------------------------------------------------------------------------------------- sources
  final sources = <SourceRow>[];
  final byDevice = <int, (double, double)>{};
  for (final s in net.sources) {
    final key = s.key.split(':');
    if (key[0] != 'ac' && key[0] != 'dc') continue;
    final id = int.parse(key[1]);
    final i = net.sourceCurrent(s);
    var p = 0.0, q = 0.0;
    net.between(s.a, s.b).forEach((hz, v) {
      final power = v * (i[hz] ?? Cx.zero).conj;
      p += hz == 0 ? v.re * (i[hz]?.re ?? 0) : power.re;
      q += hz == 0 ? 0 : power.im;
    });
    final before = byDevice[id] ?? (0, 0);
    byDevice[id] = (before.$1 + p, before.$2 + q);
  }
  byDevice.forEach((id, pq) {
    if (pq.$1.abs() > 0.5 || pq.$2.abs() > 0.5) sources.add(SourceRow(tag(id), pq.$1, pq.$2));
  });

  // ------------------------------------------------------------------------------------------- cables
  final cables = <CableRow>[];
  for (final w in project.wires) {
    if (w.isJumper) continue;
    final e = net.elements.where((x) => x.key == 'w:${w.id}').firstOrNull;
    if (e == null) continue;
    final amps = Network.rms(net.currentOf(e));
    if (amps < 0.01) continue;
    final length = e.z.r * w.gauge / 0.0175;
    cables.add(CableRow('${tag(w.a.deviceId)}.${w.a.terminal}', '${tag(w.b.deviceId)}.${w.b.terminal}', w.gauge, length, amps, amps * e.z.r));
  }

  // ------------------------------------------------------------------------------------------- protection
  final protection = <ProtectionRow>[];
  final rowOf = <int, ProtectionRow>{};
  final curves = <int, TripCurve>{};
  for (final d in project.devices) {
    final def = defs[d.defId]!;
    final curve = tripCurveOf(d, def);
    if (curve == null) continue;
    curves[d.id] = curve;
    var ib = 0.0;
    for (final e in net.elements.where((e) => e.key.startsWith('p:${d.id}:'))) {
      ib = math.max(ib, Network.rms(net.currentOf(e)));
    }
    // The cables leaving it: wires on the load side of its main poles.
    final outgoing = {for (final c in def.contacts) if (c.closedIn.contains('on') || c.closedIn.contains('normal')) c.b};
    double? iz;
    for (final w in project.wires) {
      final at = w.a.deviceId == d.id ? w.a.terminal : (w.b.deviceId == d.id ? w.b.terminal : null);
      if (at == null || !outgoing.contains(at) || w.isJumper) continue;
      final cap = kAmpacityMethodC[w.gauge];
      if (cap != null) iz = iz == null ? cap : math.min(iz, cap);
    }
    // The bolted fault at each outgoing pole, to earth: the largest current it would have to break.
    var ikMax = 0.0;
    for (final t in outgoing) {
      if (node(d.id, t) == null) continue;
      final faulted = solver.buildNetwork(project, design, extra: (n) => n.addElement(n.node('${d.id}:$t'), Network.earth, const Impedance(0.001), 'fault'));
      final fault = faulted.elements.firstWhere((e) => e.key == 'fault');
      ikMax = math.max(ikMax, Network.rms(faulted.currentOf(fault)));
    }
    final instMax = curve.instMax == null ? null : curve.instMax! * curve.ir;
    final row = ProtectionRow(d.tag, curve.label, curve.ir, ib, iz, ikMax, breakingCapacityOf(d, def), instMax, breaks: curve.instantAmps != null);
    protection.add(row);
    rowOf[d.id] = row;
  }

  // ------------------------------------------------------------- faults at the far end of each circuit
  final selectivity = <String, SelectivityRow>{};
  for (final d in project.devices) {
    final def = defs[d.defId]!;
    final rated = def.load ?? def.coil;
    if (rated == null && def.kind != 'motor3') continue;
    final terminal = def.kind == 'motor3' ? 'U1' : rated!.a;
    if (node(d.id, terminal) == null) continue;
    final label = solver.labelAt(project, design, TerminalRef(d.id, terminal));
    if (label == null || !label.startsWith('L')) continue;
    final faulted = solver.buildNetwork(project, design, extra: (n) => n.addElement(n.node('${d.id}:$terminal'), Network.earth, const Impedance(0.001), 'fault'));
    final fault = faulted.elements.firstWhere((e) => e.key == 'fault');
    final ik = Network.rms(faulted.currentOf(fault));
    if (ik < 1) continue;
    // The breakers in the fault's path carry (nearly) all of it.
    final inPath = <int>[];
    // Only devices that break a short circuit (with a magnetic release) take part in its selectivity.
    for (final id in curves.keys.where((id) => curves[id]!.instantAmps != null)) {
      var amps = 0.0;
      for (final e in faulted.elements.where((e) => e.key.startsWith('p:$id:'))) {
        amps = math.max(amps, Network.rms(faulted.currentOf(e)));
      }
      if (amps >= ik * 0.9) inPath.add(id);
    }
    // Nearest the fault: the one with the lowest magnetic threshold.
    inPath.sort((a, b) => (curves[a]!.instantAmps ?? curves[a]!.ir * 1000).compareTo(curves[b]!.instantAmps ?? curves[b]!.ir * 1000));
    if (inPath.isEmpty) continue;
    final nearest = rowOf[inPath.first]!;
    if (nearest.ikMin == null || ik < nearest.ikMin!) {
      nearest.ikMin = ik;
      nearest.slowTrip = curves[inPath.first]!.tripTime(ik);
    }
    for (var i = 0; i + 1 < inPath.length; i++) {
      final down = curves[inPath[i]]!, up = curves[inPath[i + 1]]!;
      final downRow = rowOf[inPath[i]]!, upRow = rowOf[inPath[i + 1]]!;
      final upMin = up.instMin == null ? double.infinity : up.instMin! * up.ir;
      final downMax = down.instMax == null ? 0.0 : down.instMax! * down.ir;
      final verdict = downRow.ikMax <= upMin ? 'penuh' : (downMax < upMin ? 'parsial' : 'tidak');
      selectivity['${upRow.tag}>${downRow.tag}'] = SelectivityRow(upRow.tag, downRow.tag, verdict, verdict == 'parsial' ? upMin : null);
    }
  }

  return InstallationReport(
    loads: loads,
    sources: sources,
    cables: cables,
    protection: protection,
    selectivity: selectivity.values.toList(),
    notes: [
      'Jaringan PLN dianggap sebagai sumber dengan impedansi 0,02 + j0,04 Ω (sekitar 5 kA hubung singkat di 230 V). Ganti dengan data dari PLN atau trafo untuk hasil sebenarnya.',
      'Hubung singkat dihitung sebagai gangguan langsung (1 mΩ) fasa ke tanah pada jaringan TN; tanpa faktor tegangan c dari IEC 60909.',
      'Kuat hantar arus kabel: IEC 60364-5-52 tabel B.52.4, metode C, PVC, tiga penghantar berbeban, 30 °C, tanpa faktor koreksi pengelompokan.',
      'Kapasitas putus pengaman memakai nilai umum per jenis (MCB 6 kA, MCCB 36 kA, MPCB 50 kA). Periksa datasheet produk.',
      'Batas jatuh tegangan: 3 % untuk penerangan, 5 % untuk beban lain (rekomendasi IEC 60364-5-52 lampiran G).',
      'Ini alat bantu belajar dan perancangan awal, bukan pengganti perhitungan dan tanda tangan ahli listrik.',
    ],
  );
}

/// Extension used by the inspector: a cable size suggestion in words.
String suggestCable(double amps) {
  final size = cableFor(amps);
  return size == null ? 'lebih besar dari 120 mm²' : '${size == size.roundToDouble() ? size.toStringAsFixed(0) : size} mm²';
}

/// For [DeviceDef]s with a rated voltage pair, used by tests.
double nominalOf(DeviceDef def) => (def.load ?? def.coil ?? def.input)?.volts.toDouble() ?? 0;
