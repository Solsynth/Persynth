import 'dart:async';

import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solar_network_foundation/solar_network_foundation.dart';

import 'package:snya/auth/solar_auth_controller.dart';
import 'package:snya/auth/solar_auth_service.dart';
import 'package:snya/personad/personad_client.dart';
import 'package:snya/personality/ai_authorization.dart';
import 'package:snya/personality/personality_api.dart';
import 'package:snya/personality/personality_service.dart';
import 'package:snya/shared/user_agent.dart';

/// The default Personality Core server, matching the app's own API base.
const kPersonalityServerDefault = 'https://api.solian.app';

/// SharedPreferences key holding an overridden Personality server base URL.
const kPersonalityServerStoreKey = 'snya_personality_server_url';

/// Overridden by the app (main.dart) and by tests with the mocked instance.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError();
});

/// The Personality server base URL, persisted across launches.
class PersonalityServerUrlNotifier extends Notifier<String> {
  @override
  String build() {
    final stored = ref.watch(
      sharedPreferencesProvider.select(
        (prefs) => prefs.getString(kPersonalityServerStoreKey),
      ),
    );
    return stored == null || stored.trim().isEmpty
        ? kPersonalityServerDefault
        : stored.trim();
  }

  Future<void> set(String url) async {
    final value = url.trim().isEmpty
        ? kPersonalityServerDefault
        : url.trim().replaceFirst(RegExp(r'/+$'), '');
    state = value;
    await ref
        .read(sharedPreferencesProvider)
        .setString(kPersonalityServerStoreKey, value);
  }
}

final personalityServerUrlProvider =
    NotifierProvider<PersonalityServerUrlNotifier, String>(
      PersonalityServerUrlNotifier.new,
    );

/// Builds the authenticated Personality client. The account token is attached
/// per-request when a session exists; storage failures fall back to an
/// unauthenticated request rather than failing the call.
///
/// On a 401 the stored session is force-refreshed once and the request retried
/// with the new token (concurrent 401s share one refresh). When the refresh
/// fails — no session, no refresh token, or an expired refresh token — the
/// request fails and [onAuthExpired] is called so the UI can invite the user
/// to sign in again.
Dio buildPersonalityApiDio({
  required String serverUrl,
  required SolarAuthService auth,
  required void Function() onAuthExpired,
  UserAgentResolver? userAgent,
}) {
  final resolveUserAgent = userAgent ?? currentAppUserAgent;
  final dio = Dio(
    BaseOptions(
      baseUrl: serverUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      },
    ),
  );

  // One refresh in flight at a time; a burst of 401s waits on the same one.
  Future<String?>? pendingRefresh;

  Future<String?> refreshAccessToken() {
    final pending = pendingRefresh;
    if (pending != null) return pending;
    final future = auth.forceRefresh();
    pendingRefresh = future;
    future.whenComplete(() => pendingRefresh = null);
    return future;
  }

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        try {
          final token = await auth.accessToken();
          if (token != null && token.trim().isNotEmpty) {
            options.headers['Authorization'] = 'Bearer ${token.trim()}';
          }
        } catch (_) {
          // No session or storage unavailable: proceed unauthenticated.
        }
        final agent = (await resolveUserAgent())?.trim();
        if (agent != null && agent.isNotEmpty) {
          options.headers['User-Agent'] = agent;
        }
        handler.next(options);
      },
      onError: (error, handler) async {
        final status = error.response?.statusCode;
        final retried = error.requestOptions.extra['authRetried'] == true;
        if (status != 401 || retried) {
          handler.next(error);
          return;
        }
        String? newToken;
        try {
          newToken = await refreshAccessToken();
        } catch (_) {
          newToken = null;
        }
        if (newToken == null || newToken.trim().isEmpty) {
          onAuthExpired();
          handler.next(error);
          return;
        }
        final options = error.requestOptions;
        options.extra['authRetried'] = true;
        try {
          final retriedResponse = await dio.fetch(options);
          handler.resolve(retriedResponse);
        } catch (retryError) {
          handler.next(retryError is DioException ? retryError : error);
        }
      },
    ),
  );
  return dio;
}

bool _daemonProxyUnavailable(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionError:
    case DioExceptionType.connectionTimeout:
      return true;
    default:
      break;
  }
  final status = error.response?.statusCode;
  return status == 502 || status == 503;
}

/// The authenticated Dio the Personality API talks to.
///
/// The cloud event loop on the configured Personality server is the default
/// and always available execution path (web, and any client without a local
/// daemon). When a paired local personad daemon is running on this device,
/// `/persona/*` requests go through its loopback proxy with the daemon's UI
/// token so the cloud loop can dispatch local device tools too. If that
/// loopback proxy is unreachable or reports the upstream server unavailable,
/// the request falls back once to the direct cloud client with the Solar
/// session, preserving the cloud event loop instead of stranding the client.
final personalityApiClientProvider = Provider<Dio>((ref) {
  final serverUrl = ref.watch(personalityServerUrlProvider);
  final probe = ref.watch(personadProbeProvider).value;
  final useDaemon = probe != null && probe.status.paired;
  final directDio = buildPersonalityApiDio(
    serverUrl: serverUrl,
    auth: ref.watch(solarAuthProvider),
    onAuthExpired: () {
      ref.read(solarAuthStateProvider.notifier).markSignedOut();
    },
    userAgent: () => ref.read(userAgentProvider).value,
  );
  final dio = useDaemon
      ? buildPersonadApiDio(
          probe,
          userAgent: () => ref.read(userAgentProvider).value,
        )
      : directDio;
  void attachSharedInterceptors(Dio client) {
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          attachRiskCaptchaHeader(ref, options);
          handler.next(options);
        },
        onError: (error, handler) async {
          final riskRetried = await retryAfterRiskCaptcha(
            ref: ref,
            dio: client,
            error: error,
          );
          if (riskRetried != null) {
            handler.resolve(riskRetried);
            return;
          }
          handler.next(error);
        },
      ),
    );
    client.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) {
          if (isAIAuthorizationRequired(error)) {
            unawaited(
              maybePromptSnyaAIAuthorization(
                prefs: ref.read(sharedPreferencesProvider),
                dio: client,
                request: AIAuthorizationRequest.fromError(error),
              ),
            );
          }
          handler.next(error);
        },
      ),
    );
  }

  attachSharedInterceptors(dio);
  if (useDaemon) {
    attachSharedInterceptors(directDio);
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) async {
          if (!_daemonProxyUnavailable(error)) {
            handler.next(error);
            return;
          }
          final original = error.requestOptions;
          final headers = Map<String, dynamic>.of(original.headers)
            ..remove('Authorization');
          try {
            final response = await directDio.fetch(
              original.copyWith(baseUrl: serverUrl, headers: headers),
            );
            ref.invalidate(personadProbeProvider);
            handler.resolve(response);
          } catch (retryError) {
            ref.invalidate(personadProbeProvider);
            handler.next(retryError is DioException ? retryError : error);
          }
        },
      ),
    );
  }
  return dio;
});

/// The conversation/run client used by the chat controller and screens.
final personalityApiProvider = Provider<PersonalityApi>(
  (ref) => PersonalityApi(ref.watch(personalityApiClientProvider)),
);

/// The drive uploader for attachments that are not part of the run protocol:
/// picked images on their way to a message, and pasted text on its way to the
/// drive. It resolves the account token itself, so callers never thread one
/// through.
final personalityCoreServiceProvider = Provider<PersonalityCoreService>(
  (ref) => PersonalityCoreService(
    userAgent: () => ref.read(userAgentProvider).value,
  ),
);

/// The Solar Network drive on the deployment the app is configured for: the
/// files sit beside the Personality server, so uploads, cloud-file listings
/// and preview URLs all address the one host.
final personalityDriveBaseUrlProvider = Provider<String>(
  (ref) => '${ref.watch(personalityServerUrlProvider)}/drive',
);

/// The account token for the requests Flutter's own image widgets make. A
/// drive preview is an `Image.network`, which does not go through the API
/// client's Dio, and the drive's file endpoint is behind the account — so the
/// token is read here, once, and re-read whenever the session changes.
final solarAccessTokenProvider = FutureProvider<String?>((ref) async {
  ref.watch(solarAuthStateProvider.select((state) => state.status));
  return ref.read(solarAuthProvider).accessToken();
});

/// The account's drive images the composer can link, newest first, as
/// [query] narrows them by name.
///
/// Images only: a run hands its drive files to the model as images, so the
/// files it could not read are not offered. The listing itself is every file
/// the account owns — folders and other media included — because the server's
/// own filters are narrower than the drive's contents.
final driveImageFilesProvider = FutureProvider.autoDispose
    .family<List<PersonalityDriveFile>, String>((ref, query) async {
      final files = await ref
          .watch(personalityCoreServiceProvider)
          .listDriveFiles(
            driveBaseUrl: ref.watch(personalityDriveBaseUrlProvider),
            query: query.isEmpty ? null : query,
          );
      return [
        for (final file in files)
          if (file.isImage) file,
      ];
    });
