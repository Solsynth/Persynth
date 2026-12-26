import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:persynth/personality/insight_chat_controller.dart';
import 'package:persynth/personality/local_tool.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/plugins/plugin_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _agent = SnPersonalityAgent(id: 'a1', name: 'Michan', enabled: true);

Stream<List<int>> _bytes(List<String> chunks) =>
    Stream.fromIterable(chunks.map(utf8.encode));

/// Streams one finished turn and answers the conversation total, recording
/// what the controller asked of it.
class _UsageApi extends PersonalityApi {
  _UsageApi({this.usage, this.reportedUsage, this.runId = '', this.runCost})
    : super(Dio());

  /// What the run reports on `run.completed`.
  final SnRunUsage? usage;

  /// What the conversation usage endpoint answers with.
  final SnConversationUsage? reportedUsage;

  final String runId;
  final SnRunCost? runCost;

  int usageRequests = 0;
  String? usageConversationId;

  @override
  Future<String> createConversation({
    required String agentId,
    String title = '',
  }) async => 'conv-usage';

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
  }) async* {
    yield const PersonalityMessageDelta('Paris.');
    yield const PersonalityRunCompleted('Paris.');
    final reported = usage;
    if (reported != null) {
      yield PersonalityUsageReported(reported, runId: runId);
    }
  }

  @override
  Future<SnRunCost?> runBillingCost(String runId) async => runCost;

  @override
  Future<SnConversationUsage> conversationUsage(String conversationId) async {
    usageRequests++;
    usageConversationId = conversationId;
    return reportedUsage ??
        const SnConversationUsage(
          runs: 0,
          inputTokens: 0,
          outputTokens: 0,
          totalTokens: 0,
        );
  }
}

ProviderContainer _container(SharedPreferences prefs, _UsageApi api) {
  return ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      personalityApiProvider.overrideWithValue(api),
      personalityAgentsProvider.overrideWith((ref) async => [_agent]),
      pluginToolsProvider.overrideWithValue(const <SnLocalTool>[]),
    ],
  );
}

Future<(ProviderContainer, InsightChatController)> _launch(_UsageApi api) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = _container(prefs, api);
  addTearDown(container.dispose);
  final controller = container.read(insightChatControllerProvider.notifier);
  controller.selectAgent('a1');
  return (container, controller);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('SnRunUsage', () {
    test('reads a summed run with a known context window', () {
      final usage = SnRunUsage.fromJson({
        'input_tokens': 1005,
        'output_tokens': 507,
        'total_tokens': 1512,
        'rounds': 2,
        'context': {
          'used_tokens': 1000,
          'window_tokens': 128000,
          'used_ratio': 0.007813,
        },
      });

      expect(usage, isNotNull);
      expect(usage!.inputTokens, 1005);
      expect(usage.outputTokens, 507);
      expect(usage.totalTokens, 1512);
      expect(usage.rounds, 2);
      expect(usage.contextUsedTokens, 1000);
      expect(usage.contextWindowTokens, 128000);
      expect(usage.contextUsedRatio, closeTo(0.007813, 1e-9));
      expect(usage.hasContextWindow, isTrue);
    });

    test('keeps the prompt size when the window is unknown', () {
      final usage = SnRunUsage.fromJson({
        'input_tokens': 40,
        'output_tokens': 6,
        'total_tokens': 46,
        'rounds': 1,
        'context': {'used_tokens': 40},
      });

      expect(usage!.contextUsedTokens, 40);
      expect(usage.contextWindowTokens, isNull);
      expect(usage.contextUsedRatio, isNull);
      expect(usage.hasContextWindow, isFalse);
    });

    test('derives a total when the provider omitted one', () {
      final usage = SnRunUsage.fromJson({
        'input_tokens': 7,
        'output_tokens': 3,
        'rounds': 1,
      });
      expect(usage!.totalTokens, 10);
    });

    test('an empty payload is no usage rather than zeros', () {
      // A run the provider reported nothing for stores `{}`, so the reply must
      // render no footer instead of a "0 tokens" one.
      expect(SnRunUsage.fromJson(const <String, dynamic>{}), isNull);
      expect(SnRunUsage.fromJson({'rounds': 0}), isNull);
      expect(SnRunUsage.fromJson(null), isNull);
      expect(SnRunUsage.fromJson('nonsense'), isNull);
    });
  });

  test('SnConversationUsage reads the account total', () {
    final usage = SnConversationUsage.fromJson({
      'runs': 12,
      'input_tokens': 48210,
      'output_tokens': 9310,
      'total_tokens': 57520,
      'peak_context_used_tokens': 7204,
      'context_window_tokens': 128000,
    });

    expect(usage.runs, 12);
    expect(usage.totalTokens, 57520);
    expect(usage.peakContextUsedTokens, 7204);
    expect(usage.contextWindowTokens, 128000);
  });

  group('run.completed parsing', () {
    test('carries the usage the finished run reported', () async {
      final events = await parsePersonalityRunEvents(
        _bytes([
          'event: message.completed\ndata: {"content":"Paris."}\n\n',
          'event: run.completed\n'
              'data: {"run_id":"r1","message_id":"m1","usage":{"input_tokens":40,'
              '"output_tokens":6,"total_tokens":46,"rounds":1,'
              '"context":{"used_tokens":40,"window_tokens":32768,"used_ratio":0.001221}}}\n\n',
        ]),
      ).toList();

      expect(events, hasLength(2));
      expect((events[0] as PersonalityRunCompleted).content, 'Paris.');
      final reported = events[1] as PersonalityUsageReported;
      expect(reported.usage.totalTokens, 46);
      expect(reported.usage.contextWindowTokens, 32768);
    });

    test('drops a run.completed that reported no tokens', () async {
      final events = await parsePersonalityRunEvents(
        _bytes(['event: run.completed\ndata: {"usage":{}}\n\n']),
      ).toList();
      expect(events, isEmpty);
    });
  });

  test('attaches a turn\'s usage to its reply and refreshes the total', () async {
    const turnUsage = SnRunUsage(
      inputTokens: 40,
      outputTokens: 6,
      totalTokens: 46,
      rounds: 1,
      contextUsedTokens: 40,
      contextWindowTokens: 32768,
      contextUsedRatio: 0.001221,
    );
    const total = SnConversationUsage(
      runs: 1,
      inputTokens: 40,
      outputTokens: 6,
      totalTokens: 46,
      peakContextUsedTokens: 40,
      contextWindowTokens: 32768,
    );
    final api = _UsageApi(usage: turnUsage, reportedUsage: total);
    final (container, controller) = await _launch(api);

    await controller.send('capital of France?');

    final chat = container.read(insightChatControllerProvider);
    final assistant = chat.bubbles.lastWhere(
      (b) => b.kind == InsightBubbleKind.assistant,
    );
    expect(assistant.usage, isNotNull);
    expect(assistant.usage!.totalTokens, 46);
    expect(assistant.usage!.contextWindowTokens, 32768);

    // The total is read from the server, not accumulated locally, so every
    // client shows the same number.
    expect(api.usageRequests, greaterThan(0));
    expect(api.usageConversationId, 'conv-usage');
    expect(chat.conversationUsage, isNotNull);
    expect(chat.conversationUsage!.totalTokens, 46);
    expect(chat.conversationUsage!.runs, 1);
  });

  test('a run that reports nothing leaves the reply without a footer', () async {
    final api = _UsageApi();
    final (container, controller) = await _launch(api);

    await controller.send('hello');

    final chat = container.read(insightChatControllerProvider);
    final assistant = chat.bubbles.lastWhere(
      (b) => b.kind == InsightBubbleKind.assistant,
    );
    expect(assistant.usage, isNull);
  });

  test('parses TTFT, duration, cache hit, and reasoning tokens', () {
    final usage = SnRunUsage.fromJson({
      'input_tokens': 2000,
      'cached_input_tokens': 1500,
      'cache_write_tokens': 100,
      'cache_hit_percent': 75.0,
      'output_tokens': 400,
      'reasoning_tokens': 150,
      'total_tokens': 2400,
      'rounds': 2,
      'ttft_ms': 420,
      'duration_ms': 2850,
    });

    expect(usage, isNotNull);
    expect(usage!.cachedInputTokens, 1500);
    expect(usage.cacheWriteTokens, 100);
    expect(usage.effectiveCacheHitPercent, 75.0);
    expect(usage.reasoningTokens, 150);
    expect(usage.ttftMs, 420);
    expect(usage.durationMs, 2850);

    final msg = SnPersonalityMessage.fromJson({
      'role': 'assistant',
      'content': 'Done.',
      'run_id': 'run_123',
      'metadata': {
        'ttft_ms': 310,
        'duration_ms': 1200,
        'cache_hit_percent': 60.0,
        'usage': {
          'input_tokens': 1000,
          'cached_input_tokens': 600,
          'output_tokens': 200,
          'total_tokens': 1200,
        },
      },
    });
    expect(msg.runId, 'run_123');
    expect(msg.usage, isNotNull);
    expect(msg.usage!.ttftMs, 310);
    expect(msg.usage!.effectiveCacheHitPercent, 60.0);
  });

  test('hydrates billed Golds cost onto assistant bubble after run', () async {
    const turnUsage = SnRunUsage(
      inputTokens: 1000,
      cachedInputTokens: 700,
      cacheHitPercent: 70.0,
      outputTokens: 200,
      totalTokens: 1200,
      rounds: 1,
      ttftMs: 350,
    );
    final api = _UsageApi(
      usage: turnUsage,
      runId: 'run_gold_1',
      runCost: const SnRunCost(
        runId: 'run_gold_1',
        amount: '0.42000000',
        currency: 'golds',
      ),
    );
    final (container, controller) = await _launch(api);
    final sub = container.listen(insightChatControllerProvider, (_, _) {});
    addTearDown(sub.close);

    await controller.send('hi');
    await Future<void>.delayed(Duration.zero);

    final chat = container.read(insightChatControllerProvider);
    final assistant = chat.bubbles.lastWhere(
      (b) => b.kind == InsightBubbleKind.assistant,
    );
    expect(assistant.runId, 'run_gold_1');
    expect(assistant.usage?.hasCost, isTrue);
    expect(assistant.usage?.costAmount, '0.42000000');
    expect(assistant.usage?.costCurrency, 'golds');
  });

  test('parses detailed context breakdown, shake, and compact results', () {
    final ctx = SnConversationContext.fromJson({
      'thread_id': 't1',
      'model': 'anthropic/claude-sonnet-4',
      'context_window_tokens': 200000,
      'history_token_budget': 160000,
      'max_history_messages': 40,
      'available_tokens': 150000,
      'estimated_usage_ratio': 0.25,
      'last_run_prompt_tokens': 48000,
      'last_run_cached_tokens': 36000,
      'breakdown': {
        'system_prompt': 1200,
        'overlays': 300,
        'tools': 4500,
        'summary': 500,
        'messages': 43500,
        'reserve': 8000,
        'total_estimated': 50000,
        'system_sections': [
          {'key': 'identity', 'label': 'Identity', 'tokens': 1200, 'bytes': 4800},
        ],
        'skills': [
          {
            'name': 'core',
            'source': 'core',
            'tool_count': 1,
            'tokens': 4500,
            'bytes': 18000,
            'tools': [
              {'name': 'web_search', 'tokens': 4500, 'bytes': 18000, 'param_count': 2},
            ],
          },
        ],
        'history': {
          'total_messages': 10,
          'compacted_count': 4,
          'omitted_count': 0,
          'user': {'count': 4, 'tokens': 2000, 'bytes': 8000},
          'assistant': {'count': 4, 'tokens': 6500, 'bytes': 26000},
          'tool_results': {'count': 2, 'tokens': 35000, 'bytes': 140000},
          'tool_results_by_name': [
            {'tool_name': 'web_search', 'count': 2, 'tokens': 35000, 'bytes': 140000},
          ],
        },
      },
    });

    expect(ctx.availableTokens, 150000);
    expect(ctx.estimatedUsageRatio, 0.25);
    expect(ctx.lastRunPromptTokens, 48000);
    expect(ctx.lastRunCachedTokens, 36000);
    expect(ctx.breakdown.systemSections, hasLength(1));
    expect(ctx.breakdown.skills, hasLength(1));
    expect(ctx.breakdown.skills.first.tools.first.name, 'web_search');
    expect(ctx.breakdown.history.toolResultsByName.first.toolName, 'web_search');

    final shake = SnShakeConversationResult.fromJson({
      'thread_id': 't1',
      'shaken_messages': 3,
      'shaken_tool_results': 2,
      'shaken_reasoning': 1,
      'tokens_before': 50000,
      'tokens_after': 18000,
      'estimated_tokens_saved': 32000,
    });
    expect(shake.shakenMessages, 3);
    expect(shake.estimatedTokensSaved, 32000);

    final compact = SnCompactConversationResult.fromJson({
      'compacted_messages': 6,
      'previous_summary_seq': 0,
      'tokens_before': 18000,
      'tokens_after': 6000,
      'estimated_tokens_saved': 12000,
    });
    expect(compact.compactedMessages, 6);
    expect(compact.estimatedTokensSaved, 12000);

    final fork = SnForkConversationResult.fromJson({
      'id': 'thread-fork-1',
      'agent_id': 'a1',
      'title': 'Plan (Fork)',
      'source_thread_id': 't1',
      'copied_messages': 4,
      'forked_at_sequence': 4,
      'copied_summary': true,
    });
    expect(fork.id, 'thread-fork-1');
    expect(fork.sourceThreadId, 't1');
    expect(fork.copiedMessages, 4);
    expect(fork.copiedSummary, isTrue);
  });
}
