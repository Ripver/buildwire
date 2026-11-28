import 'dart:io';

import 'package:http/http.dart' as http;

/// Whether this build can download and run an installer itself (Windows desktop).
bool get canInstallUpdates => Platform.isWindows;

/// Downloads the installer at [url] into the temp folder, reporting progress from 0 to 1, and returns its path.
Future<String> downloadInstaller(String url, String name, void Function(double progress) onProgress) async {
  final client = http.Client();
  try {
    final response = await client.send(http.Request('GET', Uri.parse(url))..headers['User-Agent'] = 'BuildWire-Updater');
    if (response.statusCode != 200) throw Exception('Download gagal (${response.statusCode})');
    final total = response.contentLength ?? 0;
    final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
    final sink = file.openWrite();
    var received = 0;
    await for (final chunk in response.stream) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) onProgress(received / total);
    }
    await sink.close();
    return file.path;
  } finally {
    client.close();
  }
}

/// Starts the installer on its own and closes BuildWire so it can be replaced.
Future<void> runInstallerAndQuit(String path) async {
  await Process.start(path, const [], mode: ProcessStartMode.detached);
  exit(0);
}
