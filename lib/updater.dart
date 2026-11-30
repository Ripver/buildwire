import 'dart:convert';

import 'package:http/http.dart' as http;

/// The version of this build. Keep it in step with `version:` in pubspec.yaml.
const String kAppVersion = '1.4.1';

/// Where releases are published.
const String kReleasesApi = 'https://api.github.com/repos/Ripver/buildwire/releases/latest';

/// The newest published release.
class ReleaseInfo {
  const ReleaseInfo({required this.version, required this.notes, required this.pageUrl, this.assetUrl, this.assetName, this.assetSize});

  final String version;
  final String notes;
  final String pageUrl;

  /// The installer to download: a small update installer when the release has one, else the full one.
  final String? assetUrl;
  final String? assetName;
  final int? assetSize;

  /// Reads GitHub's "latest release" answer.
  factory ReleaseInfo.fromGitHub(Map<String, dynamic> json) {
    final assets = (json['assets'] as List<dynamic>? ?? const []).whereType<Map<String, dynamic>>().toList();
    Map<String, dynamic>? pick(bool Function(String name) test) => assets.where((a) => test((a['name'] as String? ?? '').toLowerCase())).firstOrNull;
    final asset = pick((n) => n.startsWith('buildwire-update') && n.endsWith('.exe')) ?? pick((n) => n.startsWith('buildwire-setup') && n.endsWith('.exe'));
    return ReleaseInfo(
      version: (json['tag_name'] as String? ?? '').replaceFirst(RegExp('^v', caseSensitive: false), ''),
      notes: json['body'] as String? ?? '',
      pageUrl: json['html_url'] as String? ?? 'https://github.com/Ripver/buildwire/releases/latest',
      assetUrl: asset?['browser_download_url'] as String?,
      assetName: asset?['name'] as String?,
      assetSize: (asset?['size'] as num?)?.toInt(),
    );
  }
}

/// Whether [latest] is a newer version than [current] ("1.10.0" is newer than "1.9.2").
bool isNewerVersion(String latest, String current) {
  List<int> parts(String v) => [for (final p in v.split('+').first.split('.')) int.tryParse(p.replaceAll(RegExp(r'\D'), '')) ?? 0];
  final a = parts(latest), b = parts(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Asks GitHub for the latest release. Throws on a network or server error.
Future<ReleaseInfo> fetchLatestRelease({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final response = await c
        .get(Uri.parse(kReleasesApi), headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'BuildWire-Updater'})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw Exception('GitHub menjawab ${response.statusCode}');
    return ReleaseInfo.fromGitHub(jsonDecode(response.body) as Map<String, dynamic>);
  } finally {
    if (client == null) c.close();
  }
}
