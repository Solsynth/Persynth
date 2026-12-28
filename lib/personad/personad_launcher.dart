import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:snya/personad/personad_client.dart';
import 'package:snya/personad/personad_platform.dart';

/// Whether the desktop UI can shell out to `personad service install`.
bool get personadServiceInstallSupported =>
    !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

/// Finds the personad executable on PATH, near common install locations, or
/// at the explicit `PERSONAD_BIN` environment path.
String? findPersonadBinary() {
  if (kIsWeb) return null;
  final explicit = Platform.environment['PERSONAD_BIN']?.trim() ?? '';
  if (explicit.isNotEmpty) {
    return File(explicit).existsSync() ? explicit : null;
  }
  final executable = Platform.isWindows ? 'personad.exe' : 'personad';
  final separator = Platform.isWindows ? ';' : ':';
  final pathEntries = (Platform.environment['PATH'] ?? '').split(separator);
  for (final entry in pathEntries) {
    if (entry.trim().isEmpty) continue;
    final candidate = '$entry${Platform.pathSeparator}$executable';
    if (File(candidate).existsSync()) return candidate;
  }
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
  final known = <String>[
    if (home.isNotEmpty) ...[
      '$home${Platform.pathSeparator}.local${Platform.pathSeparator}bin${Platform.pathSeparator}$executable',
      '$home${Platform.pathSeparator}bin${Platform.pathSeparator}$executable',
    ],
    if (!Platform.isWindows) ...[
      '/usr/local/bin/$executable',
      '/usr/bin/$executable',
    ],
  ];
  for (final candidate in known) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

/// Starts a local daemon: native foreground service on Android, embedded host
/// on iOS, or a detached `personad run` process on desktop.
Future<bool> startPersonadLocal() async {
  if (isPersonadMobilePlatform) {
    return platformPersonadStart();
  }
  if (kIsWeb) return false;
  final binary = findPersonadBinary();
  if (binary == null) return false;
  await Process.start(binary, ['run'], mode: ProcessStartMode.detached);
  return true;
}

/// Installs personad as a per-user background service on desktop and starts
/// it. Returns the command output for display in the settings card.
Future<String> installPersonadService() async {
  if (!personadServiceInstallSupported) {
    throw UnsupportedError('personad services are only installable on desktop');
  }
  final binary = findPersonadBinary();
  if (binary == null) {
    throw StateError('personad executable not found; set PERSONAD_BIN or add it to PATH');
  }
  final result = await Process.run(binary, ['service', 'install']);
  if (result.exitCode != 0) {
    final message = '${result.stderr}'.trim();
    throw StateError(message.isEmpty ? 'personad service install failed' : message);
  }
  return '${result.stdout}'.trim();
}

/// Probes the daemon, starting it first when it is not already answering.
/// Used by the settings card's "Start daemon" action.
Future<bool> ensurePersonadRunning() async {
  if (await probePersonad() != null) return true;
  return startPersonadLocal();
}
