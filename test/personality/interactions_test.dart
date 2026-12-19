import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:persynth/personality/insight_chat_controller.dart';
import 'package:persynth/personality/local_tool.dart';
import 'package:persynth/personality/model_settings.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/screens/inbox_sheet.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/ask_user_form.dart';

import '../localization_harness.dart';

Stream<List<int>> _bytes(List<String> chunks) =>
    Stream.fromIterable(chunks.map(utf8.encode));

/// Answers canned JSON for API method tests while recording every request.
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
    if (response == null) {
      return ResponseBody.fromString('', 204);
    }
    return ResponseBody.fromString(
      jsonEncode(response),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

PersonalityApi _apiWith(_RecordingAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'http://personality.test'));
  dio.httpClientAdapter = adapter;
  return PersonalityApi(dio);
}

class _DurableApi extends PersonalityApi {
  _DurableApi() : super(Dio());

  final StreamController<PersonalityRunEvent> events = StreamController();
  List<SnAskUserAnswer> lastAnswers = const [];
  String? lastAnswerJob;
  bool? lastApproval;
  String? lastApprovalJob;
  String? lastModel;
  final List<(String, String)> cancelled = [];

  @override
  Future<SnPersonalityConversation> resolveMainConversation(
    String agentId,
  ) async => const SnPersonalityConversation(
    id: 'main-1',
    agentId: 'a1',
    title: 'Main',
    kind: 'main',
  );

  @override
  Future<List<SnPersonalityMessage>> listMessages(
    String conversationId, {
    int take = 200,
    int offset = 0,
  }) async => const [];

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
  }) {
    lastModel = model;
    return events.stream;
  }

  @override
  Future<void> answerRunJob({
    required String conversationId,
    required String runId,
    required String jobId,
    required List<SnAskUserAnswer> answers,
  }) async {
    lastAnswerJob = jobId;
    lastAnswers = answers;
  }

  @override
  Future<void> decideRunJob({
    required String conversationId,
    required String runId,
    required String jobId,
    required bool approved,
    String reason = '',
  }) async {
    lastApprovalJob = jobId;
    lastApproval = approved;
  }

  @override
  Future<void> cancelRun(String conversationId, String runId) async {
    cancelled.add((conversationId, runId));
  }
}

class _InboxApi extends PersonalityApi {
  _InboxApi() : super(Dio());

  int inboxCalls = 0;
  String? answeredJob;
  List<SnAskUserAnswer> answers = const [];

  @override
  Future<SnAgentInbox> listAgentInbox({String? agentId}) async {
    inboxCalls++;
    if (inboxCalls > 1) return const SnAgentInbox();
    return SnAgentInbox(
      counts: const SnInboxCounts(questions: 1),
      items: [
        SnInboxItem(
          id: 'job:j1',
          kind: 'question',
          status: 'open',
          agentId: 'a1',
          threadId: 'c1',
          runId: 'r1',
          jobId: 'j1',
          request: const {
            'kind': 'question',
            'questions': [
              {
                'id': 'q1',
                'question': 'Which option?',
                'options': [
                  {'label': 'Alpha'},
                  {'label': 'Beta'},
                ],
              },
            ],
          },
        ),
      ],
    );
  }

  @override
  Future<void> answerRunJob({
    required String conversationId,
    required String runId,
    required String jobId,
    required List<SnAskUserAnswer> answers,
  }) async {
    answeredJob = jobId;
    this.answers = answers;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalization);

  group('durable run events', () {
    test('parses cursor ids and new event types', () async {
      final records = await parsePersonalityRunEventRecords(
        _bytes([
          'id: 10\n'
              'event: run.awaiting_input\n'
              'data: {"run_id":"r1","job_id":"j1","kind":"question","request":{"kind":"question","questions":[{"id":"q1","question":"Which?","options":[{"label":"A"}],"allow_free_text":true}]}}\n\n',
          'id: 11\n'
              'event: tool_call.approval_required\n'
              'data: {"run_id":"r1","job_id":"j2","id":"call1","name":"shell_exec","arguments":"{\\"command\\":\\"ls\\"}","reason":"policy"}\n\n',
          'id: 12\n'
              'event: tool_call.output\n'
              'data: {"run_id":"r1","job_id":"j2","stream":"stdout","delta":"ok\\n"}\n\n',
          'id: 13\n'
              'event: tool_call.completed\n'
              'data: {"run_id":"r1","job_id":"j2","id":"call1","name":"shell_exec","arguments":"{}","result":{"ok":true}}\n\n',
          'id: 14\nevent: run.canceled\ndata: {"run_id":"r1"}\n\n',
        ]),
      ).toList();

      expect(records.map((record) => record.id).toList(), [10, 11, 12, 13, 14]);

      final asking = records[0].event as PersonalityRunAwaitingInput;
      expect(asking.jobId, 'j1');
      expect(asking.kind, 'question');
      final questions = parseSnAskUserQuestions(asking.request);
      expect(questions.single.id, 'q1');
      expect(questions.single.allowFreeText, isTrue);
      expect(questions.single.options.single.label, 'A');

      final approval = records[1].event as PersonalityToolApprovalRequired;
      expect(approval.jobId, 'j2');
      expect(approval.name, 'shell_exec');
      expect(approval.arguments, {'command': 'ls'});
      expect(approval.reason, 'policy');

      final output = records[2].event as PersonalityToolOutput;
      expect(output.stream, 'stdout');
      expect(output.delta, 'ok\n');

      final completed = records[3].event as PersonalityToolCallCompleted;
      expect(completed.jobId, 'j2');
      expect(completed.result, '{"ok":true}');

      expect((records[4].event as PersonalityRunCanceled).runId, 'r1');
    });
  });

  test('async run submits, tails events, and resumes from Last-Event-ID', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final postedBodies = <Map<String, dynamic>>[];
    final eventRequests = <HttpRequest>[];
    var eventCalls = 0;

    server.listen((request) async {
      final path = request.uri.path;
      if (request.method == 'POST' &&
          path == '/personality/conversations/c1/runs') {
        final raw = await utf8.decoder.bind(request).join();
        postedBodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
        request.response
          ..statusCode = 202
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'thread': {'id': 'c1', 'agent_id': 'a1', 'kind': 'thread'},
              'run': {
                'id': 'r1',
                'thread_id': 'c1',
                'agent_id': 'a1',
                'status': 'queued',
                'model': 'p/m',
              },
            }),
          );
        await request.response.close();
        return;
      }
      if (request.method == 'GET' &&
          path == '/personality/conversations/c1/runs/r1/events') {
        eventCalls++;
        eventRequests.add(request);
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        if (eventCalls == 1) {
          request.response.write(
            'id: 1\nevent: run.queued\ndata: {"run_id":"r1"}\n\n'
            'id: 2\nevent: message.delta\ndata: {"delta":"Hel"}\n\n',
          );
          await request.response.close();
          return;
        }
        request.response.write(
          'id: 3\nevent: message.delta\ndata: {"delta":"lo"}\n\n'
          'id: 4\nevent: message.completed\ndata: {"content":"Hello","message_id":"m1"}\n\n'
          'id: 5\nevent: run.completed\ndata: {"run_id":"r1","usage":{"input_tokens":3,"output_tokens":2,"total_tokens":5}}\n\n',
        );
        await request.response.close();
        return;
      }
      if (request.method == 'GET' &&
          path == '/personality/conversations/c1/runs/r1') {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'id': 'r1',
              'thread_id': 'c1',
              'agent_id': 'a1',
              'status': 'running',
            }),
          );
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    final api = PersonalityApi(
      Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}')),
    );
    final events = await api
        .runConversation(
          conversationId: 'c1',
          message: 'hi',
          model: 'provider/model',
        )
        .toList();

    expect(postedBodies.single['stream'], isFalse);
    expect(postedBodies.single['model'], 'provider/model');
    expect(events.first, isA<PersonalityRunStarted>());
    expect((events.first as PersonalityRunStarted).runId, 'r1');
    expect(
      [
        for (final event in events.whereType<PersonalityMessageDelta>())
          event.delta,
      ],
      ['Hel', 'lo'],
    );
    expect(
      (events.whereType<PersonalityRunCompleted>().single).content,
      'Hello',
    );
    expect(
      events.whereType<PersonalityUsageReported>().single.usage.totalTokens,
      5,
    );

    expect(eventCalls, 2);
    expect(eventRequests.last.uri.queryParameters['after'], '2');
    expect(eventRequests.last.headers.value('last-event-id'), '2');
  });

  test(
    'durable action, inbox, notification, agent, and node API methods',
    () async {
      final adapter = _RecordingAdapter((options) {
        final path = options.path;
        if (path == '/personality/agents/inbox') {
          return {
            'counts': {'questions': 1, 'approvals': 2, 'notifications': 3},
            'items': [
              {
                'id': 'job:j1',
                'kind': 'question',
                'thread_id': 'c1',
                'run_id': 'r1',
                'job_id': 'j1',
                'request': {
                  'kind': 'question',
                  'questions': [
                    {'id': 'q1', 'question': 'Pick one'},
                  ],
                },
              },
            ],
            'agents': [
              {
                'agent_id': 'a1',
                'main_conversation_id': 'main-1',
                'pending_count': 1,
                'unread_count': 3,
              },
            ],
          };
        }
        if (path == '/personality/conversations') {
          return {
            'id': 'main-1',
            'agent_id': 'a1',
            'title': 'Main',
            'kind': 'main',
            'model': 'p/m',
          };
        }
        if (path == '/personality/notifications/preference') {
          return {'enabled': false, 'min_priority': 'urgent'};
        }
        if (path == '/personality/agent-nodes') {
          return [
            {
              'id': 'nd_1',
              'account_id': 'acct',
              'name': 'build-box',
              'platform': {'os': 'linux', 'arch': 'amd64'},
              'capabilities': ['shell', 'fs'],
              'max_concurrency': 2,
              'runtime': 'host',
              'connected': true,
            },
          ];
        }
        if (path == '/personality/compute/preference') {
          return {'preferred_node_id': 'nd_1'};
        }
        if (path == '/personality/agents') {
          return {
            'id': 'usr_1',
            'name': 'Researcher',
            'description': 'desc',
            'default_model': 'p/m',
            'abilities': ['memory'],
            'enabled': true,
            'source': 'user',
            'owner_account_id': 'acct',
          };
        }
        if (path == '/personality/agents/usr_1') {
          return {
            'id': 'usr_1',
            'name': 'Renamed',
            'default_model': 'p/m',
            'abilities': [],
            'enabled': false,
            'source': 'user',
            'owner_account_id': 'acct',
          };
        }
        if (path == '/personality/notifications/nt_1/read') {
          return {
            'id': 'nt_1',
            'title': 'Hi',
            'body': 'There',
            'status': 'read',
          };
        }
        if (path == '/personality/conversations/c1/context') {
          return {
            'thread_id': 'c1',
            'model': 'p/m',
            'context_window_tokens': 128000,
            'history_token_budget': 96000,
            'max_history_messages': 24,
            'summary': 'Earlier summary',
            'summary_seq': 4,
            'pending_jobs': 1,
            'breakdown': {
              'system_prompt': 100,
              'summary': 50,
              'messages': 200,
              'tool_results': 30,
              'total_estimated': 350,
            },
          };
        }
        return null;
      });
      final api = _apiWith(adapter);

      final inbox = await api.listAgentInbox();
      expect(inbox.counts.total, 6);
      expect(
        inbox.mainConversationId,
        '',
      ); // account-wide inbox does not resolve one
      expect(inbox.agents.single.mainConversationId, 'main-1');
      expect(inbox.items.single.questions.single.question, 'Pick one');

      final main = await api.resolveMainConversation('a1');
      expect(main.id, 'main-1');
      expect(main.isMain, isTrue);
      expect(main.model, 'p/m');
      final createMain = adapter.requests.last;
      expect(createMain.method, 'POST');
      expect(createMain.path, '/personality/conversations');
      expect(createMain.data, {'agent_id': 'a1', 'kind': 'main', 'title': ''});

      await api.answerRunJob(
        conversationId: 'c1',
        runId: 'r1',
        jobId: 'j1',
        answers: const [
          SnAskUserAnswer(id: 'q1', selected: ['A'], text: ' note '),
        ],
      );
      final answerRequest = adapter.requests.last;
      expect(
        answerRequest.path,
        '/personality/conversations/c1/runs/r1/jobs/j1/answer',
      );
      expect(answerRequest.data, {
        'answers': [
          {
            'id': 'q1',
            'selected': ['A'],
            'text': 'note',
          },
        ],
      });

      await api.decideRunJob(
        conversationId: 'c1',
        runId: 'r1',
        jobId: 'j2',
        approved: true,
        reason: 'looks fine',
      );
      expect(
        adapter.requests.last.path,
        '/personality/conversations/c1/runs/r1/jobs/j2/decision',
      );
      expect(adapter.requests.last.data, {
        'approved': true,
        'reason': 'looks fine',
      });

      await api.cancelRun('c1', 'r1');
      expect(
        adapter.requests.last.path,
        '/personality/conversations/c1/runs/r1/cancel',
      );
      expect(adapter.requests.last.method, 'POST');

      final preference = await api.notificationPreference();
      expect(preference.enabled, isFalse);
      expect(preference.minPriority, 'urgent');
      await api.setNotificationPreference(
        enabled: true,
        minPriority: 'attention',
      );
      expect(adapter.requests.last.method, 'PUT');
      expect(
        adapter.requests.last.path,
        '/personality/notifications/preference',
      );
      expect(adapter.requests.last.data, {
        'enabled': true,
        'min_priority': 'attention',
      });

      final note = await api.markNotificationRead('nt_1');
      expect(note.isRead, isTrue);
      expect(
        adapter.requests.last.path,
        '/personality/notifications/nt_1/read',
      );

      final created = await api.createAgent(
        name: 'Researcher',
        description: 'desc',
        defaultModel: 'p/m',
        abilities: const ['memory'],
      );
      expect(created.id, 'usr_1');
      expect(created.isUserOwned, isTrue);
      expect(created.resolvedDefaultModel, 'p/m');
      final createAgentRequest = adapter.requests.last;
      expect(createAgentRequest.method, 'POST');
      expect(createAgentRequest.path, '/personality/agents');
      expect(createAgentRequest.data['default_model'], 'p/m');

      final updated = await api.updateAgent('usr_1', {
        'name': 'Renamed',
        'default_model': null,
        'enabled': false,
      });
      expect(updated.name, 'Renamed');
      expect(updated.enabled, isFalse);
      expect(adapter.requests.last.method, 'PATCH');
      expect(adapter.requests.last.path, '/personality/agents/usr_1');

      await api.deleteAgent('usr_1');
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.path, '/personality/agents/usr_1');

      final nodes = await api.listComputeNodes();
      expect(nodes.single.name, 'build-box');
      expect(nodes.single.os, 'linux');
      expect(nodes.single.capabilities, ['shell', 'fs']);
      expect(nodes.single.connected, isTrue);

      await api.approveComputePairing('abcd1234');
      expect(
        adapter.requests.last.path,
        '/personality/agent-nodes/pairing/approve',
      );
      expect(adapter.requests.last.data, {'user_code': 'ABCD1234'});

      final computePreference = await api.computePreference();
      expect(computePreference.preferredNodeId, 'nd_1');
      await api.setComputePreference(null);
      expect(adapter.requests.last.method, 'PUT');
      expect(adapter.requests.last.path, '/personality/compute/preference');
      expect(adapter.requests.last.data, {'preferred_node_id': null});

      final context = await api.conversationContext('c1');
      expect(context.model, 'p/m');
      expect(context.contextWindowTokens, 128000);
      expect(context.summarySeq, 4);
      expect(context.pendingJobs, 1);
      expect(context.breakdown.totalEstimated, 350);

      await api.compactConversation('c1');
      expect(adapter.requests.last.method, 'POST');
      expect(
        adapter.requests.last.path,
        '/personality/conversations/c1/compact',
      );
    },
  );

  test('conversation stays open across ask_user and approval jobs', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _DurableApi();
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
    await container.read(modelSettingProvider.notifier).set('p/m');

    final sending = controller.send('help me');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(api.lastModel, 'p/m');
    api.events.add(const PersonalityRunStarted('r1'));
    api.events.add(
      const PersonalityRunAwaitingInput(
        runId: 'r1',
        jobId: 'j1',
        kind: 'question',
        request: {
          'kind': 'question',
          'questions': [
            {
              'id': 'q1',
              'question': 'Pick one',
              'options': [
                {'label': 'A'},
              ],
            },
          ],
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    final asking = container.read(insightChatControllerProvider);
    expect(asking.pendingQuestion?.jobId, 'j1');
    expect(asking.pendingQuestion?.questions.single.question, 'Pick one');

    await controller.answerPendingQuestion(const [
      SnAskUserAnswer(id: 'q1', selected: ['A']),
    ]);
    expect(api.lastAnswerJob, 'j1');
    expect(api.lastAnswers.single.selected, ['A']);
    expect(
      container.read(insightChatControllerProvider).pendingQuestion,
      isNull,
    );

    api.events.add(
      const PersonalityToolApprovalRequired(
        runId: 'r1',
        jobId: 'j2',
        id: 'call-1',
        name: 'shell_exec',
        arguments: {'command': 'ls'},
        reason: 'policy',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      container.read(insightChatControllerProvider).pendingApproval?.jobId,
      'j2',
    );
    await controller.decidePendingApproval(true);
    expect(api.lastApprovalJob, 'j2');
    expect(api.lastApproval, isTrue);
    expect(
      container.read(insightChatControllerProvider).pendingApproval,
      isNull,
    );

    api.events.add(const PersonalityMessageDelta('Done'));
    api.events.add(const PersonalityRunCompleted('Done'));
    await api.events.close();
    await sending;

    final state = container.read(insightChatControllerProvider);
    expect(state.busy, isFalse);
    expect(state.bubbles.last.kind, InsightBubbleKind.assistant);
    expect(state.bubbles.last.text, 'Done');
  });

  test('main conversation shortcut opens the resolved thread', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _DurableApi();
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
    addTearDown(container.dispose);
    container.listen(insightChatControllerProvider, (_, _) {});
    final controller = container.read(insightChatControllerProvider.notifier);

    await controller.openMainConversation('a1');
    final state = container.read(insightChatControllerProvider);
    expect(state.conversationId, 'main-1');
    expect(state.agentId, 'a1');
  });

  test('stop requests durable cancellation once the run is accepted', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _DurableApi();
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
    addTearDown(container.dispose);
    container.listen(insightChatControllerProvider, (_, _) {});
    final controller = container.read(insightChatControllerProvider.notifier);
    controller.selectAgent('a1');

    final sending = controller.send('long task');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    api.events.add(const PersonalityRunStarted('r9'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    controller.stop();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(api.cancelled, [('c1', 'r9')]);

    await api.events.close();
    await sending;
  });

  testWidgets('AskUserForm and InboxSheet answer a durable question', (
    tester,
  ) async {
    List<SnAskUserAnswer>? submitted;
    await tester.pumpWidget(
      localizedApp(
        (context) => MaterialApp(
          theme: buildPersynthTheme(Brightness.light),
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          home: Scaffold(
            body: AskUserForm(
              questions: const [
                SnAskUserQuestion(
                  id: 'q1',
                  question: 'Pick an option',
                  options: [SnAskUserOption(label: 'Alpha')],
                ),
                SnAskUserQuestion(
                  id: 'q2',
                  question: 'Add details',
                  allowFreeText: true,
                ),
              ],
              onSubmit: (answers) async => submitted = answers,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Send answer'));
    await tester.pumpAndSettle();
    expect(submitted, isNull);
    expect(find.text('Answer every question before sending.'), findsOneWidget);

    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'extra text');
    await tester.tap(find.text('Send answer'));
    await tester.pumpAndSettle();

    expect(submitted, hasLength(2));
    expect(submitted![0].id, 'q1');
    expect(submitted![0].selected, ['Alpha']);
    expect(submitted![1].id, 'q2');
    expect(submitted![1].selected, isEmpty);
    expect(submitted![1].text, 'extra text');

    final api = _InboxApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          personalityApiProvider.overrideWithValue(api),
          personalityAgentsProvider.overrideWith(
            (ref) async => const [
              SnPersonalityAgent(id: 'a1', name: 'Michan', enabled: true),
            ],
          ),
        ],
        child: localizedApp(
          (context) => MaterialApp(
            theme: buildPersynthTheme(Brightness.light),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const Scaffold(body: InboxSheet()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Which option?'), findsOneWidget);
    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send answer'));
    await tester.pumpAndSettle();

    expect(api.answeredJob, 'j1');
    expect(api.answers.single.id, 'q1');
    expect(api.answers.single.selected, ['Alpha']);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
