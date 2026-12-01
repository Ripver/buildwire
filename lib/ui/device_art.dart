import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../model/device_def.dart';

/// A device's picture in a state: shipped art from the assets, a custom device's own picture, or for a custom device
/// without one, a drawn box with its name and terminals.
class DeviceArt extends StatelessWidget {
  const DeviceArt({super.key, required this.def, required this.state, this.fit = BoxFit.fill, this.width, this.height, this.preview = false, this.ohms});

  /// A drawn resistor's value; its catalogue value when null.
  final double? ohms;

  final DeviceDef def;
  final String state;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// The library thumbnail rather than the picture on the canvas.
  final bool preview;

  @override
  Widget build(BuildContext context) {
    if (def.behavior['drawn'] == 'resistor') {
      final art = CustomPaint(painter: ResistorPainter(ohms ?? def.resistance, hot: state == 'on'));
      if (fit == BoxFit.contain) return AspectRatio(aspectRatio: def.width / def.height, child: art);
      return SizedBox(width: width, height: height, child: art);
    }
    if (def.isCustom) {
      final image = def.customImage;
      if (image != null) {
        return Image.memory(image, fit: fit, width: width, height: height, gaplessPlayback: true, errorBuilder: (_, _, _) => _box());
      }
      return _box();
    }
    if (def.isRaster) {
      if (preview && def.previewAsset != null) {
        return Image.asset(def.previewAsset!, fit: fit, width: width, height: height, errorBuilder: (_, _, _) => Image.asset(def.assetFor(state), fit: fit, width: width, height: height));
      }
      return Image.asset(def.assetFor(state), fit: fit, width: width, height: height, gaplessPlayback: true);
    }
    return SvgPicture.asset(def.assetFor(state), fit: fit, width: width, height: height);
  }

  Widget _box() {
    final box = CustomPaint(painter: DeviceBoxPainter(def.name, def.terminals.map((t) => (t.id, t.x, t.y)).toList(), state: state));
    if (fit == BoxFit.contain) return AspectRatio(aspectRatio: def.width / def.height, child: box);
    return SizedBox(width: width, height: height, child: box);
  }
}

/// A plain drawing of a custom device: a grey module with its name in the middle and each terminal as a screw.
class DeviceBoxPainter extends CustomPainter {
  DeviceBoxPainter(this.name, this.terminals, {this.state = ''});

  final String name;
  final List<(String, double, double)> terminals;
  final String state;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final body = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(unit * 0.08));
    canvas.drawRRect(body, Paint()..color = const Color(0xFFE4E6E9));
    canvas.drawRRect(
      body.deflate(unit * 0.012),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * 0.024
        ..color = const Color(0xFF9AA1AA),
    );
    final text = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(text: name, style: TextStyle(fontFamily: 'Inter', fontSize: unit * 0.16, fontWeight: FontWeight.w700, color: const Color(0xFF2B3138))),
          if (state.isNotEmpty) TextSpan(text: '\n$state', style: TextStyle(fontFamily: 'Inter', fontSize: unit * 0.11, color: const Color(0xFF5B636D))),
        ],
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 4,
      ellipsis: '…',
    )..layout(maxWidth: size.width * 0.86);
    text.paint(canvas, Offset((size.width - text.width) / 2, (size.height - text.height) / 2));
    final screw = unit * 0.07;
    for (final (id, x, y) in terminals) {
      final c = Offset(x * size.width, y * size.height);
      canvas.drawCircle(c, screw, Paint()..color = const Color(0xFFB8BEC6));
      canvas.drawCircle(
        c,
        screw,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = unit * 0.012
          ..color = const Color(0xFF6B737D),
      );
      canvas.drawLine(c - Offset(screw * 0.6, 0), c + Offset(screw * 0.6, 0), Paint()..color = const Color(0xFF6B737D)..strokeWidth = unit * 0.014);
      final label = TextPainter(
        text: TextSpan(text: id, style: TextStyle(fontFamily: 'Inter', fontSize: unit * 0.085, fontWeight: FontWeight.w600, color: const Color(0xFF2B3138))),
        textDirection: TextDirection.ltr,
      )..layout();
      // The label sits on the inner side of the screw, so it stays on the body.
      final dy = y > 0.5 ? -screw - label.height - unit * 0.01 : screw + unit * 0.01;
      label.paint(canvas, Offset(c.dx - label.width / 2, c.dy + dy));
    }
  }

  @override
  bool shouldRepaint(DeviceBoxPainter old) => old.name != name || old.state != state || old.terminals.length != terminals.length || old.terminals.indexed.any((e) => e.$2 != terminals[e.$1]);
}

/// A programmed device's screen: dark glass with its text, sized to the rectangle its definition gives.
class DeviceScreen extends StatelessWidget {
  const DeviceScreen({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => Container(
          decoration: BoxDecoration(
            color: const Color(0xFF14231A),
            borderRadius: BorderRadius.circular(box.maxHeight * 0.12),
            border: Border.all(color: const Color(0xFF2E3A33), width: box.maxHeight * 0.05),
          ),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: box.maxHeight * 0.12),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(text, maxLines: 1, style: TextStyle(fontFamily: 'monospace', fontSize: box.maxHeight * 0.6, color: const Color(0xFF7CF29A), fontWeight: FontWeight.w600)),
          ),
        ),
      );
}

/// A through-hole resistor drawn from its value: four colour bands (two digits, the multiplier, gold for 5 %) and
/// the value printed beside them, so changing the resistance changes the picture.
class ResistorPainter extends CustomPainter {
  ResistorPainter(this.ohms, {this.hot = false});

  final double ohms;

  /// Carrying current: the body shows a faint warm tint.
  final bool hot;

  static const _colours = [
    Color(0xFF111111), Color(0xFF7A4A21), Color(0xFFD7261E), Color(0xFFEF7D16), Color(0xFFF2CC1B), //
    Color(0xFF2E9E46), Color(0xFF1E5AA8), Color(0xFF7B3FA0), Color(0xFF8C8C8C), Color(0xFFF4F4F4),
  ];
  static const _gold = Color(0xFFC08A2C), _silver = Color(0xFFB8BCC2);

  /// The two significant digits and the power of ten: 6600 is 6, 6 and 2 (66 x 10²).
  static (int, int, int) bands(double ohms) {
    if (ohms <= 0) return (0, 0, 0);
    var exponent = (math.log(ohms) / math.ln10).floor() - 1;
    var digits = (ohms / math.pow(10, exponent)).round();
    if (digits >= 100) {
      digits = (digits / 10).round();
      exponent++;
    }
    return (digits ~/ 10, digits % 10, exponent);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height, w = size.width;
    final lead = Paint()
      ..color = const Color(0xFFB5B9BE)
      ..strokeWidth = h * 0.1;
    canvas.drawLine(Offset(0, h / 2), Offset(w, h / 2), lead);
    final body = RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.2, h * 0.12, w * 0.6, h * 0.76), Radius.circular(h * 0.3));
    canvas.drawRRect(body, Paint()..color = hot ? const Color(0xFFF0D9B5) : const Color(0xFFE6DCC6));
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = h * 0.04
        ..color = const Color(0xFF3A3A3A),
    );
    final (a, b, exponent) = bands(ohms);
    final multiplier = exponent >= 0 && exponent <= 9 ? _colours[exponent] : (exponent == -1 ? _gold : _silver);
    final band = Paint();
    void stripe(double at, Color c) {
      band.color = c;
      canvas.drawRect(Rect.fromLTWH(w * at, h * 0.12, w * 0.045, h * 0.76), band);
    }

    stripe(0.27, _colours[a]);
    stripe(0.35, _colours[b]);
    stripe(0.43, multiplier);
    stripe(0.71, _gold);
    final label = TextPainter(
      text: TextSpan(text: formatOhms(ohms), style: TextStyle(fontFamily: 'Inter', fontSize: h * 0.36, fontWeight: FontWeight.w800, color: const Color(0xFF1B1B1B))),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w * 0.2);
    label.paint(canvas, Offset(w * 0.505, (h - label.height) / 2));
  }

  @override
  bool shouldRepaint(ResistorPainter old) => old.ohms != ohms || old.hot != hot;
}

/// A resistance with its prefix: 6.6k, 220, 1M, 4.7.
String formatOhms(double ohms) {
  String trim(double v) => _trimZeros(v >= 100 ? v.toStringAsFixed(0) : (v >= 10 ? v.toStringAsFixed(1) : v.toStringAsFixed(2)));
  if (ohms >= 1e6) return '${trim(ohms / 1e6)}M';
  if (ohms >= 1e3) return '${trim(ohms / 1e3)}k';
  return trim(ohms);
}

/// 6.60 to 6.6, 2.00 to 2; whole numbers such as 220 are left alone.
String _trimZeros(String s) => s.contains('.') ? s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '') : s;
