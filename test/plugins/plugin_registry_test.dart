import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:persynth/personality/local_tool.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/plugins/plugin.dart';
import 'package:persynth/plugins/plugin_registry.dart';
import 'package:persynth/plugins/web_tools_plugin.dart';

/// A plugin that exists only in the test: proof that a capability added to the
/// registry is offered, loadable and explained without anything else changing.
class _EchoPlugin extends SnPlugin {
  const _EchoPlugin();

  @override
  String get id => 'echo';

  @override
  String get label => 'Echo';

  @override
  String get description => 'Repeats what it is given.';

  @override
  String get summary => 'Repeat text back';

  @override
  bool get onDemand => true;

  @override
  Map<String, String> get overrides => const {'server_echo': 'echo'};

  @override
  List<SnLocalTool> buildTools(SnPluginContext context) => [
    SnLocalTool(
      name: 'echo',
      description: 'Repeat the text.',
      parameters: const {
        'type': 'object',
        'properties': {
          'text': {'type': 'string'},
        },
        'required': ['text'],
      },
      execute: (arguments) async => '${arguments['text']}',
    ),
  ];

  @override
  List<String> systemPrompt(SnPluginContext context) => const [
    'An echo tool is loaded.',
  ];
}

/// The wired names the model would be offered.
List<String> _names(ProviderContainer container) =>
    container.read(pluginToolsProvider).map((tool) => tool.name).toList();

Future<ProviderContainer> _launch([
  Map<String, Object> stored = const {},
  List<SnPlugin>? registry,
]) async {
  SharedPreferences.setMockInitialValues(stored);
  return _containerWith(await SharedPreferences.getInstance(), registry);
}

/// A container over an already-loaded preferences instance, which is what a
/// relaunch looks like: same stored switches, no app in between.
ProviderContainer _containerWith(
  SharedPreferences preferences,
  List<SnPlugin>? registry,
) {
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      if (registry != null) pluginRegistryProvider.overrideWithValue(registry),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Runs the activation tool the registry advertises, by the name the model
/// calls it under.
Future<String> _load(ProviderContainer container, String skillName) async {
  final tool = container
      .read(pluginToolsProvider)
      .firstWhere((tool) => tool.name == loadSkillToolName);
  return tool.execute({'skill': namespacedToolName(skillName)});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'ships the on-device web tools on by default, in registry order',
    () async {
      final container = await _launch();

      expect(_names(container), ['web_search', 'web_fetch']);
      expect(container.read(pluginSkillsProvider), isEmpty);
    },
  );

  test('a loaded plugin replaces the server copies of what it does', () async {
    final container = await _launch(const {}, const [
      WebSearchPlugin(),
      WebFetchPlugin(),
      _EchoPlugin(),
    ]);

    // The web set is on out of the box, so from the first run it claims the
    // two server tools it answers: search, and reading a page.
    expect(container.read(pluginOverridesProvider), [
      'read_webpage',
      'web_search',
    ]);

    // An on-demand set replaces nothing until the model has loaded it — its
    // tools are not on the run yet, so the server's copies have to stay.
    final notifier = container.read(pluginEnablementProvider.notifier);
    await notifier.setEnabled('echo', true);
    expect(container.read(pluginOverridesProvider), [
      'read_webpage',
      'web_search',
    ]);

    await _load(container, 'echo');
    expect(container.read(pluginOverridesProvider), [
      'read_webpage',
      'server_echo',
      'web_search',
    ]);
  });

  test('an override always names a tool the plugin actually offers', () async {
    // An override removes the server's tool, so a claim with no local tool
    // behind it does not move a capability, it deletes one. The value is the
    // claim written down where it can be held to account.
    final container = await _launch();
    final context = container.read(pluginContextProvider);
    for (final plugin in [...kBuiltInPlugins, const _EchoPlugin()]) {
      final built = plugin.buildTools(context).map((tool) => tool.name).toSet();
      for (final entry in plugin.overrides.entries) {
        expect(
          entry.key,
          matches(RegExp(r'^[a-zA-Z0-9_-]+$')),
          reason: '${plugin.id} overrides a name the wire cannot carry',
        );
        expect(
          entry.key,
          isNot(startsWith(kLocalToolNamespace)),
          reason: '${plugin.id} overrides a server name, not a local one',
        );
        expect(
          built,
          contains(entry.value),
          reason:
              '${plugin.id} claims the server\'s ${entry.key} is covered by '
              '${entry.value}, which it does not offer',
        );
      }
    }
  });

  test(
    'an on-demand plugin is advertised, not sent until it is loaded',
    () async {
      final container = await _launch(const {}, const [
        WebSearchPlugin(),
        WebFetchPlugin(),
        _EchoPlugin(),
      ]);
      await container
          .read(pluginEnablementProvider.notifier)
          .setEnabled('echo', true);

      // The set costs only its name until the model asks for it.
      expect(_names(container), ['web_search', 'web_fetch', loadSkillToolName]);
      expect(container.read(pluginSkillsProvider).map((skill) => skill.name), [
        'echo',
      ]);

      final loaded = await _load(container, 'echo');
      expect(loaded, contains('"ok":true'));
      expect(_names(container), ['web_search', 'web_fetch', 'echo']);
      expect(container.read(pluginSkillsProvider), isEmpty);
    },
  );

  test(
    'a loaded plugin contributes its prompt text, an unloaded one does not',
    () async {
      final container = await _launch(const {}, const [
        WebSearchPlugin(),
        WebFetchPlugin(),
        _EchoPlugin(),
      ]);

      expect(container.read(pluginSystemPromptProvider).length, 2);
      expect(
        container.read(pluginSystemPromptProvider).first,
        contains('local_web_search'),
      );
      expect(
        container.read(pluginSystemPromptProvider).last,
        contains('local_web_fetch'),
      );

      await container
          .read(pluginEnablementProvider.notifier)
          .setEnabled('echo', true);
      expect(
        container.read(pluginSystemPromptProvider).length,
        2,
        reason: 'an unloaded plugin has said nothing yet',
      );

      await _load(container, 'echo');
      final fragments = container.read(pluginSystemPromptProvider);
      expect(fragments.length, 3);
      expect(fragments.last, 'An echo tool is loaded.');
    },
  );

  test('an unknown skill is answered with what can be loaded', () async {
    final container = await _launch(const {}, const [
      WebSearchPlugin(),
      WebFetchPlugin(),
      _EchoPlugin(),
    ]);
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('echo', true);

    final answer = await _load(container, 'nope');

    expect(answer, contains('"ok":false'));
    expect(answer, contains('local_echo'));
  });

  test('switching a plugin off takes its tools off the run', () async {
    final container = await _launch(const {}, const [
      WebSearchPlugin(),
      WebFetchPlugin(),
      _EchoPlugin(),
    ]);
    final enablement = container.read(pluginEnablementProvider.notifier);
    await enablement.setEnabled('echo', true);
    await _load(container, 'echo');
    expect(_names(container), contains('echo'));

    await enablement.setEnabled('echo', false);

    // The grant is withdrawn, not merely declined: the tools are no longer
    // offered at all, and the model is never told they exist.
    expect(_names(container), ['web_search', 'web_fetch']);
    expect(container.read(pluginSkillsProvider), isEmpty);
  });

  test('offers nothing at all when every switch is off', () async {
    final container = await _launch();
    final enablement = container.read(pluginEnablementProvider.notifier);
    await enablement.setEnabled('web_search', false);
    await enablement.setEnabled('web_fetch', false);

    expect(_names(container), isEmpty);
    expect(container.read(pluginSystemPromptProvider), isEmpty);
  });

  test('remembers the switches across launches', () async {
    final container = await _launch();
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('web_fetch', false);

    final preferences = container.read(sharedPreferencesProvider);
    expect(
      preferences.getBool(const WebFetchPlugin().storeKey),
      isFalse,
      reason: 'the switch must keep the key it has always used',
    );
    // The search switch is on by default, so nothing has had to be stored
    // for it.
    expect(preferences.getBool(const WebSearchPlugin().storeKey), isNull);

    // The next launch reads the same switches back.
    final relaunched = _containerWith(preferences, null);
    expect(relaunched.read(pluginEnablementProvider), {'web_search'});
  });

  test('a switch split in two keeps the choice the one switch made', () async {
    // The value every existing user has was written against the single web
    // switch. Turning it off was a refusal of local web access, and neither
    // half of the split may grant that back.
    final container = await _launch({kLocalWebToolsStoreKey: false});
    expect(container.read(pluginEnablementProvider), isEmpty);
    expect(_names(container), isEmpty);

    // The first touch of one switch stores the split for that half only.
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('web_search', true);
    expect(_names(container), ['web_search']);

    final preferences = container.read(sharedPreferencesProvider);
    expect(preferences.getBool(const WebSearchPlugin().storeKey), isTrue);
    expect(preferences.getBool(const WebFetchPlugin().storeKey), isNull);

    // Fetch is still off on the next launch: inherited, not re-granted.
    final relaunched = _containerWith(preferences, null);
    expect(relaunched.read(pluginEnablementProvider), {'web_search'});
  });

  test(
    'turning local search off hands web_search back to the server',
    () async {
      final container = await _launch();
      expect(container.read(pluginOverridesProvider), [
        'read_webpage',
        'web_search',
      ]);

      await container
          .read(pluginEnablementProvider.notifier)
          .setEnabled('web_search', false);

      // The server's own search is the more powerful one, so the switch is the
      // way to have it: the override goes with the local tool, and the fetch
      // switch keeps claiming its own server tool on its own.
      expect(container.read(pluginOverridesProvider), ['read_webpage']);
      expect(_names(container), ['web_fetch']);
    },
  );

  test('ignores a switch left behind by an older build', () async {
    // The stored set only ever names plugins this build has, so a stale id
    // cannot grant anything.
    final container = await _launch({pluginStoreKey('removed_plugin'): true});

    expect(
      container.read(pluginEnablementProvider),
      isNot(contains('removed_plugin')),
    );
    expect(_names(container), ['web_search', 'web_fetch']);
  });

  test('a plugin added to the registry is offered and loadable', () async {
    final container = await _launch(const {}, const [
      WebSearchPlugin(),
      WebFetchPlugin(),
      _EchoPlugin(),
    ]);

    // Its own switch key, its own label, and the model loads it by its own
    // name — no edit anywhere outside the plugin.
    expect(const _EchoPlugin().storeKey, pluginStoreKey('echo'));
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('echo', true);
    expect(_names(container), ['web_search', 'web_fetch', loadSkillToolName]);

    await _load(container, 'echo');
    expect(_names(container), ['web_search', 'web_fetch', 'echo']);
    expect(
      container.read(pluginSystemPromptProvider).last,
      'An echo tool is loaded.',
    );

    final echo = container
        .read(pluginToolsProvider)
        .firstWhere((tool) => tool.name == 'echo');
    expect(await echo.execute({'text': 'hi'}), 'hi');
  });
}
