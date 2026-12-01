import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../model/project.dart';
import '../sim/protection.dart';
import 'theme.dart';

/// A protective device's settings and behaviour: the standard it follows, its trip curve with the tolerance band, the
/// curve letter of an MCB, and where the present current sits on it.
class ProtectionPanel extends StatelessWidget {
  const ProtectionPanel({super.key, required this.app, required this.device});

  final AppState app;
  final PlacedDevice device;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final def = app.defOf(device);
    final protection = def.protection;
    if (protection == null) return const SizedBox();
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 108, child: Text(label, style: uiText(12, tokens.textMuted))),
              Expanded(child: Text(value, style: uiText(12.5, tokens.text, weight: 500))),
            ],
          ),
        );
    final residual = residualTripOf(device, def);
    if (residual != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          Text('Proteksi', style: uiText(12, tokens.textMuted, weight: 600)),
          const SizedBox(height: 8),
          row('Jenis', 'RCD (pengaman arus bocor)'),
          row('Standar', 'IEC 61008 / 61009'),
          row('Trip pada', '${(residual.ian * 1000).toStringAsFixed(0)} mA arus bocor'),
          if (app.running) row('Arus bocor', '${(app.residualOf(device) * 1000).toStringAsFixed(1)} mA'),
          const SizedBox(height: 4),
          Text('Tidak memutus beban lebih atau korsleting fasa-netral. Pasang MCB untuk itu.', style: uiText(11.5, tokens.textMuted, height: 1.35)),
        ],
      );
    }
    final curve = tripCurveOf(device, def);
    if (curve == null) return const SizedBox();
    final amps = app.running ? app.shownMeasure(device).amps : 0.0;
    final time = amps > 0 ? curve.tripTime(amps) : null;
    final breaking = breakingCapacityOf(device, def);
    final inst = curve.instMin == null ? null : '${(curve.instMin! * curve.ir).toStringAsFixed(0)}–${(curve.instMax! * curve.ir).toStringAsFixed(0)} A';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text('Proteksi', style: uiText(12, tokens.textMuted, weight: 600)),
        const SizedBox(height: 8),
        row('Jenis', curve.label),
        row('Standar', curve.standard),
        row(protection['type'] == 'mcb' ? 'In' : 'Ir', '${_n(curve.ir)} A'),
        if (inst != null) row('Trip magnetik', inst),
        if (protection['type'] != 'overload') row('Kapasitas putus', '${_n(breaking / 1000)} kA (nilai umum, cek datasheet)'),
        if (app.running && amps > 0) row('Arus sekarang', '${_n(amps)} A, ${_n(amps / curve.ir)} × ${protection['type'] == 'mcb' ? 'In' : 'Ir'}'),
        if (app.running && amps > 0) row('Trip dalam', time == null ? 'tidak trip' : _seconds(time)),
        if (protection['type'] == 'mcb') ...[
          const SizedBox(height: 6),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(width: 108, child: Text('Kurva', style: uiText(12, tokens.textMuted))),
              for (final letter in const ['B', 'C', 'D'])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('curve-$letter'),
                    label: Text(letter),
                    visualDensity: VisualDensity.compact,
                    selected: curve.label.endsWith(letter),
                    onSelected: (_) => app.setDeviceCurve(device, letter),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        SizedBox(height: 190, child: CustomPaint(painter: TripCurvePainter(curve, amps, tokens))),
        const SizedBox(height: 4),
        Text('Garis: kurva yang dipakai simulasi. Pita: batas yang diizinkan standar. Titik: arus sekarang.',
            style: uiText(11.5, tokens.textMuted, height: 1.35)),
      ],
    );
  }

  static String _n(double v) => v >= 100 ? v.toStringAsFixed(0) : (v >= 10 ? v.toStringAsFixed(1) : v.toStringAsFixed(2));

  static String _seconds(double s) {
    if (s < 0.1) return 'seketika (magnetik)';
    if (s < 60) return '${s.toStringAsFixed(s < 10 ? 1 : 0)} detik';
    if (s < 3600) return '${(s / 60).toStringAsFixed(1)} menit';
    return '${(s / 3600).toStringAsFixed(1)} jam';
  }
}

/// A time-current chart, both axes logarithmic: current from 1 to 30 times Ir, time from 0.01 s to 2 hours.
class TripCurvePainter extends CustomPainter {
  TripCurvePainter(this.curve, this.amps, this.tokens);

  final TripCurve curve;
  final double amps;
  final Tokens tokens;

  static const double _xMin = 1, _xMax = 30, _tMin = 0.01, _tMax = 7200;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 34.0, bottom = 18.0;
    final plot = Rect.fromLTWH(left, 4, size.width - left - 4, size.height - bottom - 4);
    double x(double multiple) => plot.left + (math.log(multiple / _xMin) / math.log(_xMax / _xMin)) * plot.width;
    double y(double seconds) => plot.bottom - (math.log(seconds / _tMin) / math.log(_tMax / _tMin)) * plot.height;
    final grid = Paint()
      ..color = tokens.border
      ..strokeWidth = 1;
    final text = TextStyle(fontFamily: 'Inter', fontSize: 9.5, color: tokens.textMuted);
    void label(String s, Offset at, {bool right = false}) {
      final tp = TextPainter(text: TextSpan(text: s, style: text), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(right ? at.dx - tp.width : at.dx - tp.width / 2, at.dy));
    }

    for (final m in const [1.0, 2.0, 5.0, 10.0, 20.0]) {
      canvas.drawLine(Offset(x(m), plot.top), Offset(x(m), plot.bottom), grid);
      label('${m.toStringAsFixed(0)}×', Offset(x(m), plot.bottom + 3));
    }
    for (final t in const [0.01, 0.1, 1.0, 10.0, 100.0, 1000.0]) {
      canvas.drawLine(Offset(plot.left, y(t)), Offset(plot.right, y(t)), grid);
      label(t >= 1 ? '${t.toStringAsFixed(0)} s' : '$t s', Offset(plot.left - 4, y(t) - 6), right: true);
    }
    canvas.drawRect(plot, grid..style = PaintingStyle.stroke);
    grid.style = PaintingStyle.fill;

    // The tolerance band, then the curve used.
    final band = Path();
    final upper = <Offset>[], lower = <Offset>[];
    for (var i = 0; i <= 120; i++) {
      final m = _xMin * math.pow(_xMax / _xMin, i / 120).toDouble();
      final b = curve.band(m * curve.ir);
      if (b == null) continue;
      lower.add(Offset(x(m), y(b.$1.clamp(_tMin, _tMax))));
      upper.add(Offset(x(m), y((b.$2 ?? _tMax).clamp(_tMin, _tMax))));
    }
    if (lower.isNotEmpty) {
      band.moveTo(upper.first.dx, upper.first.dy);
      for (final p in upper.skip(1)) {
        band.lineTo(p.dx, p.dy);
      }
      for (final p in lower.reversed) {
        band.lineTo(p.dx, p.dy);
      }
      band.close();
      canvas.save();
      canvas.clipRect(plot);
      canvas.drawPath(band, Paint()..color = tokens.accent.withValues(alpha: 0.16));
      canvas.restore();
    }
    final line = Path();
    var started = false;
    for (var i = 0; i <= 240; i++) {
      final m = _xMin * math.pow(_xMax / _xMin, i / 240).toDouble();
      final t = curve.tripTime(m * curve.ir);
      if (t == null) {
        started = false;
        continue;
      }
      final p = Offset(x(m), y(t.clamp(_tMin, _tMax)));
      if (!started) {
        line.moveTo(p.dx, p.dy);
        started = true;
      } else {
        line.lineTo(p.dx, p.dy);
      }
    }
    canvas.save();
    canvas.clipRect(plot);
    canvas.drawPath(line, Paint()
      ..color = tokens.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
    canvas.restore();

    if (amps > 0) {
      final m = (amps / curve.ir).clamp(_xMin, _xMax);
      final t = curve.tripTime(amps);
      final at = Offset(x(m), y((t ?? _tMax).clamp(_tMin, _tMax)));
      canvas.drawLine(Offset(at.dx, plot.top), Offset(at.dx, plot.bottom), Paint()
        ..color = tokens.error.withValues(alpha: 0.5)
        ..strokeWidth = 1);
      canvas.drawCircle(at, 4, Paint()..color = tokens.error);
    }
  }

  @override
  bool shouldRepaint(TripCurvePainter old) => old.amps != amps || old.curve.ir != curve.ir || old.curve.label != curve.label;
}
