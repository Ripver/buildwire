import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../model/device_def.dart';

/// A device's picture in a state: shipped art from the assets, a custom device's own picture, or for a custom device
/// without one, a drawn box with its name and terminals.
class DeviceArt extends StatelessWidget {
  const DeviceArt({super.key, required this.def, required this.state, this.fit = BoxFit.fill, this.width, this.height, this.preview = false});

  final DeviceDef def;
  final String state;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// The library thumbnail rather than the picture on the canvas.
  final bool preview;

  @override
  Widget build(BuildContext context) {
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
