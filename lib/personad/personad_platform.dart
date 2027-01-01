import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

const MethodChannel _personadChannel = MethodChannel('snya/personad');

/// True on the mobile platforms where a native host (foreground service /
/// embedded framework) owns the Go personad runtime.
bool get isPersonadMobilePlatform =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Reads the daemon runtime (listener + UI token) from the native host's
/// method channel. The Android foreground service and iOS embedded framework
/// implement `runtime`, `start` and `stop` on `snya/personad`.
Future<Map<String, dynamic>?> platformPersonadRuntime() async {
  if (!isPersonadMobilePlatform) return null;
  try {
    final raw = await _personadChannel.invokeMethod<String>('runtime');
    if (raw == null || raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return null;
  } on MissingPluginException {
    return null;
  } catch (_) {
    return null;
  }
}

/// Asks the native host to start personad (foreground service on Android,
/// embedded runtime on iOS).
Future<bool> platformPersonadStart() async {
  if (!isPersonadMobilePlatform) return false;
  try {
    final started = await _personadChannel.invokeMethod<bool>('start');
    return started == true;
  } on MissingPluginException {
    return false;
  } catch (_) {
    return false;
  }
}

/// Asks the native host to stop personad.
Future<bool> platformPersonadStop() async {
  if (!isPersonadMobilePlatform) return false;
  try {
    final stopped = await _personadChannel.invokeMethod<bool>('stop');
    return stopped == true;
  } on MissingPluginException {
    return false;
  } catch (_) {
    return false;
  }
}
