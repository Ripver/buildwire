import 'dart:convert';
import 'dart:typed_data';

import 'package:sakti/sakti.dart';

/// A terminal of a custom device, placed as a fraction of the device's width and height.
class CustomTerminal {
  CustomTerminal(this.id, this.x, this.y, {this.wiringClass = 'power'});

  String id;
  double x;
  double y;

  /// 'power' or 'control': which wire gauge the app suggests for it.
  String wiringClass;

  /// The edge the wire leaves from, from where the terminal sits.
  String get side {
    final distances = {'top': y, 'bottom': 1 - y, 'left': x, 'right': 1 - x};
    return (distances.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).first.key;
  }

  Map<String, dynamic> toJson() => {'id': id, 'x': _round(x), 'y': _round(y), 'side': side, 'class': wiringClass};
}

/// A slider or dial on a custom device, read by its program with `slider "key"`.
class CustomControl {
  CustomControl(this.key, this.label, {this.unit = '', this.min = 0, this.max = 100, this.fallback = 50});

  String key;
  String label;
  String unit;
  double min;
  double max;
  double fallback;

  Map<String, dynamic> toJson() => {'key': key, 'label': label, 'unit': unit, 'min': min, 'max': max, 'default': fallback, 'live': true};
}

/// The result of checking a device program: an error, or the states it declares.
class ScriptCheck {
  const ScriptCheck({this.error, this.line, this.states = const []});

  final String? error;
  final int? line;
  final List<String> states;

  bool get ok => error == null;
}

/// Reads a program without running its main part: the grammar, then the set-up, which names the states.
ScriptCheck checkScript(String source) {
  try {
    final device = SaktiDevice(source, host: ConsoleHost())..start();
    return ScriptCheck(states: device.states);
  } on SaktiError catch (e) {
    return ScriptCheck(error: e.toString(), line: e.line);
  }
}

/// What the device maker edits. [toJson] gives a device definition in the catalogue's format, with `art: custom`.
class CustomDeviceSpec {
  CustomDeviceSpec({
    required this.id,
    this.name = 'Device baru',
    this.designator = 'X',
    this.widthMm = 40,
    this.heightMm = 60,
    this.image,
    List<CustomTerminal>? terminals,
    List<CustomControl>? controls,
    this.script = '',
    this.screen = false,
    this.author = '',
  })  : terminals = terminals ?? [],
        controls = controls ?? [];

  /// Starts with `custom_`, so it never collides with a shipped device.
  final String id;
  String name;
  String designator;
  double widthMm;
  double heightMm;

  /// PNG or JPEG bytes, or null for the drawn box.
  Uint8List? image;
  final List<CustomTerminal> terminals;
  final List<CustomControl> controls;
  String script;

  /// Shows the program's screen 1 on the device, in a strip near the top.
  bool screen;
  String author;

  static const String group = 'Device buatan';

  static String newId() => 'custom_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  /// A new device with a short example program, so the maker never starts blank.
  factory CustomDeviceSpec.starter() => CustomDeviceSpec(
        id: newId(),
        terminals: [CustomTerminal('1', 0.5, 0.06), CustomTerminal('2', 0.5, 0.94)],
        script: '# Klik untuk menyalakan dan mematikan.\n'
            'keadaan: mati, nyala\n'
            '\n'
            'saat diklik:\n'
            '    jadi mati jika nyala selain itu nyala\n'
            '\n'
            'sambung 1 ke 2 saat nyala\n'
            'gambar ikut keadaan\n',
      );

  Map<String, dynamic> toJson() {
    final states = checkScript(script).states;
    final names = states.isEmpty ? const ['off'] : states;
    return {
      'format': 'buildwire-device/1',
      'id': id,
      'name': name.trim().isEmpty ? 'Device' : name.trim(),
      'designator': designator.trim().isEmpty ? 'X' : designator.trim(),
      'category': 'custom',
      'category_label': group,
      'group': group,
      'size_mm': {'width': widthMm, 'height': heightMm},
      'ratings': <String, dynamic>{},
      'terminals': [for (final t in terminals) t.toJson()],
      'states': {for (final s in names) s: ''},
      'default_state': names.first,
      'behavior': {
        'kind': 'script',
        'script': script,
        'controls': [for (final c in controls) c.toJson()],
        if (screen) 'screen': {'x': 0.1, 'y': 0.16, 'w': 0.8, 'h': 0.16},
      },
      'sounds': <String, dynamic>{},
      'art': 'custom',
      if (image != null) 'image': base64Encode(image!),
      if (author.trim().isNotEmpty) 'author': author.trim(),
    };
  }

  factory CustomDeviceSpec.fromJson(Map<String, dynamic> json) {
    final behavior = json['behavior'] as Map<String, dynamic>? ?? const {};
    final size = json['size_mm'] as Map<String, dynamic>? ?? const {};
    final image = json['image'];
    return CustomDeviceSpec(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Device',
      designator: json['designator'] as String? ?? 'X',
      widthMm: (size['width'] as num?)?.toDouble() ?? 40,
      heightMm: (size['height'] as num?)?.toDouble() ?? 60,
      image: image is String && image.isNotEmpty ? base64Decode(image) : null,
      terminals: [
        for (final t in json['terminals'] as List<dynamic>? ?? const [])
          CustomTerminal(
            (t as Map<String, dynamic>)['id'] as String,
            (t['x'] as num).toDouble(),
            (t['y'] as num).toDouble(),
            wiringClass: t['class'] as String? ?? 'power',
          ),
      ],
      controls: [
        for (final c in behavior['controls'] as List<dynamic>? ?? const [])
          CustomControl(
            (c as Map<String, dynamic>)['key'] as String,
            c['label'] as String? ?? c['key'] as String,
            unit: c['unit'] as String? ?? '',
            min: (c['min'] as num?)?.toDouble() ?? 0,
            max: (c['max'] as num?)?.toDouble() ?? 100,
            fallback: (c['default'] as num?)?.toDouble() ?? 0,
          ),
      ],
      script: behavior['script'] as String? ?? '',
      screen: behavior['screen'] != null,
      author: json['author'] as String? ?? '',
    );
  }

  /// A copy to edit, so cancelling the maker leaves the original as it was.
  CustomDeviceSpec copy() => CustomDeviceSpec.fromJson(toJson());
}

double _round(double v) => (v * 1000).roundToDouble() / 1000;
