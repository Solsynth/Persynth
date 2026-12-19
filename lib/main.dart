import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:persynth/auth/auth_wiring.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/plugins/mcp_servers.dart';
import 'package:persynth/plugins/plugin.dart';
import 'package:persynth/plugins/plugin_host.dart';
import 'package:persynth/plugins/script_tools_api.dart';
import 'package:persynth/router.dart';
import 'package:persynth/shared/app_update.dart';
import 'package:persynth/shared/desktop_window_service.dart';
import 'package:persynth/shared/user_agent.dart';
import 'package:persynth/theme/app_theme.dart';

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

  var isPetWindow = false;
  if (DesktopWindowFrame.isPlatformDesktop) {
    await windowManager.ensureInitialized();
    final currentWindow = await WindowController.fromCurrentEngine();
    isPetWindow = currentWindow.arguments == DesktopWindowService.petArgument;
    if (isPetWindow) {
      await currentWindow.setWindowMethodHandler((call) async {
        if (call.method != 'set_always_on_top') {
          throw MissingPluginException();
        }
        await windowManager.setAlwaysOnTop(call.arguments as bool? ?? true);
      });
    }

    final windowOptions = WindowOptions(
      size: isPetWindow ? const Size(340, 420) : const Size(960, 640),
      minimumSize: isPetWindow ? const Size(280, 340) : const Size(720, 500),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: isPetWindow,
      alwaysOnTop: isPetWindow,
      title: isPetWindow ? 'Mochi' : 'Persynth',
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
        child: MyApp(isPetWindow: isPetWindow),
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

/// The overlay every island surface is inserted into: the sheets and the
/// snackbars `island_ui_foundation` draws reach it through a static it is
/// configured with, so a snackbar raised outside a widget tree — the shared
/// elevation flow's own confirmation, this app's error reporter — still lands
/// on screen. Solian and SolWatt configure the same key the same way.
final globalOverlay = GlobalKey<OverlayState>();

class MyApp extends StatelessWidget {
  MyApp({
    super.key,
    this.isPetWindow = false,
    this.useDesktopFrame = true,
    this.mediaQueryData,
    AppRouter? router,
  }) : _router = router ?? AppRouter(isPet: isPetWindow);

  final bool isPetWindow;
  final bool useDesktopFrame;
  final MediaQueryData? mediaQueryData;
  final AppRouter _router;

  @override
  Widget build(BuildContext context) {
    IslandUIFoundation.configureOverlay(globalOverlay);

    return MaterialApp.router(
      title: isPetWindow ? 'appNameMochi'.tr() : 'appNamePersynth'.tr(),
      theme: buildPersynthTheme(Brightness.light),
      darkTheme: buildPersynthTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      // `island_ui_foundation` sheets and desktop chrome are built on the
      // `material_ui` fork and resolve its own MaterialLocalizations; the
      // Flutter MaterialApp delegates only satisfy the Flutter tree.
      localizationsDelegates: [
        ...context.localizationDelegates,
        mui.GlobalMaterialLocalizations.delegate,
      ],
      routerConfig: _router.config(),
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

        // The pet window draws itself as a floating island, so it needs no
        // chrome. Everything else gets the quiet desktop frame.
        if (isPetWindow && DesktopWindowFrame.isPlatformDesktop) return content;

        // DesktopWindowFrame (island_ui_foundation) paints with the
        // `material_ui` fork's Material, which reads a separate theme system
        // from Flutter's. Without a material_ui Theme in scope it falls back
        // to the fork's default (always-light) scheme. Mirror the app scheme
        // so the chrome (the shell step, by design) follows light/dark mode,
        // and the app family so the frame's own text is set in Nunito rather
        // than whatever the fork defaults to on this platform.
        final scheme = Theme.of(context).colorScheme;
        final brightness = Theme.of(context).brightness;
        final chromeScheme = mui.ColorScheme.fromSeed(
          seedColor: scheme.primary,
          brightness: brightness,
        ).copyWith(surfaceContainer: scheme.surfaceContainer);
        final chromeTheme = mui.ThemeData(
          brightness: brightness,
          colorScheme: chromeScheme,
          // The fork's `copyWith` carries no font family, so the family is
          // set at construction — the same way the fleet's fork themes are
          // built.
          fontFamily: PersynthFonts.sans,
        );

        // The launch update check rides with the main window's frame. The pet
        // window is a second engine of the same app, and one check per launch
        // is what the preference in settings promises.
        return UpdateCheckOnLaunch(
          child: mui.Theme(
            data: chromeTheme,
            child: DesktopWindowFrame(
              isDesktopPlatform: DesktopWindowFrame.isPlatformDesktop,
              title: Text(
                isPetWindow ? 'appNameMochi'.tr() : 'appNamePersynth'.tr(),
                style: TextStyle(
                  fontFamily: PersynthFonts.sans,
                  fontSize: 11,
                  letterSpacing: 1.1,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              child: content,
            ),
          ),
        );
      },
    );
  }
}
