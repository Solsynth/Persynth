import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:persynth/auth/solar_auth_controller.dart';
import 'package:persynth/auth/solar_auth_service.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/plugins/plugin_registry.dart';
import 'package:persynth/plugins/web_tools_plugin.dart';
import 'package:persynth/screens/settings_page.dart';
import 'package:persynth/theme/app_theme.dart';

import 'localization_harness.dart';

/// A signed-in account with no launch read behind it: the card under test only
/// needs the state, not the session lookup the real notifier performs.
class _SignedInAuth extends SolarAuthNotifier {
  _SignedInAuth(this.user);

  final SolarUser user;

  @override
  SolarAuthState build() => SolarAuthState(SolarAuthStatus.signedIn, user);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(initializeLocalization);

  testWidgets('every settings tab renders without overflowing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    // The console tabs read the secure session; answer with no session so the
    // request path settles into its error state instead of hanging.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: localizedApp(
          (context) => MaterialApp(
            theme: buildPersynthTheme(Brightness.light),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SettingsPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // General holds the account/server settings; the rest are the AI console,
    // built for a full screen and now hosted a tab bar lower.
    for (final label in [
      'General',
      'Catalog',
      'Billing',
      'Usage',
      'Credentials',
      'Providers',
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$label did not fit');
    }
  });

  testWidgets('the on-device web switches decide what the companion may call', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: localizedApp(
          (context) => MaterialApp(
            theme: buildPersynthTheme(Brightness.light),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SettingsPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage)),
    );
    List<String> offered() =>
        container.read(pluginToolsProvider).map((tool) => tool.name).toList();

    // The on-device web switches are on out of the box.
    expect(offered(), ['web_search', 'web_fetch']);

    // Search and fetch are one row each, and both start on.
    for (final label in ['Web search', 'Web fetch']) {
      final row = find.widgetWithText(SwitchListTile, label);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(row).value, isTrue, reason: label);
    }

    // The Solar Network sets are server tools now: their switches must not
    // linger in the client plugin list as duplicates.
    for (final label in [
      'Moments & feed',
      'Messages',
      'Notifications',
      'Calendar',
      'Daily rituals',
      'Profile & standing',
      'Wallet',
      'Mail',
      'Boards',
    ]) {
      expect(find.widgetWithText(SwitchListTile, label), findsNothing);
    }

    final web = find.widgetWithText(SwitchListTile, 'Web search');
    await tester.ensureVisible(web);
    await tester.pumpAndSettle();
    await tester.tap(web);
    await tester.pumpAndSettle();

    // Only what is switched on is ever offered to the model: fetch has its own
    // switch and stays on when search is withdrawn.
    expect(offered(), ['web_fetch']);
    expect(preferences.getBool(const WebSearchPlugin().storeKey), isFalse);
    expect(preferences.getBool(const WebFetchPlugin().storeKey), isNull);
  });

  testWidgets('the account picture is drawn from the drive, token and all', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          solarAuthStateProvider.overrideWith(
            () => _SignedInAuth(
              const SolarUser(
                name: 'Michan',
                handle: 'michan',
                pictureId: 'pic-1',
              ),
            ),
          ),
          solarAccessTokenProvider.overrideWith((ref) async => 'token-1'),
        ],
        child: localizedApp(
          (context) => MaterialApp(
            theme: buildPersynthTheme(Brightness.light),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SettingsPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage)),
    );
    final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
    final image =
        (avatar.foregroundImage! as ResizeImage).imageProvider as NetworkImage;

    // The profile's picture is a drive file, so its URL is the drive's and the
    // request has to carry the account's token — the endpoint is behind it.
    expect(
      image.url,
      '${container.read(personalityDriveBaseUrlProvider)}/files/pic-1',
    );
    expect(image.headers, {'Authorization': 'Bearer token-1'});
  });

  testWidgets('an account with no picture falls back to the person icon', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          solarAuthStateProvider.overrideWith(
            () => _SignedInAuth(
              const SolarUser(name: 'Michan', handle: 'michan'),
            ),
          ),
          solarAccessTokenProvider.overrideWith((ref) async => 'token-1'),
        ],
        child: localizedApp(
          (context) => MaterialApp(
            theme: buildPersynthTheme(Brightness.light),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SettingsPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
    expect(avatar.foregroundImage, isNull);
    expect(find.byIcon(Symbols.person_rounded), findsOneWidget);
  });

  testWidgets('the language picker overrides the machine and hands it back', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    final preferences = await SharedPreferences.getInstance();

    Future<void> pump() => tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: localizedApp(
          (context) => MaterialApp(
            theme: buildPersynthTheme(Brightness.light),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SettingsPage(),
          ),
        ),
      ),
    );

    await pump();
    await tester.pumpAndSettle();
    expect(find.text('Display language'), findsOneWidget);

    // The machine reports English, and Chinese is not installed on it, so the
    // choice is the only way to read the other catalogue at all.
    await tester.tap(find.byType(DropdownButton<String?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简体中文').last);
    await tester.pumpAndSettle();

    expect(find.text('显示语言'), findsOneWidget);
    expect(preferences.getString('persynth_language'), 'zh-CN');

    // Handing it back to the machine is a choice in its own right, so it has
    // to stay chosen rather than snapping to whatever resolved.
    await tester.tap(find.byType(DropdownButton<String?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随系统').last);
    await tester.pumpAndSettle();

    expect(find.text('Display language'), findsOneWidget);
    expect(preferences.getString('persynth_language'), isNull);
    expect(
      tester
          .widget<DropdownButton<String?>>(find.byType(DropdownButton<String?>))
          .value,
      isNull,
    );
  });
}
