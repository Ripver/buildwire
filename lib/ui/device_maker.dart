import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:sakti/sakti.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../file_io.dart';
import '../model/custom_device.dart';
import '../model/device_def.dart';
import 'device_art.dart';
import 'theme.dart';

const String kDeviceEditorName = 'BuildDevice';

/// Opens BuildDevice on a new device, or on [id] to edit it. Returns once it is closed.
Future<void> showDeviceMaker(BuildContext context, AppState app, {String? id}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BuildDevicePage(app: app, initialId: id, startNew: id == null)));

/// Opens BuildDevice from the start page: on the newest device, or a new one when there are none.
Future<void> showBuildDevice(BuildContext context, AppState app) {
  final ids = app.customLibrary.keys.toList();
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BuildDevicePage(app: app, initialId: ids.isEmpty ? null : ids.last, startNew: ids.isEmpty)));
}

/// BuildDevice: the user's devices on the left, the one being made or edited on the right.
class BuildDevicePage extends StatefulWidget {
  const BuildDevicePage({super.key, required this.app, this.initialId, this.startNew = false});

  final AppState app;
  final String? initialId;
  final bool startNew;

  @override
  State<BuildDevicePage> createState() => _BuildDevicePageState();
}

class _BuildDevicePageState extends State<BuildDevicePage> {
  final _editor = GlobalKey<DeviceMakerState>();
  late CustomDeviceSpec _spec;
  late bool _isNew;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final id = widget.initialId;
    final spec = id == null || widget.startNew ? null : widget.app.specOf(id);
    _spec = spec?.copy() ?? CustomDeviceSpec.starter();
    _isNew = spec == null;
  }

  /// Asks what to do with unsaved changes. True when it is fine to move on.
  Future<bool> _leaveEditor() async {
    final editor = _editor.currentState;
    if (editor == null || !editor.dirty) return true;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Simpan perubahan?'),
        content: Text('${editor.currentName} punya perubahan yang belum disimpan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'cancel'), child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: const Text('Buang')),
          FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('Simpan')),
        ],
      ),
    );
    if (choice == 'save') return editor.save();
    return choice == 'discard';
  }

  Future<void> _open(CustomDeviceSpec? spec) async {
    if (!await _leaveEditor() || !mounted) return;
    setState(() {
      _spec = spec?.copy() ?? CustomDeviceSpec.starter();
      _isNew = spec == null;
      _generation++;
    });
  }

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final text = await pickDeviceText();
      if (text == null) return;
      final error = widget.app.importCustomDevice(text);
      if (error != null) {
        messenger.showSnackBar(SnackBar(content: Text(error)));
        return;
      }
      final id = (jsonDecode(text) as Map<String, dynamic>)['id'] as String;
      await _open(widget.app.specOf(id));
    } on FormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _back() async {
    if (await _leaveEditor() && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: tokens.canvas,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(color: tokens.panel, border: Border(bottom: BorderSide(color: tokens.border))),
              child: Row(
                children: [
                  IconButton(key: const ValueKey('build-device-back'), tooltip: 'Kembali', onPressed: _back, icon: Icon(Icons.arrow_back, color: tokens.text)),
                  const SizedBox(width: 4),
                  Icon(Icons.memory, color: tokens.accent, size: 20),
                  const SizedBox(width: 8),
                  Text(kDeviceEditorName, style: plateText(18, tokens.text, weight: 700)),
                  const SizedBox(width: 14),
                  Text('Buat device sendiri dan program perilakunya dengan Sakti.', style: uiText(12.5, tokens.textMuted)),
                ],
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sidebar(tokens),
                  Expanded(
                    child: DeviceMaker(
                      key: _editor,
                      app: widget.app,
                      spec: _spec,
                      isNew: _isNew,
                      generation: _generation,
                      onSaved: () => setState(() => _isNew = false),
                      onDeleted: () => _open(null),
                      onNameChanged: () {
                        if (_isNew) setState(() {});
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sidebar(Tokens tokens) {
    final devices = widget.app.customDefs;
    return Container(
      width: 230,
      decoration: BoxDecoration(color: tokens.panel, border: Border(right: BorderSide(color: tokens.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: FilledButton.icon(key: const ValueKey('build-device-new'), onPressed: () => _open(null), icon: const Icon(Icons.add, size: 17), label: const Text('Device baru')),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: OutlinedButton.icon(key: const ValueKey('build-device-import'), onPressed: _import, icon: const Icon(Icons.file_open_outlined, size: 17), label: const Text('Impor .bwdevice')),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
            child: Text('Device saya (${devices.length})', style: uiText(12, tokens.textMuted, weight: 600)),
          ),
          Expanded(
            child: devices.isEmpty && !_isNew
                ? const SizedBox()
                : ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      if (_isNew) _deviceRow(tokens, null, _editor.currentState?.currentName ?? _spec.name, selected: true),
                      for (final def in devices.reversed) _deviceRow(tokens, def, def.name, selected: !_isNew && def.id == _spec.id),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _deviceRow(Tokens tokens, DeviceDef? def, String name, {required bool selected}) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: InkWell(
          key: ValueKey('build-device-item-${def?.id ?? 'new'}'),
          borderRadius: BorderRadius.circular(Radii.control),
          onTap: def == null || selected ? null : () => _open(widget.app.specOf(def.id)),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: selected ? tokens.accentSoft : null,
              borderRadius: BorderRadius.circular(Radii.control),
              border: Border.all(color: selected ? tokens.accent : Colors.transparent),
            ),
            child: Row(
              children: [
                SizedBox(width: 34, height: 40, child: def == null ? Icon(Icons.fiber_new_outlined, color: tokens.accent) : DeviceArt(def: def, state: def.defaultState, fit: BoxFit.contain)),
                const SizedBox(width: 10),
                Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: uiText(13, tokens.text, weight: selected ? 600 : 500))),
              ],
            ),
          ),
        ),
      );
}

/// Ready-made starting points: terminals, controls and a program that work together.
class _Starter {
  const _Starter(this.label, this.terminals, this.script, {this.controls = const [], this.screen = false, this.size = const (40, 60), this.designator = 'X'});

  final String label;
  final String designator;
  final List<(String, double, double)> terminals;
  final String script;
  final List<CustomControl Function()> controls;
  final bool screen;
  final (double, double) size;
}

final _starters = <_Starter>[
  _Starter('Saklar on/off', [('1', 0.5, 0.06), ('2', 0.5, 0.94)], '''# Klik untuk menyalakan dan mematikan.
keadaan: mati, nyala

saat diklik:
    jadi mati jika nyala selain itu nyala

sambung 1 ke 2 saat nyala
gambar ikut keadaan
'''),
  _Starter('MCB 1 kutub', [('1', 0.5, 0.06), ('2', 0.5, 0.94)], '''# MCB: trip seketika saat hubung singkat, pelan saat beban lebih.
keadaan: mati, nyala, trip
tetap RATING = 10 A
simpan panas = 0

saat diklik:
    jika nyala: jadi mati
    selain itu:
        jadi nyala
        panas = 0

sambung 1 ke 2 saat nyala

I = arus 1-2
jika I > 5 * RATING:
    jadi trip
panas = batasi(panas + ((I / RATING) ^ 2 - 1) * nilai(dt), 0, 100)
jika panas > 30:
    jadi trip

gambar ikut keadaan
''', size: (18, 80), designator: 'Q'),
  _Starter('Relay koil 24 V DC', [('A1', 0.2, 0.06), ('A2', 0.8, 0.06), ('11', 0.2, 0.94), ('12', 0.5, 0.94), ('14', 0.8, 0.94)], '''# Koil narik di atas 70 % tegangan, lepas di bawah 40 %.
keadaan: lepas, narik

V = tegangan A1-A2
jika V >= 16.8 V:
    jadi narik
atau jika V < 9.6 V:
    jadi lepas

sambung 11 ke 14 saat narik     # kontak NO
sambung 11 ke 12 saat lepas     # kontak NC
gambar ikut keadaan
''', designator: 'K'),
  _Starter('Timer tunda nyala', [('A1', 0.2, 0.06), ('A2', 0.8, 0.06), ('15', 0.3, 0.94), ('18', 0.7, 0.94)], '''# Mulai menghitung saat diberi tegangan; kontak 15-18 menutup setelah waktunya habis.
keadaan: diam, menghitung, habis
simpan berjalan = 0 s

jika tegangan A1-A2 < 180 V:
    jadi diam
    berjalan = 0 s
atau jika diam:
    jadi menghitung

jika menghitung:
    berjalan += dt
    jika berjalan >= slider "waktu" * 1 s:
        jadi habis

sambung 15 ke 18 saat habis
tampil "{bulat(berjalan, 1)}" di layar 1
''', controls: [_timeControl], screen: true, designator: 'KT'),
  _Starter('Sumber DC atur', [('+', 0.3, 0.94), ('-', 0.7, 0.94)], '''# Tegangan keluar mengikuti slider.
keadaan: nyala
V = slider "tegangan" * 1 V
keluarkan V di "+" "-"
tampil "{bulat(V, 1)}" di layar 1
''', controls: [_voltControl], screen: true, designator: 'G'),
];

CustomControl _timeControl() => CustomControl('waktu', 'Waktu', unit: 's', min: 0, max: 60, fallback: 5);
CustomControl _voltControl() => CustomControl('tegangan', 'Tegangan', unit: 'V', min: 0, max: 48, fallback: 24);

class DeviceMaker extends StatefulWidget {
  const DeviceMaker({super.key, required this.app, required this.spec, required this.isNew, this.generation = 0, this.onSaved, this.onDeleted, this.onNameChanged});

  final AppState app;
  final CustomDeviceSpec spec;
  final bool isNew;

  /// Changes when the page opens another device, so the editor starts over on it.
  final int generation;
  final VoidCallback? onSaved;
  final VoidCallback? onDeleted;

  /// The name field changed, for the page's list.
  final VoidCallback? onNameChanged;

  @override
  State<DeviceMaker> createState() => DeviceMakerState();
}

class DeviceMakerState extends State<DeviceMaker> with SingleTickerProviderStateMixin {
  late CustomDeviceSpec spec = widget.spec;
  late final TabController _tabs = TabController(length: 4, vsync: this, initialIndex: 2);
  String _baseline = '';

  /// The name as typed, for the page's list and prompts.
  String get currentName => _name.text.trim().isEmpty ? 'Device baru' : _name.text.trim();

  /// Whether anything changed since the device was opened or last saved.
  bool get dirty => _snapshot() != _baseline;

  String _snapshot() => jsonEncode((spec.copy()
        ..name = _name.text
        ..designator = _designator.text)
      .toJson());

  @override
  void didUpdateWidget(DeviceMaker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.generation == widget.generation) return;
    spec = widget.spec;
    _name.text = spec.name;
    _designator.text = spec.designator;
    _width.text = _fmt(spec.widthMm);
    _height.text = _fmt(spec.heightMm);
    _code.text = spec.script;
    _check = checkScript(spec.script);
    _selected = null;
    _message = null;
    _fieldGeneration++;
    _baseline = _snapshot();
  }

  /// Bumped when the fields that hold their own text must start over.
  int _fieldGeneration = 0;
  late final TextEditingController _name = TextEditingController(text: spec.name);
  late final TextEditingController _designator = TextEditingController(text: spec.designator);
  late final TextEditingController _width = TextEditingController(text: _fmt(spec.widthMm));
  late final TextEditingController _height = TextEditingController(text: _fmt(spec.heightMm));
  late final SaktiCodeController _code = SaktiCodeController(text: spec.script);
  ScriptCheck _check = const ScriptCheck();
  int? _selected;
  String? _message;

  /// Terminals snap to a grid of [_gridMm] millimetres while this is on.
  bool _grid = true;
  double _gridMm = 2.5;

  /// Where the pointer has dragged a terminal, before snapping.
  Offset? _dragRaw;

  /// A position as fractions of the body, moved to the nearest grid point when the grid is on.
  Offset _snap(Offset fraction) {
    final x = fraction.dx.clamp(0.0, 1.0), y = fraction.dy.clamp(0.0, 1.0);
    if (!_grid) return Offset(x, y);
    double to(double f, double size) => ((f * size / _gridMm).roundToDouble() * _gridMm / size).clamp(0.0, 1.0);
    return Offset(to(x, spec.widthMm), to(y, spec.heightMm));
  }

  @override
  void initState() {
    super.initState();
    _check = checkScript(spec.script);
    _baseline = _snapshot();
    _name.addListener(() {
      setState(() {});
      widget.onNameChanged?.call();
    });
    _code.addListener(() {
      if (_code.text == spec.script) return;
      spec.script = _code.text;
      setState(() => _check = checkScript(spec.script));
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    for (final c in [_name, _designator, _width, _height, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _fmt(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

  String _nextTerminalId() {
    final used = {for (final t in spec.terminals) t.id};
    for (var n = 1;; n++) {
      if (!used.contains('$n')) return '$n';
    }
  }

  void _addTerminal(Offset fraction) {
    final at = _snap(fraction);
    setState(() {
      spec.terminals.add(CustomTerminal(_nextTerminalId(), at.dx, at.dy));
      _selected = spec.terminals.length - 1;
      _tabs.index = 0;
    });
  }

  Future<void> _pickImage() async {
    try {
      final bytes = await pickImageBytes();
      if (bytes == null) return;
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        setState(() => _message = 'Gambar ini tidak bisa dibaca. Pakai PNG, JPG atau WebP.');
        return;
      }
      // Kept small: the picture is saved inside every project that uses the device.
      final scaled = decoded.width > 720 || decoded.height > 720
          ? img.copyResize(decoded, width: decoded.width >= decoded.height ? 720 : null, height: decoded.height > decoded.width ? 720 : null, interpolation: img.Interpolation.average)
          : decoded;
      setState(() {
        spec.image = img.encodePng(scaled);
        // The body takes the picture's proportions, keeping its width.
        spec.heightMm = (spec.widthMm * scaled.height / scaled.width).roundToDouble();
        _height.text = _fmt(spec.heightMm);
        _message = null;
      });
    } on FormatException catch (e) {
      setState(() => _message = e.message);
    }
  }

  void _applyStarter(_Starter starter) {
    setState(() {
      spec.terminals
        ..clear()
        ..addAll([for (final (id, x, y) in starter.terminals) CustomTerminal(id, x, y)]);
      spec.controls
        ..clear()
        ..addAll([for (final make in starter.controls) make()]);
      spec.screen = starter.screen;
      // The tag letter follows the example unless the user already chose one.
      if (_designator.text.trim().isEmpty || _designator.text.trim() == 'X') _designator.text = starter.designator;
      if (spec.image == null) {
        spec.widthMm = starter.size.$1;
        spec.heightMm = starter.size.$2;
        _width.text = _fmt(spec.widthMm);
        _height.text = _fmt(spec.heightMm);
      }
      _code.text = starter.script;
      _selected = null;
    });
  }

  /// Problems that stop saving, in plain words.
  String? _problem() {
    if (spec.terminals.isEmpty) return 'Tambahkan paling tidak satu terminal: klik pada gambar device.';
    final ids = <String>{};
    for (final t in spec.terminals) {
      final id = t.id.trim();
      if (id.isEmpty) return 'Ada terminal tanpa nama.';
      if (id.contains(' ') || id.contains(':')) return 'Nama terminal "$id" tidak boleh berisi spasi atau titik dua.';
      if (!ids.add(id)) return 'Nama terminal "$id" dipakai dua kali.';
    }
    final keys = <String>{};
    for (final c in spec.controls) {
      if (c.key.trim().isEmpty) return 'Ada kontrol tanpa nama.';
      if (!keys.add(c.key.trim())) return 'Nama kontrol "${c.key}" dipakai dua kali.';
      if (c.max <= c.min) return 'Kontrol "${c.key}": nilai maksimal harus lebih besar dari minimal.';
    }
    if (!_check.ok) return 'Program masih salah. ${_check.error}';
    return null;
  }

  /// Saves into the library. False, with the reason shown, when the device cannot be saved yet.
  bool save() {
    final problem = _problem();
    if (problem != null) {
      setState(() => _message = problem);
      return false;
    }
    spec.name = _name.text;
    spec.designator = _designator.text;
    for (final t in spec.terminals) {
      t.id = t.id.trim();
    }
    widget.app.saveCustomDevice(spec);
    _baseline = _snapshot();
    setState(() => _message = '${spec.name.trim()} disimpan. Device ada di library, kelompok "Device buatan".');
    widget.onSaved?.call();
    return true;
  }

  Future<void> _export() async {
    spec.name = _name.text;
    spec.designator = _designator.text;
    if (_problem() != null) {
      setState(() => _message = 'Simpan dulu device yang benar sebelum dibagikan. ${_problem()}');
      return;
    }
    if (!save()) return;
    final saved = await saveDeviceText(spec.name, widget.app.exportCustomDevice(spec.id));
    if (mounted && saved) setState(() => _message = 'Device disimpan sebagai file .bwdevice. Kirim file itu ke temanmu, lalu buka lewat "Impor device".');
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus device?'),
        content: Text('${spec.name} dihapus dari library. Proyek yang sudah memakainya tetap menyimpan salinannya.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    widget.app.deleteCustomDevice(spec.id);
    _baseline = _snapshot();
    widget.onDeleted?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Material(
      color: tokens.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(tokens),
          Divider(height: 1, color: tokens.border),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 4, child: _previewPane(tokens)),
                VerticalDivider(width: 1, color: tokens.border),
                Expanded(flex: 6, child: _editorPane(tokens)),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _footer(tokens),
        ],
      ),
    );
  }

  Widget _header(Tokens tokens) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
        child: Row(
          children: [
            Icon(Icons.memory, color: tokens.accent, size: 22),
            const SizedBox(width: 10),
            Text(widget.isNew ? 'Device baru' : 'Ubah device', style: uiText(16, tokens.text, weight: 600)),
            const SizedBox(width: 20),
            SizedBox(
              width: 260,
              child: TextField(
                key: const ValueKey('maker-name'),
                controller: _name,
                style: uiText(14, tokens.text),
                decoration: const InputDecoration(labelText: 'Nama device', isDense: true),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 90,
              child: TextField(
                key: const ValueKey('maker-designator'),
                controller: _designator,
                style: uiText(14, tokens.text),
                inputFormatters: [LengthLimitingTextInputFormatter(4)],
                decoration: const InputDecoration(labelText: 'Kode tag', helperText: 'Q, K, KT…', isDense: true),
              ),
            ),
            const Spacer(),
            PopupMenuButton<_Starter>(
              key: const ValueKey('maker-starters'),
              tooltip: 'Ganti terminal, kontrol dan program dengan contoh siap pakai',
              onSelected: _applyStarter,
              itemBuilder: (_) => [for (final s in _starters) PopupMenuItem(value: s, child: Text(s.label))],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(children: [
                  Icon(Icons.auto_awesome_outlined, size: 18, color: tokens.accent),
                  const SizedBox(width: 6),
                  Text('Mulai dari contoh', style: uiText(13, tokens.accent, weight: 600)),
                ]),
              ),
            ),
          ],
        ),
      );

  Widget _previewPane(Tokens tokens) {
    final ratio = spec.widthMm / spec.heightMm;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Klik pada gambar untuk menambah terminal. Seret titiknya untuk memindah.', style: uiText(12, tokens.textMuted, height: 1.35)),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              decoration: BoxDecoration(color: tokens.canvas, borderRadius: BorderRadius.circular(Radii.control), border: Border.all(color: tokens.border)),
              padding: const EdgeInsets.all(18),
              child: Center(
                child: AspectRatio(
                  aspectRatio: ratio,
                  child: LayoutBuilder(builder: (context, box) => _preview(tokens, box.biggest)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('maker-image'),
                  onPressed: _pickImage,
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: Text(spec.image == null ? 'Pilih gambar' : 'Ganti gambar'),
                ),
              ),
              if (spec.image != null) ...[
                const SizedBox(width: 8),
                IconButton(tooltip: 'Pakai kotak bergambar nama', onPressed: () => setState(() => spec.image = null), icon: const Icon(Icons.hide_image_outlined)),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _numberField('maker-width', _width, 'Lebar (mm)', (v) => spec.widthMm = v.clamp(6, 600))),
              const SizedBox(width: 10),
              Expanded(child: _numberField('maker-height', _height, 'Tinggi (mm)', (v) => spec.heightMm = v.clamp(6, 600))),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Checkbox(key: const ValueKey('maker-grid'), value: _grid, onChanged: (v) => setState(() => _grid = v ?? true)),
              Text('Grid', style: uiText(13, tokens.text)),
              const SizedBox(width: 10),
              DropdownButton<double>(
                key: const ValueKey('maker-grid-step'),
                value: _gridMm,
                underline: const SizedBox(),
                items: [for (final mm in const [1.0, 2.5, 5.0, 10.0]) DropdownMenuItem(value: mm, child: Text('${mm == mm.roundToDouble() ? mm.round() : mm} mm'))],
                onChanged: _grid ? (v) => setState(() => _gridMm = v ?? 2.5) : null,
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const ValueKey('maker-tidy'),
                onPressed: _grid && spec.terminals.isNotEmpty
                    ? () => setState(() {
                          for (final t in spec.terminals) {
                            final at = _snap(Offset(t.x, t.y));
                            t.x = at.dx;
                            t.y = at.dy;
                          }
                        })
                    : null,
                child: const Text('Rapikan terminal'),
              ),
            ],
          ),
          CheckboxListTile(
            key: const ValueKey('maker-screen'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: spec.screen,
            onChanged: (v) => setState(() => spec.screen = v ?? false),
            title: Text('Tampilkan layar', style: uiText(13, tokens.text)),
            subtitle: Text('Teks dari tampil ... di layar 1', style: uiText(11, tokens.textMuted)),
          ),
        ],
      ),
    );
  }

  Widget _preview(Tokens tokens, Size area) {
    final def = _previewDef();
    return GestureDetector(
      key: const ValueKey('maker-preview'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _addTerminal(Offset(d.localPosition.dx / area.width, d.localPosition.dy / area.height)),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: DeviceArt(def: def, state: _check.states.isEmpty ? '' : _check.states.first, width: area.width, height: area.height)),
          if (_grid) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _GridPainter(spec.widthMm, spec.heightMm, _gridMm, tokens.accent)))),
          if (spec.screen)
            Positioned(left: 0.1 * area.width, top: 0.16 * area.height, width: 0.8 * area.width, height: 0.16 * area.height, child: const DeviceScreen(text: '12.3')),
          for (final (i, t) in spec.terminals.indexed)
            Positioned(
              left: t.x * area.width - 11,
              top: t.y * area.height - 11,
              child: GestureDetector(
                onTap: () => setState(() {
                  _selected = i;
                  _tabs.index = 0;
                }),
                onPanStart: (_) => _dragRaw = Offset(t.x, t.y),
                onPanUpdate: (d) => setState(() {
                  final raw = (_dragRaw ?? Offset(t.x, t.y)) + Offset(d.delta.dx / area.width, d.delta.dy / area.height);
                  _dragRaw = raw;
                  final at = _snap(raw);
                  t.x = at.dx;
                  t.y = at.dy;
                  _selected = i;
                }),
                onPanEnd: (_) => _dragRaw = null,
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (_selected == i ? tokens.accent : const Color(0xFF2B3138)).withValues(alpha: 0.88),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: FittedBox(child: Padding(padding: const EdgeInsets.all(3), child: Text(t.id, style: uiText(10, Colors.white, weight: 700)))),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The definition as it stands, for the preview. Terminal dots are drawn on top, so the box draws none.
  DeviceDef _previewDef() => DeviceDef.fromJson(spec.toJson()
    ..['terminals'] = <Map<String, dynamic>>[]
    ..['name'] = _name.text.trim().isEmpty ? 'Device' : _name.text.trim());

  Widget _numberField(String key, TextEditingController controller, String label, void Function(double) apply) => TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
        decoration: InputDecoration(labelText: label, isDense: true),
        onChanged: (text) {
          final value = double.tryParse(text.replaceAll(',', '.'));
          if (value != null && value > 0) setState(() => apply(value));
        },
      );

  Widget _editorPane(Tokens tokens) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            controller: _tabs,
            labelColor: tokens.accent,
            unselectedLabelColor: tokens.textMuted,
            indicatorColor: tokens.accent,
            labelStyle: uiText(13, tokens.text, weight: 600),
            tabs: [
              Tab(key: const ValueKey('maker-tab-terminals'), text: 'Terminal (${spec.terminals.length})'),
              Tab(key: const ValueKey('maker-tab-controls'), text: 'Kontrol (${spec.controls.length})'),
              Tab(key: const ValueKey('maker-tab-program'), child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('Program'),
                const SizedBox(width: 6),
                Icon(_check.ok ? Icons.check_circle : Icons.error, size: 15, color: _check.ok ? tokens.run : tokens.error),
              ])),
              const Tab(key: ValueKey('maker-tab-test'), text: 'Coba'),
            ],
          ),
          Divider(height: 1, color: tokens.border),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              physics: const NeverScrollableScrollPhysics(),
              children: [_terminalsTab(tokens), _controlsTab(tokens), _programTab(tokens), DeviceTestBench(spec: spec, check: _check)],
            ),
          ),
        ],
      );

  Widget _terminalsTab(Tokens tokens) {
    if (spec.terminals.isEmpty) {
      return Center(child: Text('Belum ada terminal. Klik pada gambar device di kiri untuk menambah.', style: uiText(13, tokens.textMuted)));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Nama terminal dipakai di program, misalnya sambung 1 ke 2 atau tegangan A1-A2.', style: uiText(12, tokens.textMuted, height: 1.35)),
        const SizedBox(height: 10),
        for (final (i, t) in spec.terminals.indexed)
          Container(
            key: ValueKey('maker-terminal-$i'),
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _selected == i ? tokens.accentSoft : null,
              borderRadius: BorderRadius.circular(Radii.control),
              border: Border.all(color: _selected == i ? tokens.accent : tokens.border),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 120,
                  child: TextFormField(
                    key: ValueKey('maker-terminal-id-$_fieldGeneration-$i-${spec.terminals.length}'),
                    initialValue: t.id,
                    style: uiText(14, tokens.text, weight: 600),
                    decoration: const InputDecoration(labelText: 'Nama', isDense: true, border: InputBorder.none),
                    onTap: () => setState(() => _selected = i),
                    onChanged: (v) => setState(() => t.id = v),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: t.wiringClass,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(value: 'power', child: Text('Daya')),
                    DropdownMenuItem(value: 'control', child: Text('Kontrol')),
                  ],
                  onChanged: (v) => setState(() => t.wiringClass = v ?? 'power'),
                ),
                const Spacer(),
                Text('${(t.x * 100).round()} %, ${(t.y * 100).round()} %', style: uiText(12, tokens.textMuted)),
                IconButton(
                  tooltip: 'Hapus terminal',
                  onPressed: () => setState(() {
                    spec.terminals.removeAt(i);
                    _selected = null;
                  }),
                  icon: Icon(Icons.delete_outline, size: 19, color: tokens.textMuted),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _controlsTab(Tokens tokens) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Slider yang bisa digeser saat simulasi berjalan. Program membacanya dengan slider "nama".', style: uiText(12, tokens.textMuted, height: 1.35)),
          const SizedBox(height: 10),
          for (final (i, c) in spec.controls.indexed)
            Container(
              key: ValueKey('maker-control-$_fieldGeneration-$i-${spec.controls.length}'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.control), border: Border.all(color: tokens.border)),
              child: Row(
                children: [
                  _cell(110, 'Nama', c.key, (v) => c.key = v.trim()),
                  _cell(140, 'Label', c.label, (v) => c.label = v),
                  _cell(60, 'Satuan', c.unit, (v) => c.unit = v),
                  _cell(70, 'Min', _fmt(c.min), (v) => c.min = double.tryParse(v) ?? c.min, number: true),
                  _cell(70, 'Maks', _fmt(c.max), (v) => c.max = double.tryParse(v) ?? c.max, number: true),
                  _cell(70, 'Awal', _fmt(c.fallback), (v) => c.fallback = double.tryParse(v) ?? c.fallback, number: true),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Hapus kontrol',
                    onPressed: () => setState(() => spec.controls.removeAt(i)),
                    icon: Icon(Icons.delete_outline, size: 19, color: tokens.textMuted),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('maker-add-control'),
              onPressed: () => setState(() => spec.controls.add(CustomControl('kontrol${spec.controls.length + 1}', 'Kontrol ${spec.controls.length + 1}'))),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Tambah slider'),
            ),
          ),
        ],
      );

  Widget _cell(double width, String label, String value, void Function(String) onChanged, {bool number = false}) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: SizedBox(
          width: width,
          child: TextFormField(
            initialValue: value,
            keyboardType: number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
            decoration: InputDecoration(labelText: label, isDense: true),
            onChanged: (v) => setState(() => onChanged(v)),
          ),
        ),
      );

  Widget _programTab(Tokens tokens) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(color: const Color(0xFF1F2328), borderRadius: BorderRadius.circular(Radii.control)),
                child: TextField(
                  key: const ValueKey('maker-code'),
                  controller: _code,
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5, height: 1.55, color: Color(0xFFE9E5DC)),
                  cursorColor: const Color(0xFFF2A900),
                  decoration: const InputDecoration(border: InputBorder.none, contentPadding: EdgeInsets.all(14), filled: false),
                  inputFormatters: [_TabToSpaces()],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(_check.ok ? Icons.check_circle_outline : Icons.error_outline, size: 18, color: _check.ok ? tokens.run : tokens.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _check.ok
                        ? (_check.states.isEmpty ? 'Program terbaca.' : 'Program terbaca. Keadaan: ${_check.states.join(', ')}.')
                        : _check.error!,
                    key: const ValueKey('maker-check'),
                    style: uiText(13, _check.ok ? tokens.text : tokens.error, height: 1.35),
                  ),
                ),
                TextButton(
                  onPressed: () => launchUrl(Uri.parse('https://ripver.github.io/sakti/panduan/13-device.html')),
                  child: const Text('Panduan Sakti'),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _footer(Tokens tokens) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Row(
          children: [
            if (!widget.isNew)
              TextButton.icon(
                onPressed: _delete,
                icon: Icon(Icons.delete_outline, size: 18, color: tokens.error),
                label: Text('Hapus', style: TextStyle(color: tokens.error)),
              ),
            TextButton.icon(key: const ValueKey('maker-export'), onPressed: _export, icon: const Icon(Icons.ios_share, size: 18), label: const Text('Bagikan (.bwdevice)')),
            const SizedBox(width: 12),
            Expanded(
              child: _message == null
                  ? const SizedBox()
                  : Text(_message!, key: const ValueKey('maker-message'), maxLines: 2, overflow: TextOverflow.ellipsis, style: uiText(12.5, tokens.textMuted, height: 1.35)),
            ),
            const SizedBox(width: 12),
            FilledButton(key: const ValueKey('maker-save'), onPressed: save, child: Text(widget.isNew ? 'Simpan ke library' : 'Simpan perubahan')),
          ],
        ),
      );
}

/// A tab key typed in the code inserts four spaces, as Sakti blocks are indented.
class _TabToSpaces extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!newValue.text.contains('\t')) return newValue;
    final text = newValue.text.replaceAll('\t', '    ');
    final shift = text.length - newValue.text.length;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: newValue.selection.end + shift));
  }
}

/// Colours Sakti code as it is typed: keywords, numbers with units, strings and comments.
class SaktiCodeController extends TextEditingController {
  SaktiCodeController({super.text});

  static const _keyword = Color(0xFFF2B84B);
  static const _string = Color(0xFFA9C99A);
  static const _number = Color(0xFF9CC3E6);
  static const _comment = Color(0xFF858B94);

  static final Set<String> _keywords = {
    ...'jika if elif else selain itu selainnya atau selama while untuk for dalam in dari from sampai ke to langkah step ulangi repeat kali times berhenti break lanjut continue lewati pass fungsi function def kembalikan return kelas class ini this induk super coba try tangkap catch akhirnya finally lempar throw pilih match kasus case lainnya default benar true salah false kosong none null dan and or bukan not tetap const simpan var global pastikan assert mod xor'
        .split(' '),
    ...'keadaan states jadi become saat when diklik clicked ditekan pressed dilepas released masuk enter setiap every sambung connect keluarkan output tampil show layar screen gambar image ikut follows arus current tegangan voltage frekuensi frequency masukan input slider kontrol control'
        .split(' '),
  };

  static final _token = RegExp(r'''(#.*$)|("(?:[^"\\]|\\.)*"?|'(?:[^'\\]|\\.)*'?)|(\b0[xbo][0-9a-fA-F_]+\b|\b\d[\d_]*(?:\.\d+)?(?:\s?(?:[nuµmkMG]?(?:A|V|VA|W|Wh|Ω|ohm|Hz|s|S|F|H|J)\b|%))?)|([A-Za-z_À-ɏ][\wÀ-ɏ]*)''', multiLine: true);

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
      final word = m.group(0)!;
      Color? color;
      if (m.group(1) != null) {
        color = _comment;
      } else if (m.group(2) != null) {
        color = _string;
      } else if (m.group(3) != null) {
        color = _number;
      } else if (_keywords.contains(word)) {
        color = _keyword;
      }
      spans.add(TextSpan(text: word, style: color == null ? null : TextStyle(color: color)));
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return TextSpan(style: style, children: spans);
  }
}

/// Runs the program alone, with no circuit: the user sets the readings by hand and sees what the device decides.
class DeviceTestBench extends StatefulWidget {
  const DeviceTestBench({super.key, required this.spec, required this.check});

  final CustomDeviceSpec spec;
  final ScriptCheck check;

  @override
  State<DeviceTestBench> createState() => _DeviceTestBenchState();
}

class _Reading {
  _Reading(this.a, this.b);

  String a;
  String b;
  bool amps = false;
  double value = 0;
}

class _DeviceTestBenchState extends State<DeviceTestBench> {
  SaktiDevice? _device;
  ConsoleHost? _host;
  String _runningScript = '';
  Timer? _timer;
  String? _error;
  final List<_Reading> _readings = [];
  final Set<String> _inputs = {};
  final Map<String, double> _controls = {};
  final List<String> _log = [];

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<String> get _terminals => [for (final t in widget.spec.terminals) t.id];

  void _start() {
    _timer?.cancel();
    final host = ConsoleHost((line) => _log.add(line));
    _log.clear();
    try {
      final device = SaktiDevice(widget.spec.script, host: host)..start();
      _device = device;
      _host = host;
      _runningScript = widget.spec.script;
      _error = null;
      _feed();
      device.step(0);
      _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _act((d) => d.step(0.1)));
    } on SaktiError catch (e) {
      _device = null;
      _error = e.toString();
    }
    setState(() {});
  }

  void _stop() {
    _timer?.cancel();
    setState(() {
      _timer = null;
      _device = null;
    });
  }

  /// Hands the hand-set readings to the program.
  void _feed() {
    final host = _host;
    if (host == null) return;
    host.currents.clear();
    host.voltages.clear();
    for (final r in _readings) {
      (r.amps ? host.currents : host.voltages)[ConsoleHost.key(r.a, r.b)] = r.value;
    }
    host.inputs
      ..clear()
      ..addAll(_inputs);
    host.controls
      ..clear()
      ..addAll({for (final c in widget.spec.controls) c.key: _controls[c.key] ?? c.fallback});
  }

  void _act(void Function(SaktiDevice) action) {
    final device = _device;
    if (device == null) return;
    _feed();
    try {
      action(device);
    } on SaktiError catch (e) {
      _timer?.cancel();
      _timer = null;
      _error = e.toString();
      _device = null;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final host = _host;
    final running = _device != null;
    final stale = running && _runningScript != widget.spec.script;
    final closed = host == null ? const <String>[] : [for (final e in host.connections.entries) if (e.value) e.key];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Jalankan program tanpa rangkaian. Atur sendiri tegangan, arus dan masukan, lalu lihat apa yang diputuskan device.', style: uiText(12.5, tokens.textMuted, height: 1.35)),
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton.icon(
              key: const ValueKey('bench-start'),
              onPressed: widget.check.ok ? _start : null,
              icon: Icon(running ? Icons.restart_alt : Icons.play_arrow, size: 18),
              label: Text(running ? 'Mulai ulang' : 'Jalankan'),
            ),
            const SizedBox(width: 8),
            if (running) OutlinedButton.icon(onPressed: _stop, icon: const Icon(Icons.stop, size: 18), label: const Text('Berhenti')),
            const SizedBox(width: 16),
            if (running) ...[
              OutlinedButton(key: const ValueKey('bench-click'), onPressed: () => _act((d) => d
                  ..click()
                  ..step(0)), child: const Text('Klik')),
              const SizedBox(width: 8),
              Listener(
                onPointerDown: (_) => _act((d) => d
                  ..press()
                  ..step(0)),
                onPointerUp: (_) => _act((d) => d
                  ..release()
                  ..step(0)),
                child: OutlinedButton(onPressed: () {}, child: const Text('Tekan dan tahan')),
              ),
            ],
          ],
        ),
        if (!widget.check.ok) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Perbaiki programnya dulu.', style: uiText(12.5, tokens.error))),
        if (stale) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Program sudah berubah. Mulai ulang untuk mencoba versi baru.', style: uiText(12.5, tokens.warning))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, key: const ValueKey('bench-error'), style: uiText(13, tokens.error, height: 1.35))),
        const SizedBox(height: 16),
        _section(tokens, 'Hasil'),
        _info(tokens, 'Keadaan', _device?.state ?? '-', key: const ValueKey('bench-state')),
        _info(tokens, 'Tersambung', closed.isEmpty ? 'tidak ada' : closed.join(', '), key: const ValueKey('bench-closed')),
        if (host != null)
          for (final e in host.outputs.entries)
            if (e.value.$1 != 0) _info(tokens, 'Keluaran ${e.key}', e.value.$2 > 0 ? '${_num(e.value.$1)} V, ${_num(e.value.$2)} Hz' : '${_num(e.value.$1)} V DC'),
        if (host != null)
          for (final e in host.screens.entries) _info(tokens, 'Layar ${e.key}', e.value),
        _info(tokens, 'Waktu', running ? '${_device!.time.toStringAsFixed(1)} s' : '-'),
        const SizedBox(height: 16),
        _section(tokens, 'Tegangan dan arus'),
        for (final (i, r) in _readings.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                DropdownButton<bool>(
                  value: r.amps,
                  items: const [DropdownMenuItem(value: false, child: Text('Tegangan')), DropdownMenuItem(value: true, child: Text('Arus'))],
                  onChanged: (v) => setState(() => r.amps = v ?? false),
                ),
                const SizedBox(width: 10),
                _terminalPick(r.a, (v) => r.a = v),
                const Text('  -  '),
                _terminalPick(r.b, (v) => r.b = v),
                const SizedBox(width: 10),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    initialValue: _num(r.value),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: InputDecoration(isDense: true, suffixText: r.amps ? 'A' : 'V'),
                    onChanged: (v) => r.value = double.tryParse(v.replaceAll(',', '.')) ?? r.value,
                  ),
                ),
                IconButton(onPressed: () => setState(() => _readings.removeAt(i)), icon: Icon(Icons.close, size: 17, color: tokens.textMuted)),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('bench-add-reading'),
            onPressed: _terminals.length < 2 ? null : () => setState(() => _readings.add(_Reading(_terminals[0], _terminals[1]))),
            icon: const Icon(Icons.add, size: 17),
            label: const Text('Tambah pembacaan'),
          ),
        ),
        const SizedBox(height: 12),
        _section(tokens, 'Masukan digital'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in _terminals)
              FilterChip(label: Text(t), selected: _inputs.contains(t), onSelected: (on) => setState(() => on ? _inputs.add(t) : _inputs.remove(t))),
          ],
        ),
        if (widget.spec.controls.isNotEmpty) ...[
          const SizedBox(height: 16),
          _section(tokens, 'Kontrol'),
          for (final c in widget.spec.controls)
            Row(
              children: [
                SizedBox(width: 110, child: Text(c.label, style: uiText(13, tokens.text))),
                Expanded(
                  child: Slider(
                    min: c.min,
                    max: c.max <= c.min ? c.min + 1 : c.max,
                    value: (_controls[c.key] ?? c.fallback).clamp(c.min, c.max <= c.min ? c.min + 1 : c.max),
                    onChanged: (v) => setState(() => _controls[c.key] = v),
                  ),
                ),
                SizedBox(width: 70, child: Text('${_num(_controls[c.key] ?? c.fallback)} ${c.unit}', style: uiText(13, tokens.text))),
              ],
            ),
        ],
        if (_log.isNotEmpty) ...[
          const SizedBox(height: 16),
          _section(tokens, 'Tulisan program'),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: tokens.canvas, borderRadius: BorderRadius.circular(Radii.control)),
            child: Text(_log.reversed.take(12).toList().reversed.join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
          ),
        ],
      ],
    );
  }

  static String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(2);

  Widget _terminalPick(String value, void Function(String) set) => DropdownButton<String>(
        value: _terminals.contains(value) ? value : (_terminals.isEmpty ? null : _terminals.first),
        items: [for (final t in _terminals) DropdownMenuItem(value: t, child: Text(t))],
        onChanged: (v) => setState(() => set(v ?? value)),
      );

  Widget _section(Tokens tokens, String text) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(text, style: uiText(12, tokens.textMuted, weight: 600)));

  Widget _info(Tokens tokens, String label, String value, {Key? key}) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 110, child: Text(label, style: uiText(12.5, tokens.textMuted))),
            Expanded(child: Text(value, key: key, style: uiText(13, tokens.text, weight: 500))),
          ],
        ),
      );
}

/// Grid lines over the device body, every [step] millimetres, with a stronger line every fourth.
class _GridPainter extends CustomPainter {
  _GridPainter(this.widthMm, this.heightMm, this.step, this.color);

  final double widthMm;
  final double heightMm;
  final double step;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fine = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..strokeWidth = 1;
    final major = Paint()
      ..color = color.withValues(alpha: 0.34)
      ..strokeWidth = 1;
    // Too dense to see on a small preview: draw every other line instead.
    final px = size.width / widthMm * step;
    final skip = px < 5 ? 2 : 1;
    var i = 0;
    for (var mm = 0.0; mm <= widthMm + 1e-6; mm += step, i++) {
      if (i % skip != 0) continue;
      final x = mm / widthMm * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), i % 4 == 0 ? major : fine);
    }
    i = 0;
    for (var mm = 0.0; mm <= heightMm + 1e-6; mm += step, i++) {
      if (i % skip != 0) continue;
      final y = mm / heightMm * size.height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), i % 4 == 0 ? major : fine);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.widthMm != widthMm || old.heightMm != heightMm || old.step != step || old.color != color;
}
