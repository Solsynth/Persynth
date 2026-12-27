import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:snya/auth/auth_wiring.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:snya/plugins/mcp_servers.dart';
import 'package:snya/plugins/plugin.dart';
import 'package:snya/plugins/plugin_host.dart';
import 'package:snya/plugins/script_tools_api.dart';
import 'package:snya/router.dart';
import 'package:snya/shared/overlay.dart';
import 'package:snya/shared/app_update.dart';
import 'package:snya/shared/user_agent.dart';
import 'package:snya/theme/app_theme.dart';

import 'package:easy_localization/easy_localization.dart';

Future<void> main(List<String> args) async {
  // The binding has to exist before anything reaches for a platform channel,
  // and the localization plugin reaches for one on its way in — it reads the
  // saved locale out of `SharedPreferences`. Calling it first would throw out
  // of `main` before a widget was ever built, which is a black window rather
  // than an error anyone can read.
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();

  // The script-plugin runtime starts before the app does, so the plugins the
  // user has switched on are part of the registry from the first frame rather
  // than appearing mid-session.
  final scriptTools = ScriptToolsApi();
  await initializePluginHost(
    toolsApi: scriptTools,
    isEnabled: (id) => preferences.getBool(pluginStoreKey(id)) ?? false,
  );

  if (DesktopWindowFrame.isPlatformDesktop) {
    await windowManager.ensureInitialized();

    final windowOptions = WindowOptions(
      size: const Size(960, 640),
      minimumSize: const Size(320, 500),
      center: true,
      backgroundColor: Colors.transparent,
      title: 'Snya',
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: true,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final scope = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      scriptToolsApiProvider.overrideWithValue(scriptTools),
      // The shared step-up elevation flow, bound to this app's authenticated
      // client and to the surface a failure is shown on.
      ...authHostOverrides(),
    ],
  );
  // The API clients only attach an already-resolved user agent, so resolve it
  // before anything can issue a request. A silent plugin must not block launch;
  // requests then fall back to their platform default user agent.
  try {
    await scope
        .read(userAgentProvider.future)
        .timeout(const Duration(seconds: 2));
  } catch (_) {
    // Keep launching; the header is optional for the API clients.
  }
  // The catalogues of the user's MCP servers come from a request, so they are
  // asked for here, at launch, rather than by the first run that reads the
  // registry: a message sent straight after that would otherwise offer the
  // model a server whose tool list had not arrived yet.
  scope.read(mcpCatalogueProvider);

  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('en', 'US'), Locale('zh', 'CN')],
      path: 'assets/i18n',
      fallbackLocale: const Locale('en', 'US'),
      useFallbackTranslations: true,
      child: UncontrolledProviderScope(
        container: scope,
        child: SnyaApp(),
      ),
    ),
  );

  // Android and iOS drop the native launch screen when the engine paints its
  // first frame, which the work above already sits behind. The web splash is
  // a DOM overlay the package only retires on request, so ask for it once
  // that first frame has landed.
  if (kIsWeb) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => FlutterNativeSplash.remove(),
    );
  }
}

class SnyaApp extends ConsumerWidget {
  const SnyaApp({
    super.key,
    this.useDesktopFrame = true,
    this.mediaQueryData,
    this.router,
  });

  final bool useDesktopFrame;
  final MediaQueryData? mediaQueryData;
  final AppRouter? router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppRouter effectiveRouter = router ?? ref.watch(appRouterProvider);
    IslandUIFoundation.configureOverlay(globalOverlay);

    return MaterialApp.router(
      title: 'appNameSnya'.tr(),
      theme: buildSnyaTheme(Brightness.light),
      darkTheme: buildSnyaTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      localizationsDelegates: [
        ...context.localizationDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
      routerConfig: effectiveRouter.config(),
      builder: (context, child) {
        Widget content = child ?? const SizedBox.shrink();
        final overrideMediaQuery = mediaQueryData;
        if (overrideMediaQuery != null) {
          content = MediaQuery(data: overrideMediaQuery, child: content);
        }
        // The pages live inside this overlay, so an island snackbar inserted
        // into it covers the page it was raised from. It sits under the window
        // frame, which is why a confirmation does not paint over the titlebar.
        // `Overlay` reads `initialEntries` once, so the entry closes over the
        // pages themselves rather than over the variable the overlay is
        // assigned to; the navigator's own subtree rebuilds the usual way,
        // through the widgets it inherits.
        final pages = content;
        content = Overlay(
          key: globalOverlay,
          initialEntries: [OverlayEntry(builder: (_) => pages)],
        );
        if (!useDesktopFrame) return content;

        // DesktopWindowFrame paints its title bar with
        // `colorScheme.surfaceContainer`. Match it to the page's outer
        // `surface` so the title bar and window frame read as one seamless
        // canvas, then restore the full app theme for the content below.
        final appTheme = Theme.of(context);
        return UpdateCheckOnLaunch(
          child: Theme(
            data: appTheme.copyWith(
              colorScheme: appTheme.colorScheme.copyWith(
                surfaceContainer: appTheme.colorScheme.surface,
              ),
            ),
            child: DesktopWindowFrame(
              isDesktopPlatform: DesktopWindowFrame.isPlatformDesktop,
              title: Text(
                'appNameSnya'.tr(),
                style: TextStyle(
                  fontFamily: SnyaFonts.sans,
                  fontSize: 11,
                  letterSpacing: 1.1,
                  color: appTheme.colorScheme.onSurfaceVariant,
                ),
              ),
              child: Theme(data: appTheme, child: content),
            ),
          ),
        );
      },
    );
  }
}
