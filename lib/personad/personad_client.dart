/// The Snya side of personad: discovery of the local daemon's loopback API,
/// its status snapshot, and the small helpers to configure or pair it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:snya/personad/personad_platform.dart';
import 'package:snya/shared/user_agent.dart';

/// One tool descriptor advertised by a daemon (only the fields the UI reads).
class PersonadTool {
  const PersonadTool({required this.name, this.title = '', this.category = ''});

  final String name;
  final String title;
  final String category;

  factory PersonadTool.fromJson(Map<String, dynamic> json) => PersonadTool(
    name: (json['name'] ?? '').toString(),
    title: (json['title'] ?? '').toString(),
    category: (json['category'] ?? '').toString(),
  );
}

/// The daemon's `/v1/status` snapshot.
class PersonadStatus {
  const PersonadStatus({
    required this.version,
    required this.paired,
    required this.connected,
    this.deviceId = '',
    this.deviceName = '',
    this.apiBase = '',
    this.deviceGrpc = '',
    this.pairCode = '',
    this.lastError = '',
    this.tools = const [],
    this.allowedRoots = const [],
    this.providers = const [],
  });

  final String version;
  final bool paired;
  final bool connected;
  final String deviceId;
  final String deviceName;
  final String apiBase;
  final String deviceGrpc;
  final String pairCode;
  final String lastError;
  final List<PersonadTool> tools;
  final List<String> allowedRoots;
  final List<String> providers;

  factory PersonadStatus.fromJson(Map<String, dynamic> json) {
    final rawTools = json['tools'];
    final rawRoots = json['allowed_roots'];
    final rawProviders = json['providers'];
    return PersonadStatus(
      version: (json['version'] ?? '').toString(),
      paired: json['paired'] == true,
      connected: json['connected'] == true,
      deviceId: (json['device_id'] ?? '').toString(),
      deviceName: (json['device_name'] ?? '').toString(),
      apiBase: (json['api_base'] ?? '').toString(),
      deviceGrpc: (json['device_grpc'] ?? '').toString(),
      pairCode: (json['pair_code'] ?? '').toString(),
      lastError: (json['last_error'] ?? '').toString(),
      tools: [
        if (rawTools is List)
          for (final item in rawTools)
            if (item is Map)
              PersonadTool.fromJson(Map<String, dynamic>.from(item)),
      ],
      allowedRoots: [
        if (rawRoots is List)
          for (final item in rawRoots) item.toString(),
      ],
      providers: [
        if (rawProviders is List)
          for (final item in rawProviders) item.toString(),
      ],
    );
  }
}

/// A live local daemon: where it listens, the per-run UI token, and its status.
class PersonadProbe {
  const PersonadProbe({
    required this.listen,
    required this.token,
    required this.status,
  });

  final String listen;
  final String token;
  final PersonadStatus status;

  String get baseUrl => 'http://$listen';
}

/// Where personad writes runtime.json on this platform, matching
/// `personad.DefaultConfigDir`.
String? personadRuntimePath() {
  if (kIsWeb) return null;
  final env = Platform.environment;
  final explicit = env['PERSONAD_CONFIG_DIR']?.trim() ?? '';
  if (explicit.isNotEmpty) return _join(explicit, 'runtime.json');
  if (Platform.isWindows) {
    final appData = env['APPDATA']?.trim() ?? '';
    if (appData.isEmpty) return null;
    return _join(appData, 'personad', 'runtime.json');
  }
  final home = env['HOME']?.trim() ?? '';
  if (home.isEmpty) return null;
  if (Platform.isMacOS) {
    return _join(home, 'Library', 'Application Support', 'personad', 'runtime.json');
  }
  if (Platform.isLinux) {
    final xdg = env['XDG_CONFIG_HOME']?.trim() ?? '';
    final base = xdg.isNotEmpty ? xdg : _join(home, '.config');
    return _join(base, 'personad', 'runtime.json');
  }
  return null;
}

String _join(
  String first,
  String second, [
  String? third,
  String? fourth,
  String? fifth,
]) {
  final parts = [first, second, third, fourth, fifth];
  return parts
      .whereType<String>()
      .map((part) => part.replaceAll(RegExp(r'[\\/]+$'), ''))
      .join(Platform.pathSeparator);
}

/// Probes the local daemon. Returns null when personad is not installed,
/// not running, or not answering. On mobile the runtime comes from the native
/// host method channel; on desktop it is read from runtime.json.
Future<PersonadProbe?> probePersonad() async {
  var listen = '';
  var token = '';
  final platformRuntime = await platformPersonadRuntime();
  if (platformRuntime != null) {
    listen = (platformRuntime['listen'] ?? '').toString().trim();
    token = (platformRuntime['token'] ?? '').toString().trim();
  }
  if (listen.isEmpty || token.isEmpty) {
    final path = personadRuntimePath();
    if (path == null) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      listen = (decoded['listen'] ?? '').toString().trim();
      token = (decoded['token'] ?? '').toString().trim();
    } catch (_) {
      return null;
    }
  }
  if (listen.isEmpty || token.isEmpty) return null;
  return _probePersonad(listen, token);
}

Future<PersonadProbe?> _probePersonad(String listen, String token) async {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'http://$listen',
      connectTimeout: const Duration(milliseconds: 800),
      receiveTimeout: const Duration(seconds: 2),
    ),
  );
  try {
    final health = await dio.get('/health');
    if (health.statusCode != 200) return null;
    final statusResponse = await dio.get(
      '/v1/status',
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );
    final body = statusResponse.data;
    if (body is! Map) return null;
    final status = PersonadStatus.fromJson(Map<String, dynamic>.from(body));
    return PersonadProbe(listen: listen, token: token, status: status);
  } catch (_) {
    return null;
  } finally {
    dio.close();
  }
}

/// The local daemon probe, cached for the app's lifetime. Invalidate to
/// re-check after pairing or a config change.
final personadProbeProvider = FutureProvider<PersonadProbe?>(
  (ref) async => probePersonad(),
);

/// Builds the API client daemon mode uses: every `/persona/*` request goes
/// through the daemon's loopback proxy, authenticated with its UI token.
Dio buildPersonadApiDio(PersonadProbe probe, {UserAgentResolver? userAgent}) {
  final resolveUserAgent = userAgent ?? currentAppUserAgent;
  final dio = Dio(
    BaseOptions(
      baseUrl: probe.baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      },
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        options.headers['Authorization'] = 'Bearer ${probe.token}';
        final agent = (await resolveUserAgent())?.trim();
        if (agent != null && agent.isNotEmpty) {
          options.headers['User-Agent'] = agent;
        }
        handler.next(options);
      },
    ),
  );
  return dio;
}

/// Applies a configuration patch to the daemon and returns its new status.
Future<PersonadStatus> patchPersonadConfig(
  PersonadProbe probe,
  Map<String, dynamic> patch,
) async {
  final dio = Dio(
    BaseOptions(
      baseUrl: probe.baseUrl,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 10),
      headers: {'Authorization': 'Bearer ${probe.token}'},
    ),
  );
  try {
    final response = await dio.post('/v1/config', data: patch);
    final body = response.data;
    if (body is Map) {
      return PersonadStatus.fromJson(Map<String, dynamic>.from(body));
    }
    throw const FormatException('unexpected daemon status response');
  } finally {
    dio.close();
  }
}

/// Approves the daemon's current pairing code with the signed-in Solar account
/// and returns the newly created device.
Future<void> approvePersonadPairing(Dio directAuthedDio, String code) async {
  await directAuthedDio.post(
    '/persona/devices/pair/approve',
    data: {'code': code},
  );
}
