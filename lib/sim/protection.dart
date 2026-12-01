import 'dart:math' as math;

import '../model/device_def.dart';
import '../model/project.dart';

/// How a protective device responds to current, after the standard it is built to.
///
/// Thermal (overload) tripping follows a bimetal or an electronic model of one: a heat that rises towards (I / Ir)²
/// with time constant [tau], tripping when it reaches [thetaTrip]. From cold that gives a trip time of
/// tau · ln(r² / (r² − θtrip)): never below √θtrip · Ir, faster the larger the overload. The standard's limits set
/// [thetaMin] and [thetaMax], the edges of the tolerance band a real device may fall anywhere in.
///
/// Instantaneous (magnetic) tripping happens at [instMin]..[instMax] times Ir; the simulation trips at
/// [instNominal]. The slow edge of the band sits just inside the conventional tripping current, so that even the
/// slowest device allowed trips there in time. Values come from the standards, not from any maker's catalogue:
/// * IEC 60898-1 (MCB): curve B 3–5 In, C 5–10 In, D 10–20 In; no trip at 1.13 In within 1 h, trip at 1.45 In within
///   1 h, and at 2.55 In within 1–60 s (In ≤ 32 A) or 1–120 s (above).
/// * IEC 60947-2 (MCCB): no trip at 1.05 Ir within 2 h, trip at 1.3 Ir within 2 h.
/// * IEC 60947-4-1 (overload relay, motor breaker), class 10: no trip at 1.05 Ir, trip at 1.2 Ir within 2 h, and at
///   7.2 Ir within 2–10 s.
class TripCurve {
  const TripCurve({
    required this.standard,
    required this.label,
    required this.ir,
    required this.tau,
    required this.thetaTrip,
    required this.thetaMin,
    required this.thetaMax,
    this.instMin,
    this.instMax,
    this.instNominal,
  });

  final String standard;

  /// What it is, for people: "MCB kurva C", "Overload relay class 10".
  final String label;

  /// The current setting the thermal part protects (In for an MCB, Ir for an adjustable device), in amperes.
  final double ir;
  final double tau;
  final double thetaTrip;
  final double thetaMin;
  final double thetaMax;

  /// Instantaneous trip, as multiples of [ir]; null for a device with none (an overload relay).
  final double? instMin;
  final double? instMax;
  final double? instNominal;

  /// The current at which it trips at once, in amperes, or null.
  double? get instantAmps => instNominal == null ? null : instNominal! * ir;

  /// Seconds to trip from cold at [amps], or null when it never trips. Instantaneous trips take 0.01 s.
  double? tripTime(double amps, {double? theta}) {
    if (instNominal != null && amps >= instNominal! * ir) return 0.01;
    return _thermal(amps, theta ?? thetaTrip);
  }

  /// The tolerance band at [amps]: the earliest and latest a device to the standard may trip, in seconds (latest is
  /// null where it may never trip).
  (double, double?)? band(double amps) {
    final r = amps / ir;
    if (instMax != null && r >= instMax!) return (0.005, 0.1);
    final latest = _thermal(amps, thetaMax);
    final earliest = instMin != null && r >= instMin! ? 0.005 : _thermal(amps, thetaMin);
    if (earliest == null) return null;
    return (earliest, latest);
  }

  double? _thermal(double amps, double theta) {
    final r2 = math.pow(amps / ir, 2).toDouble();
    if (r2 <= theta) return null;
    return tau * math.log(r2 / (r2 - theta));
  }

  /// The heat after [seconds] at [amps], starting from [theta]. It trips when this reaches [thetaTrip].
  double heat(double theta, double amps, double seconds) {
    final target = math.pow(amps / ir, 2).toDouble();
    return target + (theta - target) * math.exp(-seconds / tau);
  }

  /// IEC 60898-1 instantaneous bands by curve letter.
  static const Map<String, (double, double)> mcbBands = {'B': (3, 5), 'C': (5, 10), 'D': (10, 20)};
}

/// A residual current device: trips when what goes out on its poles does not all come back, at [ian] amperes
/// (IEC 61008 / 61009 type AC and A: it must trip between half and all of IΔn).
class ResidualTrip {
  const ResidualTrip(this.ian);

  final double ian;
}

/// The trip curve of a placed protective device, or null for one without overcurrent protection.
TripCurve? tripCurveOf(PlacedDevice device, DeviceDef def) {
  final p = def.protection;
  if (p == null) return null;
  final type = p['type'] as String?;
  final rated = device.number('rated_current_a', def.ratedCurrent ?? 16);
  switch (type) {
    case 'mcb':
      final curve = (device.data['curve'] as String?) ?? (p['curve'] as String? ?? 'C');
      final (lo, hi) = TripCurve.mcbBands[curve] ?? TripCurve.mcbBands['C']!;
      // 2.55 In in about 30 s (inside 1-60 s), never below about 1.3 In, always by 1.45 In within the hour.
      return TripCurve(
        standard: 'IEC 60898-1',
        label: 'MCB kurva $curve',
        ir: rated,
        tau: 100,
        thetaTrip: 1.3 * 1.3,
        thetaMin: 1.13 * 1.13,
        thetaMax: 1.44 * 1.44,
        instMin: lo,
        instMax: hi,
        instNominal: (lo + hi) / 2,
      );
    case 'mccb':
      final setting = device.number('ir_ratio', 1).clamp(0.4, 1.0);
      final ir = rated * setting;
      // Thermal-magnetic: a fixed magnetic threshold (in amperes, from the trip unit's name), Ir set on the dial.
      final ii = (p['ii_a'] as num?)?.toDouble() ?? rated * 10;
      return TripCurve(
        standard: 'IEC 60947-2',
        label: 'MCCB termal-magnetik',
        ir: ir,
        tau: 300,
        thetaTrip: 1.2 * 1.2,
        thetaMin: 1.05 * 1.05,
        thetaMax: 1.29 * 1.29,
        instMin: ii * 0.8 / ir,
        instMax: ii * 1.2 / ir,
        instNominal: ii / ir,
      );
    case 'mpcb':
      // A motor breaker: class 10 overload, and a magnetic release at about 13 times the top of its range.
      return TripCurve(
        standard: 'IEC 60947-4-1',
        label: 'MPCB class 10',
        ir: rated,
        tau: 283,
        thetaTrip: 1.125 * 1.125,
        thetaMin: 1.05 * 1.05,
        thetaMax: 1.19 * 1.19,
        instMin: 11,
        instMax: 15,
        instNominal: 13,
      );
    case 'overload':
      return TripCurve(
        standard: 'IEC 60947-4-1',
        label: 'Overload relay class 10',
        ir: rated,
        tau: 283,
        thetaTrip: 1.125 * 1.125,
        thetaMin: 1.05 * 1.05,
        thetaMax: 1.19 * 1.19,
      );
  }
  return null;
}

/// The residual trip of a placed device, or null.
ResidualTrip? residualTripOf(PlacedDevice device, DeviceDef def) {
  final p = def.protection;
  if (p == null || p['type'] != 'rcd') return null;
  return ResidualTrip(device.number('ian_ma', (p['ian_ma'] as num?)?.toDouble() ?? 30) / 1000);
}

/// The breaking capacity in amperes: the largest fault current it can interrupt.
double breakingCapacityOf(PlacedDevice device, DeviceDef def) =>
    device.number('icn_ka', (def.protection?['icn_ka'] as num?)?.toDouble() ?? 6) * 1000;
