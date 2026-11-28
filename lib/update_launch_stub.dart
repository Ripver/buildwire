/// Builds without a file system (the web) only open the release page.
bool get canInstallUpdates => false;

Future<String> downloadInstaller(String url, String name, void Function(double progress) onProgress) => throw UnsupportedError('Tidak didukung di platform ini.');

Future<void> runInstallerAndQuit(String path) => throw UnsupportedError('Tidak didukung di platform ini.');
