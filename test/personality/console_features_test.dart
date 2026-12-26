import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snya/personality/insight_chat_controller.dart';
import 'package:snya/personality/local_tool.dart';
import 'package:snya/personality/personality_api.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:snya/screens/agent_editor_sheet.dart';
import 'package:snya/screens/personalization_card.dart';
import 'package:snya/theme/app_theme.dart';

import '../localization_harness.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final dynamic Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final response = handler(options);
    final headers = {
      Headers.contentTypeHeader: ['application/json'],
    };
    if (response == null) {
      return ResponseBody.fromString('', 204, headers: headers);
    }
    return ResponseBody.fromString(jsonEncode(response), 200, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

PersonalityApi _apiWith(_RecordingAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'http://personality.test'));
  dio.httpClientAdapter = adapter;
  return PersonalityApi(dio);
}

class _PausedRunApi extends PersonalityApi {
  _PausedRunApi() : super(Dio());

  final StreamController<PersonalityRunEvent> events = StreamController();
  final List<(String, String)> continued = [];

  @override
  Future<String> createConversation({
    required String agentId,
    String title = '',
  }) async => 'c1';

  @override
  Stream<PersonalityRunEvent> runConversation({
    required String conversationId,
    required String message,
    List<String> attachmentIds = const [],
    List<SnRunInputPart> inputParts = const [],
    List<SnLocalTool> clientTools = const [],
    List<SnClientSkill> clientSkills = const [],
    List<String> overrides = const [],
    List<String> context = const [],
    String? reasoningEffort,
    bool? disableReasoning,
    String? model,
    CancelToken? cancelToken,
  }) => events.stream;

  @override
  Future<void> continueRun(String conversationId, String runId) async {
    continued.add((conversationId, runId));
  }
}

class _AgentSaveApi extends PersonalityApi {
  _AgentSaveApi() : super(Dio());

  Map<String, dynamic>? patch;

  @override
  Future<SnPersonalityAgent> updateAgent(
    String id,
    Map<String, dynamic> patch,
  ) async {
    this.patch = patch;
    return SnPersonalityAgent(
      id: id,
      name: patch['name']?.toString() ?? 'Mochi',
      abilities: [
        for (final ability in patch['abilities'] as List? ?? const [])
          ability.toString(),
      ],
      enabled: true,
      ownerAccountId: 'acct-1',
      source: 'user',
    );
  }
}

class _PersonalizationApi extends PersonalityApi {
  _PersonalizationApi() : super(Dio());

  SnPersonalizationPreference current = const SnPersonalizationPreference(
    personalizationEnabled: true,
    allowPosts: true,
  );
  bool? lastEnabled;

  @override
  Future<SnPersonalizationPreference> personalizationPreference() async =>
      current;

  @override
  Future<SnPersonalizationPreference> setPersonalizationPreference({
    bool? personalizationEnabled,
    bool? allowPosts,
    bool? allowChats,
    bool? allowEmail,
  }) async {
    lastEnabled = personalizationEnabled;
    final enabled = personalizationEnabled ?? current.personalizationEnabled;
    current = SnPersonalizationPreference(
      personalizationEnabled: enabled,
      allowPosts: enabled ? (allowPosts ?? current.allowPosts) : false,
      allowChats: enabled ? (allowChats ?? current.allowChats) : false,
      allowEmail: enabled ? (allowEmail ?? current.allowEmail) : false,
    );
    return current;
  }
}

Widget _app(Widget home) => localizedApp(
  (context) => MaterialApp(
    theme: buildSnyaTheme(Brightness.light),
    locale: context.locale,
    supportedLocales: context.supportedLocales,
    localizationsDelegates: [
      ...context.localizationDelegates,
      mui.GlobalMaterialLocalizations.delegate,
    ],
    home: home,
  ),
);

Future<void> _pumpRoot(WidgetTester tester, Widget root) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(root);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalization);

  test(
    'new persona endpoints and payloads are mirrored by the client',
    () async {
      final adapter = _RecordingAdapter((options) {
        final key = '${options.method} ${options.path}';
        return switch (key) {
          'GET /persona/profiles/personalization' => {
            'personalization_enabled': true,
            'allow_posts': true,
            'allow_chats': false,
            'allow_email': false,
          },
          'PUT /persona/profiles/personalization' => {
            'personalization_enabled': false,
            'allow_posts': false,
            'allow_chats': false,
            'allow_email': false,
          },
          'GET /persona/providers' => [
            {
              'id': 'usrp_1',
              'owner_account_id': 'acct-1',
              'source': 'user',
              'type': 'openai-compatible',
              'base_url': 'https://api.example.com/v1',
              'enabled': true,
              'has_api_key': true,
              'api_key_prefix': 'sk-...abcd',
              'models': [
                {'name': 'gpt-4.1-mini'},
              ],
            },
          ],
          'POST /persona/providers' => {
            'id': 'usrp_1',
            'source': 'user',
            'type': 'openai-compatible',
            'base_url': 'https://api.example.com/v1',
            'enabled': true,
            'models': [
              {'name': 'gpt-4.1-mini'},
            ],
          },
          'PATCH /persona/providers/usrp_1' => {
            'id': 'usrp_1',
            'source': 'user',
            'type': 'openai-compatible',
            'base_url': 'https://api.example.com/v1',
            'enabled': false,
            'models': [
              {'name': 'gpt-4.1-mini'},
            ],
          },
          'GET /persona/byok/presets' => [
            {
              'id': 'openai',
              'label': 'OpenAI',
              'aliases': ['oa'],
              'type': 'openai',
              'base_url': 'https://api.openai.com/v1',
              'models': ['gpt-4.1-mini'],
            },
          ],
          'GET /persona/byok' => [
            {
              'id': 'byok_1',
              'provider': 'openai',
              'name': 'Main key',
              'api_key_prefix': 'dummy-prefix',
              'enabled': true,
            },
          ],
          'PUT /persona/byok/openai' => {
            'id': 'byok_1',
            'provider': 'openai',
            'name': 'Main key',
            'api_key_prefix': 'dummy-prefix',
            'enabled': true,
          },
          'GET /persona/local-agents/setup' => {
            'base_url': 'https://api.example.com/v1',
            'chat_completions_url':
                'https://api.example.com/v1/chat/completions',
            'default_model': 'openai/gpt-4.1-mini',
            'available_models': ['openai/gpt-4.1-mini'],
            'targets': [
              {
                'target': 'opencode',
                'display_name': 'OpenCode',
                'mode': 'both',
                'supports_plugin': true,
                'config_path_hint': '~/.config/opencode/opencode.json',
                'config_content': '{"provider":{}}',
                'plugin_path_hint': '~/.config/opencode/plugins/persona.js',
                'plugin_content': 'export const plugin = {};',
                'env': {'PERSONA_API_KEY': '<YOUR_PERSONA_API_KEY>'},
                'verify_command': 'opencode --version',
                'setup_steps': ['Save the config.'],
              },
            ],
          },
          'POST /persona/local-agents/setup' => {
            'credential': {
              'id': 'cred_1',
              'name': 'laptop',
              'token_prefix': 'sat_...',
            },
            'token': 'sat_full_token',
            'base_url': 'https://api.example.com/v1',
            'chat_completions_url':
                'https://api.example.com/v1/chat/completions',
            'default_model': 'openai/gpt-4.1-mini',
            'setup': {
              'target': 'opencode',
              'display_name': 'OpenCode',
              'mode': 'plugin',
              'supports_plugin': true,
              'plugin_path_hint': '~/.config/opencode/plugins/persona.js',
              'plugin_content': 'export const plugin = {};',
              'env': {'PERSONA_API_KEY': 'sat_full_token'},
              'setup_steps': ['Save the plugin.'],
            },
          },
          'GET /persona/billing/me/ledger/timeseries' => {
            'granularity': 'hour',
            'from': '2026-03-01T09:00:00Z',
            'to': '2026-03-01T11:00:00Z',
            'buckets': [
              {
                'key': '2026-03-01T10:00Z',
                'currency': 'golds',
                'entries': 1,
                'input_tokens': 10,
                'output_tokens': 5,
                'amount': '1.25',
              },
            ],
            'totals': [
              {
                'currency': 'golds',
                'entries': 1,
                'input_tokens': 10,
                'output_tokens': 5,
                'amount': '1.25',
              },
            ],
          },
          'GET /persona/memories' => [
            {
              'id': 'm1',
              'account_id': 'acct-1',
              'agent_id': 'a1',
              'scope': 'user',
              'category': 'preference',
              'key': 'tea',
              'content': 'Prefers green tea.',
              'confidence': 0.9,
              'confirmed': true,
              'pinned': true,
              'status': 'active',
            },
          ],
          'POST /persona/memories' => {
            'id': 'm2',
            'account_id': 'acct-1',
            'agent_id': 'a1',
            'scope': 'user',
            'category': 'preference',
            'key': 'music',
            'content': 'Likes ambient music.',
            'confidence': 1,
            'confirmed': true,
            'status': 'active',
          },
          'POST /persona/agents/a1/autonomous-runs' => {
            'run': {'id': 'r1', 'status': 'queued', 'agent_id': 'a1'},
            'thread': {'id': 'c1'},
          },
          _ => null,
        };
      });
      final api = _apiWith(adapter);

      await api.continueRun('c1', 'r1');
      expect(adapter.requests.last.method, 'POST');
      expect(
        adapter.requests.last.path,
        '/persona/conversations/c1/runs/r1/continue',
      );

      final personalization = await api.personalizationPreference();
      expect(personalization.personalizationEnabled, isTrue);
      expect(personalization.allowPosts, isTrue);
      final changed = await api.setPersonalizationPreference(
        personalizationEnabled: false,
      );
      expect(changed.personalizationEnabled, isFalse);
      expect(changed.allowPosts, isFalse);
      expect(adapter.requests.last.data, {'personalization_enabled': false});

      final providers = await api.listAiProviders();
      expect(providers.single.id, 'usrp_1');
      expect(providers.single.isUserOwned, isTrue);
      expect(providers.single.models.single.name, 'gpt-4.1-mini');
      final createdProvider = await api.createAiProvider({
        'type': 'openai-compatible',
        'base_url': 'https://api.example.com/v1',
        'models': [
          {'name': 'gpt-4.1-mini'},
        ],
        'supports_vision': true,
        'enabled': true,
      });
      expect(createdProvider.id, 'usrp_1');
      expect(adapter.requests.last.path, '/persona/providers');
      final updatedProvider = await api.updateAiProvider('usrp_1', {
        'enabled': false,
      });
      expect(updatedProvider.enabled, isFalse);
      await api.deleteAiProvider('usrp_1');
      expect(adapter.requests.last.method, 'DELETE');

      final presets = await api.byokPresets();
      expect(presets.single.id, 'openai');
      expect(presets.single.aliases, ['oa']);
      final byok = await api.byokCredentials();
      expect(byok.single.apiKeyPrefix, 'dummy-prefix');
      final savedByok = await api.setByokCredential(
        'openai',
        name: 'Main key',
        apiKey: 'sk-1234',
      );
      expect(savedByok.provider, 'openai');
      expect(adapter.requests.last.data, {
        'name': 'Main key',
        'api_key': 'sk-1234',
      });
      await api.deleteByokCredential('openai');
      expect(adapter.requests.last.path, '/persona/byok/openai');

      final guide = await api.localAgentSetupGuide(
        baseUrl: 'https://api.example.com/v1',
      );
      expect(guide.targets.single.supportsPlugin, isTrue);
      expect(
        adapter.requests.last.uri.queryParameters['base_url'],
        'https://api.example.com/v1',
      );
      final setup = await api.setupLocalAgent(
        target: 'opencode',
        mode: 'plugin',
        name: 'laptop',
        usageLimit: '20',
      );
      expect(setup.token, 'sat_full_token');
      expect(setup.setup?.pluginContent, contains('export const plugin'));
      expect(adapter.requests.last.data, {
        'target': 'opencode',
        'mode': 'plugin',
        'name': 'laptop',
        'usage_limit': '20',
      });

      final series = await api.billingLedgerTimeseries(
        const SnBillingTimeseriesQuery(
          days: 7,
          granularity: 'hour',
          key: 'action',
          value: 'generation',
        ),
      );
      expect(series.granularity, 'hour');
      expect(series.buckets.single.amount, '1.25');
      expect(series.totals.single.currency, 'golds');
      final query = adapter.requests.last.uri.queryParameters;
      expect(query['granularity'], 'hour');
      expect(query['action'], 'generation');
      expect(DateTime.tryParse(query['from'] ?? ''), isNotNull);
      expect(DateTime.tryParse(query['to'] ?? ''), isNotNull);

      final memories = await api.listAgentMemories(
        'a1',
        query: 'tea',
        limit: 20,
      );
      expect(memories.single.pinned, isTrue);
      expect(adapter.requests.last.uri.queryParameters, {
        'agent_id': 'a1',
        'limit': '20',
        'q': 'tea',
      });
      final savedMemory = await api.saveAgentMemory(
        agentId: 'a1',
        category: 'preference',
        key: 'music',
        content: 'Likes ambient music.',
      );
      expect(savedMemory.id, 'm2');
      expect(adapter.requests.last.data, {
        'agent_id': 'a1',
        'scope': 'user',
        'category': 'preference',
        'key': 'music',
        'content': 'Likes ambient music.',
        'confidence': 1.0,
        'confirmed': true,
      });
      await api.deleteAgentMemory(agentId: 'a1', memoryId: 'm1');
      expect(adapter.requests.last.path, '/persona/memories/m1');
      expect(adapter.requests.last.uri.queryParameters['agent_id'], 'a1');
      await api.resetAgentMemories('a1');
      expect(adapter.requests.last.path, '/persona/agents/a1/memories');

      final autonomous = await api.triggerAutonomousRun(
        'a1',
        threadId: 'c1',
        prompt: 'Check the build.',
      );
      expect(autonomous.runId, 'r1');
      expect(adapter.requests.last.path, '/persona/agents/a1/autonomous-runs');
      expect(adapter.requests.last.data, {
        'thread_id': 'c1',
        'prompt': 'Check the build.',
        'trigger': 'manual',
      });
    },
  );

  test('continued runs parse and resume through the controller', () async {
    final records = await parsePersonalityRunEventRecords(
      Stream.fromIterable([
        utf8.encode(
          'id: 1\nevent: run.awaiting_input\n'
          'data: {"run_id":"r1","kind":"continue_required","request":{"kind":"continue_required","reason":"turn_limit","turns_used":6,"max_turns":6,"message":"Paused at limit"}}\n\n',
        ),
        utf8.encode(
          'id: 2\nevent: run.continued\n'
          'data: {"run_id":"r1","turn_baseline":6}\n\n',
        ),
      ]),
    ).toList();
    expect(records, hasLength(2));
    final awaiting = records.first.event as PersonalityRunAwaitingInput;
    expect(awaiting.jobId, isEmpty);
    expect(awaiting.kind, 'continue_required');
    expect(awaiting.request?['max_turns'], 6);
    expect(records.last.event, isA<PersonalityRunContinued>());

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _PausedRunApi();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        personalityApiProvider.overrideWithValue(api),
        personalityAgentsProvider.overrideWith(
          (ref) async => const [
            SnPersonalityAgent(id: 'a1', name: 'Michan', enabled: true),
          ],
        ),
      ],
    );
    addTearDown(() async {
      await api.events.close();
      container.dispose();
    });
    container.listen(insightChatControllerProvider, (_, _) {});
    final controller = container.read(insightChatControllerProvider.notifier);
    controller.selectAgent('a1');

    final sending = controller.send('long task');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    api.events.add(const PersonalityRunStarted('r1'));
    api.events.add(
      const PersonalityRunAwaitingInput(
        runId: 'r1',
        jobId: '',
        kind: 'continue_required',
        request: {
          'reason': 'turn_limit',
          'message': 'Paused at limit',
          'turns_used': 6,
          'max_turns': 6,
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    var state = container.read(insightChatControllerProvider);
    expect(state.pendingContinue?.runId, 'r1');
    expect(state.pendingContinue?.message, 'Paused at limit');
    expect(state.pendingContinue?.maxTurns, 6);
    expect(state.busy, isTrue);

    await controller.continuePendingRun();
    expect(api.continued, [('c1', 'r1')]);
    state = container.read(insightChatControllerProvider);
    expect(state.pendingContinue, isNull);

    api.events.add(const PersonalityRunContinued(runId: 'r1', turnBaseline: 6));
    api.events.add(const PersonalityRunCompleted('Done'));
    await api.events.close();
    await sending;
    expect(container.read(insightChatControllerProvider).busy, isFalse);
  });

  testWidgets('agent editor offers notify and keeps server abilities', (
    tester,
  ) async {
    final api = _AgentSaveApi();
    await _pumpRoot(
      tester,
      ProviderScope(
        overrides: [personalityApiProvider.overrideWithValue(api)],
        child: _app(
          Scaffold(
            body: Builder(
              builder: (dialogContext) => Center(
                child: FilledButton(
                  onPressed: () => showAgentEditorSheet(
                    dialogContext,
                    agent: const SnPersonalityAgent(
                      id: 'usr_1',
                      name: 'Mochi',
                      abilities: [
                        'humanizer',
                        'auto_chat',
                        'knowledge',
                        'notify',
                      ],
                      enabled: true,
                      ownerAccountId: 'acct-1',
                      source: 'user',
                    ),
                    modelIds: [],
                  ),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();

    expect(find.byType(SheetScaffold), findsOneWidget);
    expect(find.text('notify'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.patch?['abilities'], ['humanizer', 'notify', 'knowledge']);
  });

  testWidgets('personalization card saves the consent toggle', (tester) async {
    final api = _PersonalizationApi();
    await _pumpRoot(
      tester,
      ProviderScope(
        overrides: [personalityApiProvider.overrideWithValue(api)],
        child: _app(
          const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: PersonalizationCard(),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Build a profile from my conversations'), findsOneWidget);
    expect(find.text('Use Solar posts'), findsOneWidget);

    await tester.tap(
      find.widgetWithText(
        SwitchListTile,
        'Build a profile from my conversations',
      ),
    );
    await tester.pumpAndSettle();

    expect(api.lastEnabled, isFalse);
    expect(find.text('Use Solar posts'), findsNothing);
  });
}
