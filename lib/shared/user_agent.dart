import 'dart:async';
import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

/// Resolves the `User-Agent` an API request identifies the app with.
typedef UserAgentResolver = FutureOr<String?> Function();

/// HTTP header values are ASCII, so device names that are not are flattened
/// to underscores rather than dropping the whole request.
String _sanitizeForHeader(String input) => input.runes.map((rune) {
  return rune >= 32 && rune <= 126 ? String.fromCharCode(rune) : '_';
}).join();

Future<String> _platformInfo() async {
  final deviceInfo = DeviceInfoPlugin();
  if (kIsWeb) {
    final info = await deviceInfo.webBrowserInfo;
    return 'Web; ${_sanitizeForHeader(info.vendor ?? 'Unknown')}';
  } else if (Platform.isAndroid) {
    final info = await deviceInfo.androidInfo;
    return 'Android; ${_sanitizeForHeader(info.brand)} '
        '${_sanitizeForHeader(info.model)}; ${_sanitizeForHeader(info.id)}';
  } else if (Platform.isIOS) {
    final info = await deviceInfo.iosInfo;
    return 'iOS; ${_sanitizeForHeader(info.model)}; '
        '${_sanitizeForHeader(info.name)}';
  } else if (Platform.isMacOS) {
    final info = await deviceInfo.macOsInfo;
    return 'MacOS; ${_sanitizeForHeader(info.model)}; '
        '${_sanitizeForHeader(info.hostName)}';
  } else if (Platform.isWindows) {
    final info = await deviceInfo.windowsInfo;
    return 'Windows NT; ${_sanitizeForHeader(info.productName)}; '
        '${_sanitizeForHeader(info.computerName)}';
  } else if (Platform.isLinux) {
    final info = await deviceInfo.linuxInfo;
    return 'Linux; ${_sanitizeForHeader(info.prettyName)}';
  }
  return 'Unknown';
}

Future<String> _buildUserAgent() async {
  var version = 'unknown';
  try {
    final packageInfo = await PackageInfo.fromPlatform();
    version = '${packageInfo.version}+${packageInfo.buildNumber}';
  } catch (_) {
    // The platform channel is absent in widget tests and unsupported targets.
  }
  var platformInfo = 'Unknown';
  try {
    platformInfo = await _platformInfo();
  } catch (_) {
    // Keep the version even when the platform cannot be queried.
  }
  return 'Persynth/$version ($platformInfo)';
}

Future<String>? _defaultUserAgent;
String? _resolvedUserAgent;

/// The app's user agent, built once per process:
/// `Persynth/<version>+<build> (<platform>; <device>)`, matching Solian's
/// `Solian/<version>+<build>` form.
Future<String> appUserAgent() {
  final resolved = _resolvedUserAgent;
  if (resolved != null) return Future.value(resolved);
  return _defaultUserAgent ??= _buildUserAgent().then((value) {
    _resolvedUserAgent = value;
    return value;
  });
}

/// The resolved user agent without waiting: requests omit the header until the
/// app has preloaded [userAgentProvider] rather than stalling behind a plugin.
String? currentAppUserAgent() => _resolvedUserAgent;

/// Riverpod view of [appUserAgent], overridable in tests.
final userAgentProvider = FutureProvider<String>((ref) => appUserAgent());

/// Decorates every request of an [http.Client] with the app's user agent.
class UserAgentClient extends http.BaseClient {
  UserAgentClient(this._inner, this._resolveUserAgent);

  final http.Client _inner;
  final UserAgentResolver _resolveUserAgent;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final userAgent = (await _resolveUserAgent())?.trim();
    if (userAgent != null && userAgent.isNotEmpty) {
      request.headers['User-Agent'] = userAgent;
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
