import 'dart:io';

import 'package:buildwire/ui/theme.dart';
import 'package:buildwire/ui/update_dialog.dart';
import 'package:buildwire/updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> release(String tag, List<String> assets) => {
      'tag_name': tag,
      'body': '## What changed\nBattery holders.',
      'html_url': 'https://github.com/Ripver/buildwire/releases/tag/$tag',
      'assets': [
        for (final name in assets) {'name': name, 'browser_download_url': 'https://example.invalid/$name', 'size': 4200000},
      ],
    };

void main() {
  test('versions compare by number, not as text', () {
    expect(isNewerVersion('1.4.1', '1.4.0'), isTrue);
    expect(isNewerVersion('1.10.0', '1.9.2'), isTrue);
    expect(isNewerVersion('2.0', '1.9.9'), isTrue);
    expect(isNewerVersion('1.4.0', '1.4.0'), isFalse);
    expect(isNewerVersion('1.3.9', '1.4.0'), isFalse);
    expect(isNewerVersion('1.4.0+6', '1.4.0'), isFalse, reason: 'the build number does not count');
  });

  test('a release offers its small update installer when it has one, else the full installer', () {
    final small = ReleaseInfo.fromGitHub(release('v1.5.0', ['buildwire-setup.exe', 'buildwire-update-1.5.0.exe']));
    expect(small.version, '1.5.0');
    expect(small.assetName, 'buildwire-update-1.5.0.exe');
    final full = ReleaseInfo.fromGitHub(release('v1.5.0', ['buildwire-setup.exe', 'notes.txt']));
    expect(full.assetName, 'buildwire-setup.exe');
    expect(full.assetSize, 4200000);
  });

  test('the version in the app matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(pubspec)!.group(1);
    expect(kAppVersion, version);
  });

  Future<void> open(WidgetTester tester, ReleaseInfo info) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(false),
      home: Builder(builder: (context) => TextButton(onPressed: () => showUpdateCheck(context, fetch: () async => info), child: const Text('go'))),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  testWidgets('the update check says when this is the newest version', (tester) async {
    await open(tester, ReleaseInfo.fromGitHub(release('v$kAppVersion', ['buildwire-setup.exe'])));
    expect(find.byKey(const ValueKey('update-latest')), findsOneWidget);
    expect(find.byKey(const ValueKey('update-install')), findsNothing);
  });

  testWidgets('the update check offers a newer version with its notes and an install button', (tester) async {
    await open(tester, ReleaseInfo.fromGitHub(release('v99.0.0', ['buildwire-setup.exe'])));
    expect(find.byKey(const ValueKey('update-available')), findsOneWidget);
    expect(find.textContaining('Battery holders.'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-install')), findsOneWidget);
  });
}
