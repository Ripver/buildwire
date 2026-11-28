import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A one-page A4 PDF with a picture fitted on it, turned landscape when the picture is wider than tall.
///
/// The picture goes in as the zlib data of an RGB PNG, which a PDF reads directly with the PNG predictor, so the
/// lines stay as sharp as in the PNG.
Uint8List pdfWithPicture(Uint8List png) {
  final rgb = img.decodePng(png)!.convert(numChannels: 3);
  final encoded = img.encodePng(rgb, level: 6);
  final view = ByteData.sublistView(encoded);
  final data = BytesBuilder(copy: false);
  for (var i = 8; i + 8 <= encoded.length;) {
    final length = view.getUint32(i);
    final type = ascii.decode(encoded.sublist(i + 4, i + 8));
    if (type == 'IDAT') data.add(encoded.sublist(i + 8, i + 8 + length));
    i += 12 + length;
  }
  final pixels = data.toBytes();
  final w = rgb.width, h = rgb.height;
  final landscape = w > h;
  final pageW = landscape ? 842.0 : 595.0, pageH = landscape ? 595.0 : 842.0;
  const margin = 28.0;
  final scale = math.min((pageW - 2 * margin) / w, (pageH - 2 * margin) / h);
  final drawW = w * scale, drawH = h * scale;
  String n(double v) => v.toStringAsFixed(2);
  final content = ascii.encode('q ${n(drawW)} 0 0 ${n(drawH)} ${n((pageW - drawW) / 2)} ${n((pageH - drawH) / 2)} cm /Im0 Do Q');

  final out = BytesBuilder(copy: false);
  final offsets = <int>[];
  void add(String text) => out.add(latin1.encode(text));
  void object(String head, [List<int>? stream]) {
    offsets.add(out.length);
    add('${offsets.length} 0 obj\n$head\n');
    if (stream != null) {
      add('stream\n');
      out.add(stream);
      add('\nendstream\n');
    }
    add('endobj\n');
  }

  add('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
  object('<< /Type /Catalog /Pages 2 0 R >>');
  object('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
  object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${n(pageW)} ${n(pageH)}] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>');
  object(
      '<< /Type /XObject /Subtype /Image /Width $w /Height $h /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode '
      '/DecodeParms << /Predictor 15 /Colors 3 /BitsPerComponent 8 /Columns $w >> /Length ${pixels.length} >>',
      pixels);
  object('<< /Length ${content.length} >>', content);
  final xref = out.length;
  add('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    add('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  add('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return out.toBytes();
}
