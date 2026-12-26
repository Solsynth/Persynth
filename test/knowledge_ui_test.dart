import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/personality_service.dart';
import 'package:persynth/screens/agent_editor_sheet.dart';
import 'package:persynth/screens/ai_console_tabs.dart'
    show SnPersonalityModel, personalityModelsProvider;
import 'package:persynth/screens/knowledge_tab.dart';
import 'package:persynth/theme/app_theme.dart';

import 'localization_harness.dart';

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

class _FakeKnowledgeApi extends PersonalityApi {
  _FakeKnowledgeApi() : super(Dio());

  final List<SnKnowledgeBase> bases = [
    const SnKnowledgeBase(
      id: 'kb1',
      name: 'Suki',
      description: 'Product docs.',
      embeddingModel: 'openai/embed',
    ),
  ];
  final Map<String, List<SnKnowledgeSource>> sources = {
    'kb1': [
      const SnKnowledgeSource(
        id: 'src1',
        kbId: 'kb1',
        title: 'Guide',
        sourceType: 'markdown',
        origin: 'vitepress',
        sourceUrl: 'https://kb.solsynth.dev/en/guide',
        currentVersionId: 'v2',
        status: 'ready',
        version: 2,
      ),
    ],
  };
  final Map<String, List<SnKnowledgeSourceVersion>> versions = {
    'src1': [
      const SnKnowledgeSourceVersion(
        id: 'v1',
        sourceId: 'src1',
        version: 1,
        status: 'superseded',
      ),
      const SnKnowledgeSourceVersion(
        id: 'v2',
        sourceId: 'src1',
        version: 2,
        status: 'ready',
        fileName: 'guide.md',
      ),
    ],
  };

  String? lastCreateName;
  String? lastCreateDescription;
  String? lastCreateEmbedding;
  String? lastSearchQuery;
  String? lastSourceDriveFileId;
  String? lastSyncUrl;
  SnKnowledgeSyncConfig? lastSavedSyncConfig;
  bool syncConfigDeleted = false;
  bool? lastUpdatePublic;
  Map<String, dynamic>? lastAgentPatch;
  int _sequence = 0;

  @override
  Future<SnPersonalityAgent> updateAgent(
    String id,
    Map<String, dynamic> patch,
  ) async {
    lastAgentPatch = patch;
    return SnPersonalityAgent(
      id: id,
      name: patch['name']?.toString() ?? 'Reader',
      enabled: true,
      defaultSkills: [
        for (final item in (patch['default_skills'] as List? ?? const []))
          item.toString(),
      ],
      alwaysSkills: [
        for (final item in (patch['always_skills'] as List? ?? const []))
          item.toString(),
      ],
      defaultKnowledgeBases: [
        for (final item
            in (patch['default_knowledge_bases'] as List? ?? const []))
          item.toString(),
      ],
      alwaysKnowledgeBases: [
        for (final item
            in (patch['always_knowledge_bases'] as List? ?? const []))
          item.toString(),
      ],
    );
  }

  @override
  Future<List<SnKnowledgeBase>> listKnowledgeBases() async => List.of(bases);

  @override
  Future<SnKnowledgeBase> createKnowledgeBase({
    required String name,
    String description = '',
    String embeddingModel = '',
    bool? isPublic,
  }) async {
    lastCreateName = name;
    lastCreateDescription = description;
    lastCreateEmbedding = embeddingModel;
    final created = SnKnowledgeBase(
      id: 'kb-new',
      name: name,
      description: description,
      embeddingModel: embeddingModel,
      isPublic: isPublic ?? false,
    );
    bases.insert(0, created);
    sources[created.id] = [];
    return created;
  }

  @override
  Future<SnKnowledgeBase> updateKnowledgeBase(
    String id, {
    required String name,
    String description = '',
    bool? isPublic,
  }) async {
    lastUpdatePublic = isPublic;
    final index = bases.indexWhere((base) => base.id == id);
    final existing = index >= 0 ? bases[index] : null;
    final updated = SnKnowledgeBase(
      id: id,
      name: name,
      description: description,
      embeddingModel: existing?.embeddingModel ?? '',
      isPublic: isPublic ?? existing?.isPublic ?? false,
      syncConfig: existing?.syncConfig,
      lastSyncedAt: existing?.lastSyncedAt,
      nextSyncAt: existing?.nextSyncAt,
      lastSyncError: existing?.lastSyncError ?? '',
    );
    if (index >= 0) bases[index] = updated;
    return updated;
  }

  @override
  Future<SnKnowledgeBase> saveKnowledgeSyncConfig(
    String kbId,
    SnKnowledgeSyncConfig config,
  ) async {
    lastSavedSyncConfig = config;
    final index = bases.indexWhere((base) => base.id == kbId);
    if (index < 0) {
      throw const PersonalityException('Knowledge base not found.');
    }
    final existing = bases[index];
    final updated = SnKnowledgeBase(
      id: existing.id,
      name: existing.name,
      description: existing.description,
      embeddingModel: existing.embeddingModel,
      isPublic: existing.isPublic,
      syncConfig: config,
      lastSyncedAt: existing.lastSyncedAt,
      nextSyncAt: config.enabled
          ? DateTime.now().add(const Duration(minutes: 5))
          : null,
      lastSyncError: '',
    );
    bases[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteKnowledgeSyncConfig(String kbId) async {
    syncConfigDeleted = true;
    final index = bases.indexWhere((base) => base.id == kbId);
    if (index < 0) return;
    final existing = bases[index];
    bases[index] = SnKnowledgeBase(
      id: existing.id,
      name: existing.name,
      description: existing.description,
      embeddingModel: existing.embeddingModel,
      isPublic: existing.isPublic,
    );
  }

  @override
  Future<void> deleteKnowledgeBase(String id) async {
    bases.removeWhere((base) => base.id == id);
    sources.remove(id);
  }

  @override
  Future<List<SnKnowledgeSource>> listKnowledgeSources(String kbId) async =>
      List.of(sources[kbId] ?? const []);

  @override
  Future<SnKnowledgeSourceDetail> createKnowledgeSource(
    String kbId, {
    required String driveFileId,
    String title = '',
    String sourceType = '',
  }) async {
    lastSourceDriveFileId = driveFileId;
    _sequence++;
    final source = SnKnowledgeSource(
      id: 'src-new-$_sequence',
      kbId: kbId,
      title: title.isEmpty ? 'Notes' : title,
      sourceType: sourceType.isEmpty ? 'markdown' : sourceType,
      status: 'queued',
      version: 1,
    );
    final version = SnKnowledgeSourceVersion(
      id: 'v-new-$_sequence',
      sourceId: source.id,
      version: 1,
      driveFileId: driveFileId,
      status: 'queued',
    );
    sources.putIfAbsent(kbId, () => []).add(source);
    versions[source.id] = [version];
    return SnKnowledgeSourceDetail(source: source, versions: [version]);
  }

  @override
  Future<SnKnowledgeSourceDetail> getKnowledgeSource(
    String kbId,
    String sourceId,
  ) async {
    SnKnowledgeSource? source;
    for (final entry in sources[kbId] ?? const <SnKnowledgeSource>[]) {
      if (entry.id == sourceId) {
        source = entry;
        break;
      }
    }
    if (source == null) {
      throw const PersonalityException('Source not found.');
    }
    return SnKnowledgeSourceDetail(
      source: source,
      versions: versions[sourceId] ?? const [],
    );
  }

  @override
  Future<SnKnowledgeSourceVersion> createKnowledgeSourceVersion(
    String kbId,
    String sourceId, {
    required String driveFileId,
    String title = '',
    String sourceType = '',
  }) async {
    final existing = versions[sourceId] ?? const [];
    final next = existing.isEmpty
        ? 1
        : existing
                  .map((entry) => entry.version)
                  .reduce((a, b) => a > b ? a : b) +
              1;
    final version = SnKnowledgeSourceVersion(
      id: 'v-$sourceId-$next',
      sourceId: sourceId,
      version: next,
      driveFileId: driveFileId,
      status: 'queued',
    );
    versions.putIfAbsent(sourceId, () => []).add(version);
    return version;
  }

  @override
  Future<void> deleteKnowledgeSource(String kbId, String sourceId) async {
    sources[kbId]?.removeWhere((source) => source.id == sourceId);
  }

  @override
  Future<SnVitepressSyncReport> syncKnowledgeBaseFromVitePress(
    String kbId, {
    String url = '',
    String path = '',
    String siteUrl = '',
    String pathPrefix = '',
    int? limit,
  }) async {
    lastSyncUrl = url;
    return SnVitepressSyncReport(
      knowledgeBaseId: kbId,
      url: url,
      path: path,
      pathPrefix: pathPrefix,
      discovered: 84,
      processed: 84,
      created: 3,
      updated: 1,
      unchanged: 80,
    );
  }

  @override
  Future<SnKnowledgeSearchResponse> searchKnowledgeBase(
    String kbId, {
    required String query,
    String sourceId = '',
    String modality = '',
    int? limit,
  }) async {
    lastSearchQuery = query;
    return SnKnowledgeSearchResponse(
      knowledgeBaseId: kbId,
      query: query,
      vectorSearch: true,
      results: const [
        SnKnowledgeSearchResult(
          chunkId: 'c1',
          sourceId: 'src1',
          sourceTitle: 'Guide',
          sourceUrl: 'https://kb.solsynth.dev/en/guide',
          headingPath: 'Guide > Tokens',
          modality: 'text',
          excerpt: 'Tokens expire after an hour.',
          score: 0.9,
        ),
      ],
    );
  }
}

class _FakeCoreService extends PersonalityCoreService {
  _FakeCoreService(this.files);

  final List<PersonalityDriveFile> files;

  @override
  Future<List<PersonalityDriveFile>> listDriveFiles({
    String driveBaseUrl = PersonalityCoreService.productionDriveBaseUrl,
    String? query,
    int offset = 0,
    int take = 40,
  }) async {
    final needle = (query ?? '').trim().toLowerCase();
    return [
      for (final file in files)
        if (needle.isEmpty || file.name.toLowerCase().contains(needle)) file,
    ];
  }
}

Widget _app(Widget home) => localizedApp(
  (context) => MaterialApp(
    theme: buildPersynthTheme(Brightness.light),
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

  test('knowledge endpoints and payloads are mirrored by the client', () async {
    final kbJson = {
      'id': 'kb1',
      'account_id': 'acct-1',
      'name': 'Suki',
      'description': 'Product docs.',
      'embedding_model': 'openai/embed',
      'is_public': false,
      'created_at': '2026-12-26T10:00:00Z',
      'updated_at': '2026-12-26T10:05:00Z',
    };
    final sourceJson = {
      'id': 'src1',
      'kb_id': 'kb1',
      'title': 'Guide',
      'source_type': 'markdown',
      'origin': 'vitepress',
      'source_url': 'https://kb.solsynth.dev/en/guide',
      'current_version_id': 'v2',
      'status': 'ready',
      'version': 2,
      'error': '',
    };
    final versionJson = {
      'id': 'v2',
      'source_id': 'src1',
      'version': 2,
      'drive_file_id': '',
      'file_name': 'guide.md',
      'mime_type': 'text/markdown',
      'size': 1200,
      'content_hash': 'abc123',
      'status': 'ready',
      'error': '',
      'ready_at': '2026-12-26T10:06:00Z',
    };
    final detailJson = {
      ...sourceJson,
      'versions': [versionJson],
    };
    final adapter = _RecordingAdapter((options) {
      final key = '${options.method} ${options.path}';
      return switch (key) {
        'GET /persona/knowledge-bases' => [kbJson],
        'POST /persona/knowledge-bases' => kbJson,
        'PATCH /persona/knowledge-bases/kb1' => {...kbJson, 'is_public': true},
        'DELETE /persona/knowledge-bases/kb1' => null,
        'PUT /persona/knowledge-bases/kb1/sync' => {
          ...kbJson,
          'sync_config': {
            'kind': 'vitepress',
            'url': 'https://kb.solsynth.dev',
            'path_prefix': '/en/',
            'limit': 200,
            'interval_seconds': 3600,
            'enabled': true,
          },
          'next_sync_at': '2026-12-26T11:00:00Z',
          'last_synced_at': '2026-12-26T10:30:00Z',
        },
        'DELETE /persona/knowledge-bases/kb1/sync' => null,
        'POST /persona/agents' => {
          'id': 'usr_1',
          'name': 'Reader',
          'abilities': ['knowledge'],
          'default_skills': ['web_fetch'],
          'always_skills': ['memory'],
          'default_knowledge_bases': ['kb1'],
          'always_knowledge_bases': [],
          'enabled': true,
        },
        'GET /persona/knowledge-bases/kb1/sources' => [sourceJson],
        'POST /persona/knowledge-bases/kb1/sources' => detailJson,
        'GET /persona/knowledge-bases/kb1/sources/src1' => detailJson,
        'POST /persona/knowledge-bases/kb1/sources/src1/versions' =>
          versionJson,
        'DELETE /persona/knowledge-bases/kb1/sources/src1' => null,
        'POST /persona/knowledge-bases/kb1/sync/vitepress' => {
          'knowledge_base_id': 'kb1',
          'url': 'https://kb.solsynth.dev',
          'discovered': 84,
          'processed': 84,
          'created': 3,
          'updated': 1,
          'unchanged': 80,
          'failed': [
            {'path': 'en/broken.md', 'error': 'no content'},
          ],
          'limit_reached': true,
        },
        'POST /persona/knowledge-bases/kb1/search' => {
          'knowledge_base_id': 'kb1',
          'query': 'tokens',
          'vector_search': false,
          'warning': 'embedding unavailable',
          'results': [
            {
              'chunk_id': 'c1',
              'source_id': 'src1',
              'source_title': 'Guide',
              'source_url': 'https://kb.solsynth.dev/en/guide',
              'heading_path': 'Guide > Tokens',
              'modality': 'text',
              'excerpt': 'Tokens expire after an hour.',
              'has_image': false,
              'score': 0.42,
            },
          ],
        },
        _ => null,
      };
    });
    final dio = Dio(BaseOptions(baseUrl: 'http://personality.test'));
    dio.httpClientAdapter = adapter;
    final api = PersonalityApi(dio);

    final bases = await api.listKnowledgeBases();
    expect(bases.single.name, 'Suki');
    expect(bases.single.embeddingModel, 'openai/embed');
    expect(bases.single.createdAt, isNotNull);

    final created = await api.createKnowledgeBase(
      name: ' Docs ',
      description: ' Notes ',
      embeddingModel: 'openai/embed',
      isPublic: true,
    );
    expect(created.id, 'kb1');
    expect(adapter.requests.last.data, {
      'name': 'Docs',
      'description': 'Notes',
      'embedding_model': 'openai/embed',
      'is_public': true,
    });

    final updated = await api.updateKnowledgeBase(
      'kb1',
      name: 'Docs 2',
      description: 'New',
      isPublic: true,
    );
    expect(updated.isPublic, isTrue);
    expect(adapter.requests.last.data, {
      'name': 'Docs 2',
      'description': 'New',
      'is_public': true,
    });

    final scheduled = await api.saveKnowledgeSyncConfig(
      'kb1',
      const SnKnowledgeSyncConfig(
        url: 'https://kb.solsynth.dev',
        pathPrefix: '/en/',
        intervalSeconds: 3600,
      ),
    );
    expect(scheduled.syncConfig?.url, 'https://kb.solsynth.dev');
    expect(scheduled.nextSyncAt, isNotNull);
    expect(adapter.requests.last.method, 'PUT');
    expect(adapter.requests.last.path, '/persona/knowledge-bases/kb1/sync');
    expect(adapter.requests.last.data, {
      'kind': 'vitepress',
      'url': 'https://kb.solsynth.dev',
      'path_prefix': '/en/',
      'limit': 200,
      'interval_seconds': 3600,
      'enabled': true,
    });
    await api.deleteKnowledgeSyncConfig('kb1');
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.path, '/persona/knowledge-bases/kb1/sync');

    final agent = await api.createAgent(
      name: 'Reader',
      abilities: const ['knowledge'],
      defaultSkills: const ['web_fetch'],
      alwaysSkills: const ['memory'],
      defaultKnowledgeBases: const ['kb1'],
    );
    expect(agent.defaultSkills, ['web_fetch']);
    expect(agent.alwaysSkills, ['memory']);
    expect(agent.defaultKnowledgeBases, ['kb1']);
    expect(agent.alwaysKnowledgeBases, isEmpty);
    expect(adapter.requests.last.data['default_skills'], ['web_fetch']);
    expect(adapter.requests.last.data['always_skills'], ['memory']);
    expect(adapter.requests.last.data['default_knowledge_bases'], ['kb1']);
    expect(adapter.requests.last.data['always_knowledge_bases'], isEmpty);

    await api.deleteKnowledgeBase('kb1');
    expect(adapter.requests.last.method, 'DELETE');

    final sources = await api.listKnowledgeSources('kb1');
    expect(sources.single.origin, 'vitepress');
    expect(sources.single.sourceUrl, 'https://kb.solsynth.dev/en/guide');
    expect(sources.single.isVitePress, isTrue);

    final detail = await api.createKnowledgeSource(
      'kb1',
      driveFileId: 'drive-1',
      title: 'Guide',
      sourceType: 'markdown',
    );
    expect(detail.source.title, 'Guide');
    expect(detail.versions.single.fileName, 'guide.md');
    expect(adapter.requests.last.data, {
      'drive_file_id': 'drive-1',
      'title': 'Guide',
      'source_type': 'markdown',
    });

    final fetched = await api.getKnowledgeSource('kb1', 'src1');
    expect(fetched.source.currentVersionId, 'v2');
    final version = await api.createKnowledgeSourceVersion(
      'kb1',
      'src1',
      driveFileId: 'drive-2',
    );
    expect(version.version, 2);
    expect(adapter.requests.last.data, {'drive_file_id': 'drive-2'});
    await api.deleteKnowledgeSource('kb1', 'src1');

    final report = await api.syncKnowledgeBaseFromVitePress(
      'kb1',
      url: 'https://kb.solsynth.dev',
      pathPrefix: '/en/',
      limit: 50,
    );
    expect(report.created, 3);
    expect(report.failed.single.label, 'en/broken.md');
    expect(report.limitReached, isTrue);
    expect(adapter.requests.last.data, {
      'url': 'https://kb.solsynth.dev',
      'path_prefix': '/en/',
      'limit': 50,
    });
    expect(adapter.requests.last.receiveTimeout, const Duration(minutes: 3));

    final search = await api.searchKnowledgeBase(
      'kb1',
      query: 'tokens',
      sourceId: 'src1',
      modality: 'text',
      limit: 5,
    );
    expect(search.vectorSearch, isFalse);
    expect(search.warning, 'embedding unavailable');
    expect(search.results.single.headingPath, 'Guide > Tokens');
    expect(adapter.requests.last.data, {
      'query': 'tokens',
      'source_id': 'src1',
      'modality': 'text',
      'limit': 5,
    });
  });

  testWidgets('knowledge tab manages a base, its sources, sync, and search', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final api = _FakeKnowledgeApi();
    final core = _FakeCoreService(const [
      PersonalityDriveFile(
        id: 'drive-1',
        name: 'notes.md',
        mimeType: 'text/markdown',
        byteSize: 2048,
      ),
    ]);

    await _pumpRoot(
      tester,
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          personalityApiProvider.overrideWithValue(api),
          personalityCoreServiceProvider.overrideWithValue(core),
          personalityModelsProvider.overrideWith(
            (ref) async => const [
              SnPersonalityModel(
                id: 'openai/embed',
                provider: 'openai',
                name: 'Embed',
                type: 'embedding',
              ),
            ],
          ),
        ],
        child: _app(const Scaffold(body: KnowledgeTab())),
      ),
    );

    expect(find.text('Knowledge bases'), findsOneWidget);
    expect(find.text('Suki'), findsOneWidget);
    expect(find.text('Product docs.'), findsOneWidget);
    expect(find.text('openai/embed'), findsOneWidget);

    // Open the existing base and search it.
    await tester.tap(find.text('Suki'));
    await tester.pumpAndSettle();
    expect(find.text('Search this knowledge base'), findsOneWidget);
    expect(find.text('Guide'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);

    final searchField = find.descendant(
      of: find.byType(KnowledgeSearchCard),
      matching: find.byType(TextField),
    );
    await tester.enterText(searchField, 'tokens');
    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    await tester.pumpAndSettle();
    expect(api.lastSearchQuery, 'tokens');
    expect(find.text('Guide > Tokens'), findsOneWidget);
    expect(find.textContaining('Tokens expire'), findsOneWidget);

    // Back to the list and create a new base.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New knowledge base'));
    await tester.pumpAndSettle();
    final sheetFields = find.descendant(
      of: find.byType(SheetScaffold),
      matching: find.byType(TextField),
    );
    expect(sheetFields, findsNWidgets(2));
    await tester.enterText(sheetFields.at(0), 'Runbook');
    await tester.enterText(sheetFields.at(1), 'On-call notes.');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(api.lastCreateName, 'Runbook');
    expect(api.lastCreateDescription, 'On-call notes.');
    expect(api.lastCreateEmbedding, '');
    expect(find.text('Runbook'), findsOneWidget);
    expect(find.text('No sources yet'), findsOneWidget);

    // Store a background sync schedule and make the base public.
    expect(find.text('Scheduled sync'), findsOneWidget);
    await tester.tap(find.text('Set up schedule'));
    await tester.pumpAndSettle();
    final scheduleFields = find.descendant(
      of: find.byType(SheetScaffold),
      matching: find.byType(TextField),
    );
    expect(scheduleFields, findsNWidgets(4));
    await tester.enterText(scheduleFields.at(0), 'https://kb.solsynth.dev');
    await tester.enterText(scheduleFields.at(3), '90');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.lastSavedSyncConfig?.url, 'https://kb.solsynth.dev');
    expect(api.lastSavedSyncConfig?.intervalSeconds, 5400);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Every 90 min'), findsOneWidget);
    expect(find.text('Edit schedule'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit knowledge base'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Public knowledge base'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.lastUpdatePublic, isTrue);
    expect(find.text('Public'), findsOneWidget);

    // Add a source from Solar Drive.
    await tester.ensureVisible(find.text('Add source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add source'));
    await tester.pumpAndSettle();
    expect(find.text('notes.md'), findsOneWidget);
    await tester.tap(find.text('notes.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add source').last);
    await tester.pumpAndSettle();
    expect(api.lastSourceDriveFileId, 'drive-1');
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);

    // Sync a VitePress site and inspect the resulting report.
    await tester.ensureVisible(find.text('Sync VitePress'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync VitePress'));
    await tester.pumpAndSettle();
    final syncField = find
        .descendant(
          of: find.byType(SheetScaffold),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(syncField, 'https://kb.solsynth.dev');
    await tester.tap(find.text('Start sync'));
    await tester.pumpAndSettle();
    expect(api.lastSyncUrl, 'https://kb.solsynth.dev');
    expect(find.text('Sync queued'), findsOneWidget);
    expect(find.text('Discovered'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Sync VitePress'), findsOneWidget);
  });

  testWidgets('agent editor saves default and always activation lists', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final api = _FakeKnowledgeApi();
    await _pumpRoot(
      tester,
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          personalityApiProvider.overrideWithValue(api),
          knowledgeBasesProvider.overrideWith(
            (ref) async => const [
              SnKnowledgeBase(
                id: 'kb1',
                name: 'Suki',
                embeddingModel: 'openai/embed',
              ),
            ],
          ),
        ],
        child: _app(
          const Scaffold(
            body: AgentEditorSheet(
              agent: SnPersonalityAgent(
                id: 'usr_1',
                name: 'Reader',
                enabled: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final webFetch = find.text('web_fetch');
    expect(webFetch, findsNWidgets(2));
    await tester.ensureVisible(webFetch.first);
    await tester.pumpAndSettle();
    await tester.tap(webFetch.first);
    await tester.pumpAndSettle();
    final suki = find.text('Suki');
    expect(suki, findsNWidgets(2));
    await tester.ensureVisible(suki.first);
    await tester.pumpAndSettle();
    await tester.tap(suki.first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.lastAgentPatch?['default_skills'], ['web_fetch']);
    expect(api.lastAgentPatch?['always_skills'], isEmpty);
    expect(api.lastAgentPatch?['default_knowledge_bases'], ['kb1']);
    expect(api.lastAgentPatch?['always_knowledge_bases'], isEmpty);
  });
}
