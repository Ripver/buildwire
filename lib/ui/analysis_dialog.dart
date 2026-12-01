import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../sim/analysis.dart';
import 'theme.dart';

/// The installation study: load flow, cables, short circuits, disconnection and selectivity, with what to fix.
Future<void> showAnalysis(BuildContext context, AppState app) {
  final report = app.analyze();
  return showDialog<void>(context: context, builder: (_) => AnalysisDialog(app: app, report: report));
}

class AnalysisDialog extends StatelessWidget {
  const AnalysisDialog({super.key, required this.app, required this.report});

  final AppState app;
  final InstallationReport report;

  static String _n(double v) => v >= 100 ? v.toStringAsFixed(0) : (v >= 10 ? v.toStringAsFixed(1) : v.toStringAsFixed(2));

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final size = MediaQuery.sizeOf(context);
    Widget section(String title, String subtitle, List<Widget> rows) => Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: uiText(14, tokens.text, weight: 600)),
              if (subtitle.isNotEmpty) Text(subtitle, style: uiText(11.5, tokens.textMuted, height: 1.35)),
              const SizedBox(height: 8),
              if (rows.isEmpty) Text('Tidak ada.', style: uiText(12.5, tokens.textMuted)) else ...rows,
            ],
          ),
        );
    Widget line(bool ok, String main, [String detail = '']) => Container(
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: ok ? tokens.panel : tokens.error.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(Radii.control),
            border: Border.all(color: ok ? tokens.border : tokens.error.withValues(alpha: 0.5)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(ok ? Icons.check_circle_outline : Icons.error_outline, size: 17, color: ok ? tokens.run : tokens.error),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(main, style: uiText(12.5, tokens.text, weight: 500)),
                    if (detail.isNotEmpty) Text(detail, style: uiText(11.5, ok ? tokens.textMuted : tokens.error, height: 1.35)),
                  ],
                ),
              ),
            ],
          ),
        );

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: size.width.clamp(600, 920),
        height: size.height.clamp(480, 820),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Icon(Icons.analytics_outlined, color: tokens.accent),
                  const SizedBox(width: 10),
                  Text('Analisis instalasi', style: uiText(16, tokens.text, weight: 600)),
                  const SizedBox(width: 14),
                  Container(
                    key: const ValueKey('analysis-summary'),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: report.problems == 0 ? tokens.run.withValues(alpha: 0.12) : tokens.error.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(Radii.control),
                    ),
                    child: Text(report.problems == 0 ? 'Tidak ada temuan' : '${report.problems} temuan',
                        style: uiText(12, report.problems == 0 ? tokens.run : tokens.error, weight: 600)),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    key: const ValueKey('analysis-copy'),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: report.toText(app.project.name)));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Laporan disalin.')));
                    },
                    icon: const Icon(Icons.copy, size: 17),
                    label: const Text('Salin laporan'),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context), icon: Icon(Icons.close, color: tokens.textMuted)),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (!app.running)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text('Simulasi tidak berjalan: beban yang dikendalikan kontaktor dianggap mati. Jalankan simulasi dan nyalakan beban untuk menganalisis beban penuh.',
                          style: uiText(12.5, tokens.warning, height: 1.4)),
                    ),
                  section('Beban dan jatuh tegangan', 'Batas: 3 % penerangan, 5 % beban lain (IEC 60364-5-52 lampiran G).', [
                    for (final l in report.loads)
                      line(l.ok, '${l.tag}  ${l.name}', '${_n(l.volts)} V dari ${_n(l.nominal)} V, turun ${l.dropPercent.toStringAsFixed(2)} %, ${_n(l.amps)} A, ${_n(l.watts)} W'),
                  ]),
                  section('Sumber', '', [
                    for (final s in report.sources)
                      line(true, s.tag, 'P ${_n(s.p / 1000)} kW · Q ${_n(s.q / 1000)} kvar · S ${_n(s.s / 1000)} kVA · cos φ ${s.pf.toStringAsFixed(2)}'),
                  ]),
                  section('Kabel', 'Kuat hantar arus: IEC 60364-5-52 tabel B.52.4, metode C, PVC, 30 °C. Penampang di bawah 1,5 mm² tidak dinilai.', [
                    for (final c in report.cables)
                      line(
                        c.ok,
                        '${c.from} → ${c.to}  ${_n(c.gauge)} mm², ${_n(c.lengthM)} m',
                        '${_n(c.amps)} A${c.iz == null ? '' : ' dari ${_n(c.iz!)} A'}, turun ${_n(c.dropV)} V${c.ok ? '' : '. Pakai minimal ${suggestCable(c.amps)}.'}',
                      ),
                  ]),
                  section('Pengaman dan hubung singkat', 'Ib ≤ In ≤ Iz, kapasitas putus, dan arus gangguan di ujung sirkuit untuk trip magnetik (IEC 60364-4-41).', [
                    for (final p in report.protection)
                      line(
                        p.ok,
                        '${p.tag}  ${p.label} ${_n(p.inA)} A',
                        [
                          'Ib ${_n(p.ib)} A${p.iz == null ? '' : ', Iz ${_n(p.iz!)} A'}${p.breaks ? ', Ik maks ${_n(p.ikMax / 1000)} kA (kapasitas ${_n(p.icn / 1000)} kA)' : ', tidak memutus hubung singkat'}${p.ikMin == null ? '' : ', Ik min ${_n(p.ikMin!)} A'}',
                          if (!p.breakingOk) 'Arus hubung singkat melebihi kapasitas putus.',
                          if (!p.coordinationOk) 'Tidak memenuhi Ib ≤ In ≤ Iz.',
                          if (!p.disconnectionOk) 'Gangguan di ujung sirkuit tidak memicu trip magnetik${p.slowTrip == null ? '' : ' (trip termal ${_n(p.slowTrip!)} s)'}: perbesar kabel atau pakai kurva lebih rendah.',
                        ].join(' '),
                      ),
                  ]),
                  if (report.selectivity.isNotEmpty)
                    section('Selektivitas', 'Apakah gangguan di cabang hanya memutus pengaman cabang.', [
                      for (final s in report.selectivity)
                        line(
                          s.verdict != 'tidak',
                          '${s.downstream} (hilir) dengan ${s.upstream} (hulu)',
                          switch (s.verdict) { 'penuh' => 'Selektif penuh.', 'parsial' => 'Selektif sampai ${_n(s.limitA! / 1000)} kA.', _ => 'Tidak selektif: keduanya bisa trip bersamaan.' },
                        ),
                    ]),
                  section('Asumsi', '', [for (final n in report.notes) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $n', style: uiText(12, tokens.textMuted, height: 1.4)))]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
