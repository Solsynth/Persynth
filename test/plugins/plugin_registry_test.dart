import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:persynth/personality/local_tool.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/plugins/plugin.dart';
import 'package:persynth/plugins/plugin_registry.dart';

/// An on-demand plugin that exists only in the test: proof that a capability
/// added to the registry is advertised, loadable and replaces its server copy
/// without anything else changing.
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
    'An echo plugin is loaded.',
  ];
}

/// An eager plugin: its tool and prompt ride every run once enabled.
class _EagerPlugin extends SnPlugin {
  const _EagerPlugin();

  @override
  String get id => 'eager';

  @override
  String get label => 'Eager';

  @override
  String get description => 'Stays loaded.';

  @override
  String get summary => 'An eager tool';

  @override
  List<SnLocalTool> buildTools(SnPluginContext context) => [
    SnLocalTool(
      name: 'eager_tool',
      description: 'An eager tool.',
      parameters: const {'type': 'object', 'properties': {}},
      execute: (arguments) async => 'ready',
    ),
  ];

  @override
  List<String> systemPrompt(SnPluginContext context) => const [
    'An eager plugin is loaded.',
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
    'ships no built-in client tools now that the server owns them',
    () async {
      final container = await _launch();

      expect(kBuiltInPlugins, isEmpty);
      expect(_names(container), isEmpty);
      expect(container.read(pluginOverridesProvider), isEmpty);
      expect(container.read(pluginSkillsProvider), isEmpty);
      expect(container.read(pluginSystemPromptProvider), isEmpty);
    },
  );

  test(
    'an on-demand plugin is advertised, not sent until it is loaded',
    () async {
      final container = await _launch(const {}, const [_EchoPlugin()]);
      await container
          .read(pluginEnablementProvider.notifier)
          .setEnabled('echo', true);

      // Enabled is not loaded: only the activation tool is offered, and the
      // plugin's server replacement is not claimed yet.
      expect(_names(container), [loadSkillToolName]);
      expect(container.read(pluginSkillsProvider).map((skill) => skill.name), [
        'echo',
      ]);
      expect(container.read(pluginOverridesProvider), isEmpty);
      expect(container.read(pluginSystemPromptProvider), isEmpty);

      final loaded = await _load(container, 'echo');
      expect(loaded, contains('"ok":true'));
      expect(_names(container), ['echo']);
      expect(container.read(pluginSkillsProvider), isEmpty);
      expect(container.read(pluginOverridesProvider), ['server_echo']);
      expect(container.read(pluginSystemPromptProvider), [
        'An echo plugin is loaded.',
      ]);
    },
  );

  test('an eager plugin rides every run once switched on', () async {
    final container = await _launch(const {}, const [_EagerPlugin()]);

    expect(_names(container), isEmpty);
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('eager', true);

    expect(_names(container), ['eager_tool']);
    expect(container.read(pluginSystemPromptProvider), [
      'An eager plugin is loaded.',
    ]);

    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('eager', false);
    expect(_names(container), isEmpty);
    expect(container.read(pluginSystemPromptProvider), isEmpty);
  });

  test('an override always names a tool the plugin actually offers', () async {
    // An override removes the server's tool, so a claim with no local tool
    // behind it does not move a capability, it deletes one.
    final container = await _launch(const {}, const [_EchoPlugin()]);
    final context = container.read(pluginContextProvider);
    for (final plugin in container.read(pluginRegistryProvider)) {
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

  test('an unknown skill is answered with what can be loaded', () async {
    final container = await _launch(const {}, const [_EchoPlugin()]);
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('echo', true);

    final answer = await _load(container, 'nope');

    expect(answer, contains('"ok":false'));
    expect(answer, contains('local_echo'));
  });

  test(
    'switching an on-demand plugin off takes its tools off the run',
    () async {
      final container = await _launch(const {}, const [_EchoPlugin()]);
      final enablement = container.read(pluginEnablementProvider.notifier);
      await enablement.setEnabled('echo', true);
      await _load(container, 'echo');
      expect(_names(container), ['echo']);

      await enablement.setEnabled('echo', false);

      // The grant is withdrawn, not merely declined: the tools are no longer
      // offered at all, and the model is never told they exist.
      expect(_names(container), isEmpty);
      expect(container.read(pluginOverridesProvider), isEmpty);
      expect(container.read(pluginSkillsProvider), isEmpty);
    },
  );

  test('remembers the switches across launches', () async {
    final container = await _launch(const {}, const [_EchoPlugin()]);
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('echo', true);

    final preferences = container.read(sharedPreferencesProvider);
    expect(preferences.getBool(const _EchoPlugin().storeKey), isTrue);

    final relaunched = _containerWith(preferences, const [_EchoPlugin()]);
    expect(relaunched.read(pluginEnablementProvider), {'echo'});
  });

  test('ignores a switch left behind by an older build', () async {
    // The stored set only ever names plugins this build has, so a stale id
    // cannot grant anything — including the removed web plugins' switches.
    final container = await _launch({
      pluginStoreKey('removed_plugin'): true,
      'persynth_local_tools_web': true,
      'persynth_plugin_web_search': true,
    });

    expect(
      container.read(pluginEnablementProvider),
      isNot(contains('removed_plugin')),
    );
    expect(container.read(pluginEnablementProvider), isEmpty);
    expect(_names(container), isEmpty);
  });

  test('a plugin added to the registry is offered and loadable', () async {
    final container = await _launch(const {}, const [_EchoPlugin()]);

    // Its own switch key, its own label, and the model loads it by its own
    // name — no edit anywhere outside the plugin.
    expect(const _EchoPlugin().storeKey, pluginStoreKey('echo'));
    await container
        .read(pluginEnablementProvider.notifier)
        .setEnabled('echo', true);
    expect(_names(container), [loadSkillToolName]);

    await _load(container, 'echo');
    expect(_names(container), ['echo']);

    final echo = container
        .read(pluginToolsProvider)
        .firstWhere((tool) => tool.name == 'echo');
    expect(await echo.execute({'text': 'hi'}), 'hi');
  });
}
