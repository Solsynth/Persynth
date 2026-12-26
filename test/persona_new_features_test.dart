import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:snya/personality/console_providers.dart';
import 'package:snya/personality/interaction_providers.dart';
import 'package:snya/personality/personality_api.dart';
import 'package:snya/screens/ai_console_tabs.dart';
import 'package:snya/screens/connectors_card.dart';
import 'package:snya/screens/providers_tab.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>>? extraHeaders,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
      ...?extraHeaders,
    },
  );
}

void main() {
  group('External connectors API & models', () {
    test('parses connector statuses, OAuth start, token connect, and disconnect', () async {
      final adapter = _StubAdapter((options) {
        if (options.method == 'GET' && options.path == '/persona/connectors') {
          return _jsonResponse({
            'connectors': [
              {
                'provider': 'github',
                'name': 'GitHub',
                'broker': 'stargate',
                'configured': true,
                'oauth_available': true,
                'connected': true,
                'username': 'octocat',
                'scopes': ['repo', 'read:user'],
                'needs_reauth': false,
              },
            ],
          });
        }
        if (options.method == 'POST' &&
            options.path == '/persona/connectors/github/start') {
          return _jsonResponse({
            'provider': 'github',
            'broker': 'stargate',
            'authorization_url': 'https://auth.solian.app/connect/github',
            'state': 'st-1',
            'scopes': ['repo'],
          });
        }
        if (options.method == 'POST' &&
            options.path == '/persona/connectors/github/token') {
          return _jsonResponse({
            'provider': 'github',
            'name': 'GitHub',
            'configured': true,
            'connected': true,
            'username': 'octocat',
          });
        }
        if (options.method == 'DELETE' &&
            options.path == '/persona/connectors/github') {
          return _jsonResponse({
            'provider': 'github',
            'name': 'GitHub',
            'configured': true,
            'connected': false,
          });
        }
        return _jsonResponse({'error': 'unexpected'}, statusCode: 404);
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'))
        ..httpClientAdapter = adapter;
      final api = PersonalityApi(dio);

      final list = await api.listConnectorStatuses();
      expect(list, hasLength(1));
      expect(list.first.provider, 'github');
      expect(list.first.broker, 'stargate');
      expect(list.first.username, 'octocat');
      expect(list.first.connected, isTrue);

      final start = await api.startConnectorOAuth('github');
      expect(start.authorizationUrl, 'https://auth.solian.app/connect/github');
      expect(start.broker, 'stargate');

      final connected = await api.connectConnectorWithToken(
        'github',
        token: 'ghp_test',
      );
      expect(connected.connected, isTrue);

      final disconnected = await api.disconnectConnector('github');
      expect(disconnected.connected, isFalse);
    });

    testWidgets('ConnectorsCard renders GitHub status and reauth action', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            connectorStatusesProvider.overrideWith(
              (ref) async => const [
                SnConnectorStatus(
                  provider: 'github',
                  name: 'GitHub',
                  broker: 'stargate',
                  configured: true,
                  oauthAvailable: true,
                  connected: false,
                  needsReauth: true,
                ),
              ],
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ConnectorsCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('connectorNeedsReauth'), findsOneWidget);
      expect(find.text('reconnect'), findsOneWidget);
      expect(find.text('connectorUseToken'), findsOneWidget);
    });
  });

  group('Paginated & searchable model catalog', () {
    test('passes query/type/take/offset and parses X-Total & model limits', () async {
      final adapter = _StubAdapter((options) {
        expect(options.path, '/persona/models');
        expect(options.queryParameters['q'], 'claude');
        expect(options.queryParameters['type'], 'chat');
        expect(options.queryParameters['take'], 25);
        expect(options.queryParameters['offset'], 50);
        return _jsonResponse(
          [
            {
              'id': 'openrouter/anthropic/claude-sonnet-4',
              'provider': 'openrouter',
              'name': 'claude-sonnet-4',
              'type': 'chat',
              'modalities': ['text', 'image'],
              'context_window': 200000,
              'max_completion_tokens': 16384,
            },
          ],
          extraHeaders: {
            'x-total': ['120'],
          },
        );
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'))
        ..httpClientAdapter = adapter;

      final page = await fetchPersonalityModelsPage(
        dio,
        query: 'claude',
        type: 'chat',
        take: 25,
        offset: 50,
      );
      expect(page.total, 120);
      expect(page.hasMore, isTrue);
      expect(page.items, hasLength(1));
      expect(page.items.first.contextWindow, 200000);
      expect(page.items.first.maxCompletionTokens, 16384);
    });
  });

  group('Provider model auto-discovery', () {
    test('POST /persona/providers/:id/discover returns updated models', () async {
      final adapter = _StubAdapter((options) {
        expect(options.method, 'POST');
        expect(options.path, '/persona/providers/my-prov/discover');
        return _jsonResponse({
          'id': 'my-prov',
          'source': 'user',
          'type': 'openai-compatible',
          'base_url': 'https://api.example.com/v1',
          'models': [
            {'name': 'gpt-4o-mini'},
            {'name': 'text-embedding-3-small', 'type': 'embedding'},
          ],
          'enabled': true,
        });
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'))
        ..httpClientAdapter = adapter;
      final api = PersonalityApi(dio);

      final provider = await api.discoverAiProviderModels('my-prov');
      expect(provider.id, 'my-prov');
      expect(provider.models, hasLength(2));
      expect(provider.models[1].type, 'embedding');
    });

    testWidgets(
      'Providers tab merges server-offered official providers into BYOK and keeps custom providers separate',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              byokPresetsProvider.overrideWith(
                (ref) async => const [
                  SnByokPreset(
                    id: 'deepseek',
                    label: 'DeepSeek',
                    baseUrl: 'https://api.deepseek.com/v1',
                    models: ['deepseek-chat'],
                  ),
                  SnByokPreset(
                    id: 'openai',
                    label: 'OpenAI',
                    baseUrl: 'https://api.openai.com/v1',
                    models: ['gpt-4.1'],
                  ),
                ],
              ),
              byokCredentialsProvider.overrideWith((ref) async => const []),
              aiProvidersProvider.overrideWith(
                (ref) async => const [
                  SnAiProvider(
                    id: 'deepseek',
                    source: 'config',
                    type: 'openai-compatible',
                    baseUrl: 'https://api.deepseek.com/v1',
                    models: [
                      SnAiProviderModel(name: 'deepseek-chat'),
                      SnAiProviderModel(name: 'deepseek-reasoner'),
                    ],
                  ),
                  SnAiProvider(
                    id: 'my-local-vllm',
                    source: 'user',
                    ownerAccountId: 'acct-1',
                    type: 'openai-compatible',
                    baseUrl: 'https://vllm.example.com/v1',
                    models: [SnAiProviderModel(name: 'qwen-3')],
                  ),
                ],
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(body: AiConsoleProvidersTab()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('DeepSeek'), findsOneWidget);
        expect(find.text('providerServerOffered'), findsOneWidget);
        // Server-offered deepseek should not also render a custom provider card.
        expect(find.text('providerSystem'), findsNothing);
        // User-owned custom provider still renders in Custom providers.
        expect(find.text('my-local-vllm'), findsOneWidget);
        expect(find.text('providerYours'), findsOneWidget);
      },
    );
  });
}
