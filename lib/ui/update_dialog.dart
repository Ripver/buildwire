import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../update_launch_stub.dart' if (dart.library.io) '../update_launch_io.dart';
import '../updater.dart';
import 'theme.dart';

/// Checks GitHub for a newer BuildWire and, if there is one, downloads its installer and runs it.
Future<void> showUpdateCheck(BuildContext context, {Future<ReleaseInfo> Function()? fetch}) =>
    showDialog<void>(context: context, builder: (_) => _UpdateDialog(fetch: fetch ?? fetchLatestRelease));

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.fetch});

  final Future<ReleaseInfo> Function() fetch;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  ReleaseInfo? _release;
  String? _error;
  double? _progress;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final release = await widget.fetch();
      if (mounted) setState(() => _release = release);
    } catch (_) {
      if (mounted) setState(() => _error = 'Tidak bisa menghubungi GitHub. Periksa koneksi internet lalu coba lagi.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  bool get _newer => _release != null && isNewerVersion(_release!.version, kAppVersion);

  Future<void> _install() async {
    final release = _release!;
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      final path = await downloadInstaller(release.assetUrl!, release.assetName ?? 'buildwire-setup.exe', (p) {
        if (mounted) setState(() => _progress = p);
      });
      await runInstallerAndQuit(path);
    } catch (_) {
      if (mounted) {
        setState(() {
          _progress = null;
          _error = 'Download gagal. Coba lagi, atau unduh dari halaman rilis.';
        });
      }
    }
  }

  Future<void> _openPage() async {
    final url = Uri.parse(_release?.pageUrl ?? 'https://github.com/Ripver/buildwire/releases/latest');
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final release = _release;
    final children = <Widget>[];
    if (_checking) {
      children.addAll([
        const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Text('Memeriksa versi terbaru…', style: uiText(13, tokens.textMuted)),
      ]);
    } else if (release != null && !_newer) {
      children.add(Text('BuildWire sudah versi terbaru ($kAppVersion).', key: const ValueKey('update-latest'), style: uiText(13.5, tokens.text)));
    } else if (release != null) {
      final size = release.assetSize == null ? '' : ' (${(release.assetSize! / 1e6).toStringAsFixed(0)} MB)';
      children.addAll([
        Text('Versi ${release.version} tersedia. Versi ini $kAppVersion.', key: const ValueKey('update-available'), style: uiText(13.5, tokens.text, weight: 600)),
        if (release.notes.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: Text(release.notes.replaceAll('\r', '').replaceAll(RegExp(r'^#+\s*', multiLine: true), ''), style: uiText(12.5, tokens.textMuted, height: 1.45)),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (_progress != null) ...[
          LinearProgressIndicator(value: _progress == 0 ? null : _progress),
          const SizedBox(height: 6),
          Text(
            _progress! >= 1 ? 'Membuka installer…' : 'Mengunduh${size.isEmpty ? '' : size}… ${(_progress! * 100).round()}%',
            style: uiText(12, tokens.textMuted),
          ),
        ] else if (canInstallUpdates && release.assetUrl != null)
          Text('BuildWire akan ditutup lalu installer dibuka. Simpan proyek dulu.', style: uiText(12, tokens.textMuted)),
      ]);
    }
    if (_error != null) {
      children.addAll([const SizedBox(height: 10), Text(_error!, style: uiText(12.5, tokens.error))]);
    }
    final downloading = _progress != null;
    return AlertDialog(
      backgroundColor: tokens.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.dialog)),
      title: Text('Cek update', style: uiText(16, tokens.text, weight: 700)),
      content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: children)),
      actions: [
        if (_error != null && release == null) TextButton(onPressed: _check, child: const Text('Coba lagi')),
        if (release != null && _newer) TextButton(onPressed: downloading ? null : _openPage, child: const Text('Halaman rilis')),
        TextButton(onPressed: downloading ? null : () => Navigator.of(context).pop(), child: Text(_newer ? 'Nanti' : 'Tutup')),
        if (release != null && _newer && canInstallUpdates && release.assetUrl != null)
          FilledButton(
            key: const ValueKey('update-install'),
            onPressed: downloading ? null : _install,
            child: const Text('Download & pasang'),
          ),
      ],
    );
  }
}
