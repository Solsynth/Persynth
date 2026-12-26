import 'package:flutter/foundation.dart';

/// Client-side mirrors of the Persona knowledge base API. The server owns the
/// index and ingestion; these types only carry what the management screens
/// draw.
String _str(dynamic value) => value == null ? '' : value.toString();

String? _optionalStr(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _double(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime? _date(dynamic value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toLocal();
}

/// A stored recurring source sync binding on a knowledge base.
@immutable
class SnKnowledgeSyncConfig {
  const SnKnowledgeSyncConfig({
    this.kind = 'vitepress',
    this.url = '',
    this.path = '',
    this.siteUrl = '',
    this.pathPrefix = '',
    this.limit = 200,
    this.intervalSeconds = 3600,
    this.enabled = true,
  });

  final String kind;
  final String url;
  final String path;
  final String siteUrl;
  final String pathPrefix;
  final int limit;
  final int intervalSeconds;
  final bool enabled;

  bool get isLocal => path.trim().isNotEmpty;

  String get sourceLabel {
    final target = isLocal ? path : url;
    final prefix = pathPrefix.trim();
    if (prefix.isEmpty || prefix == '/') return target;
    return '$target  $prefix';
  }

  SnKnowledgeSyncConfig copyWith({
    bool? enabled,
    int? intervalSeconds,
    int? limit,
  }) {
    return SnKnowledgeSyncConfig(
      kind: kind,
      url: url,
      path: path,
      siteUrl: siteUrl,
      pathPrefix: pathPrefix,
      limit: limit ?? this.limit,
      intervalSeconds: intervalSeconds ?? this.intervalSeconds,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind.isEmpty ? 'vitepress' : kind,
    if (url.trim().isNotEmpty) 'url': url.trim(),
    if (path.trim().isNotEmpty) 'path': path.trim(),
    if (siteUrl.trim().isNotEmpty) 'site_url': siteUrl.trim(),
    if (pathPrefix.trim().isNotEmpty) 'path_prefix': pathPrefix.trim(),
    if (limit > 0) 'limit': limit,
    if (intervalSeconds > 0) 'interval_seconds': intervalSeconds,
    'enabled': enabled,
  };

  factory SnKnowledgeSyncConfig.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeSyncConfig(
        kind: _str(json['kind']).isEmpty ? 'vitepress' : _str(json['kind']),
        url: _str(json['url']),
        path: _str(json['path']),
        siteUrl: _str(json['site_url']),
        pathPrefix: _str(json['path_prefix']),
        limit: _int(json['limit']) > 0 ? _int(json['limit']) : 200,
        intervalSeconds: _int(json['interval_seconds']) > 0
            ? _int(json['interval_seconds'])
            : 3600,
        enabled: json['enabled'] != false,
      );
}

@immutable
class SnKnowledgeBase {
  const SnKnowledgeBase({
    required this.id,
    this.accountId = '',
    required this.name,
    this.description = '',
    this.embeddingModel = '',
    this.isPublic = false,
    this.syncConfig,
    this.lastSyncedAt,
    this.nextSyncAt,
    this.lastSyncError = '',
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String accountId;
  final String name;
  final String description;
  final String embeddingModel;
  final bool isPublic;
  final SnKnowledgeSyncConfig? syncConfig;
  final DateTime? lastSyncedAt;
  final DateTime? nextSyncAt;
  final String lastSyncError;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory SnKnowledgeBase.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeBase(
        id: _str(json['id']),
        accountId: _str(json['account_id']),
        name: _str(json['name']),
        description: _str(json['description']),
        embeddingModel: _str(json['embedding_model']),
        isPublic: json['is_public'] == true,
        syncConfig: json['sync_config'] is Map
            ? SnKnowledgeSyncConfig.fromJson(
                Map<String, dynamic>.from(json['sync_config'] as Map),
              )
            : null,
        lastSyncedAt: _date(json['last_synced_at']),
        nextSyncAt: _date(json['next_sync_at']),
        lastSyncError: _str(json['last_sync_error']),
        createdAt: _date(json['created_at']),
        updatedAt: _date(json['updated_at']),
      );
}

@immutable
class SnKnowledgeSourceVersion {
  const SnKnowledgeSourceVersion({
    required this.id,
    this.sourceId = '',
    this.version = 0,
    this.driveFileId = '',
    this.fileName = '',
    this.mimeType = '',
    this.size = 0,
    this.contentHash = '',
    this.status = '',
    this.error = '',
    this.readyAt,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String sourceId;
  final int version;
  final String driveFileId;
  final String fileName;
  final String mimeType;
  final int size;
  final String contentHash;
  final String status;
  final String error;
  final DateTime? readyAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory SnKnowledgeSourceVersion.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeSourceVersion(
        id: _str(json['id']),
        sourceId: _str(json['source_id']),
        version: _int(json['version']),
        driveFileId: _str(json['drive_file_id']),
        fileName: _str(json['file_name']),
        mimeType: _str(json['mime_type']),
        size: _int(json['size']),
        contentHash: _str(json['content_hash']),
        status: _str(json['status']),
        error: _str(json['error']),
        readyAt: _date(json['ready_at']),
        createdAt: _date(json['created_at']),
        updatedAt: _date(json['updated_at']),
      );
}

@immutable
class SnKnowledgeSource {
  const SnKnowledgeSource({
    required this.id,
    this.kbId = '',
    required this.title,
    this.sourceType = '',
    this.origin = '',
    this.sourceUrl = '',
    this.currentVersionId,
    this.status = '',
    this.version = 0,
    this.error = '',
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String kbId;
  final String title;
  final String sourceType;
  final String origin;
  final String sourceUrl;
  final String? currentVersionId;
  final String status;
  final int version;
  final String error;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isVitePress => origin == 'vitepress';
  bool get isActiveIngest => status == 'queued' || status == 'processing';

  factory SnKnowledgeSource.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeSource(
        id: _str(json['id']),
        kbId: _str(json['kb_id']),
        title: _str(json['title']),
        sourceType: _str(json['source_type']),
        origin: _str(json['origin']),
        sourceUrl: _str(json['source_url']),
        currentVersionId: _optionalStr(json['current_version_id']),
        status: _str(json['status']),
        version: _int(json['version']),
        error: _str(json['error']),
        createdAt: _date(json['created_at']),
        updatedAt: _date(json['updated_at']),
      );
}

@immutable
class SnKnowledgeSourceDetail {
  const SnKnowledgeSourceDetail({
    required this.source,
    this.versions = const [],
  });

  final SnKnowledgeSource source;
  final List<SnKnowledgeSourceVersion> versions;

  factory SnKnowledgeSourceDetail.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeSourceDetail(
        source: SnKnowledgeSource.fromJson(json),
        versions: [
          for (final entry in (json['versions'] as List? ?? const []))
            if (entry is Map)
              SnKnowledgeSourceVersion.fromJson(
                Map<String, dynamic>.from(entry),
              ),
        ],
      );
}

@immutable
class SnKnowledgeSearchResult {
  const SnKnowledgeSearchResult({
    this.chunkId = '',
    this.sourceId = '',
    this.sourceTitle = '',
    this.sourceUrl = '',
    this.artifactId = '',
    this.headingPath = '',
    this.anchor = '',
    this.pageOrTimestamp = '',
    this.modality = '',
    this.excerpt = '',
    this.hasImage = false,
    this.score = 0,
  });

  final String chunkId;
  final String sourceId;
  final String sourceTitle;
  final String sourceUrl;
  final String artifactId;
  final String headingPath;
  final String anchor;
  final String pageOrTimestamp;
  final String modality;
  final String excerpt;
  final bool hasImage;
  final double score;

  factory SnKnowledgeSearchResult.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeSearchResult(
        chunkId: _str(json['chunk_id']),
        sourceId: _str(json['source_id']),
        sourceTitle: _str(json['source_title']),
        sourceUrl: _str(json['source_url']),
        artifactId: _str(json['artifact_id']),
        headingPath: _str(json['heading_path']),
        anchor: _str(json['anchor']),
        pageOrTimestamp: _str(json['page_or_timestamp']),
        modality: _str(json['modality']),
        excerpt: _str(json['excerpt']),
        hasImage: json['has_image'] == true,
        score: _double(json['score']),
      );
}

@immutable
class SnKnowledgeSearchResponse {
  const SnKnowledgeSearchResponse({
    this.knowledgeBaseId = '',
    this.query = '',
    this.results = const [],
    this.vectorSearch = true,
    this.warning = '',
  });

  final String knowledgeBaseId;
  final String query;
  final List<SnKnowledgeSearchResult> results;
  final bool vectorSearch;
  final String warning;

  factory SnKnowledgeSearchResponse.fromJson(Map<String, dynamic> json) =>
      SnKnowledgeSearchResponse(
        knowledgeBaseId: _str(json['knowledge_base_id']),
        query: _str(json['query']),
        results: [
          for (final entry in (json['results'] as List? ?? const []))
            if (entry is Map)
              SnKnowledgeSearchResult.fromJson(
                Map<String, dynamic>.from(entry),
              ),
        ],
        vectorSearch: json['vector_search'] is bool
            ? json['vector_search'] as bool
            : true,
        warning: _str(json['warning']),
      );
}

@immutable
class SnVitepressSyncFailure {
  const SnVitepressSyncFailure({
    this.url = '',
    this.path = '',
    this.error = '',
  });

  final String url;
  final String path;
  final String error;

  String get label => path.isNotEmpty ? path : url;

  factory SnVitepressSyncFailure.fromJson(Map<String, dynamic> json) =>
      SnVitepressSyncFailure(
        url: _str(json['url']),
        path: _str(json['path']),
        error: _str(json['error']),
      );
}

@immutable
class SnVitepressSyncReport {
  const SnVitepressSyncReport({
    this.knowledgeBaseId = '',
    this.url = '',
    this.path = '',
    this.pathPrefix = '',
    this.discovered = 0,
    this.processed = 0,
    this.created = 0,
    this.updated = 0,
    this.unchanged = 0,
    this.failed = const [],
    this.limitReached = false,
  });

  final String knowledgeBaseId;
  final String url;
  final String path;
  final String pathPrefix;
  final int discovered;
  final int processed;
  final int created;
  final int updated;
  final int unchanged;
  final List<SnVitepressSyncFailure> failed;
  final bool limitReached;

  factory SnVitepressSyncReport.fromJson(Map<String, dynamic> json) =>
      SnVitepressSyncReport(
        knowledgeBaseId: _str(json['knowledge_base_id']),
        url: _str(json['url']),
        path: _str(json['path']),
        pathPrefix: _str(json['path_prefix']),
        discovered: _int(json['discovered']),
        processed: _int(json['processed']),
        created: _int(json['created']),
        updated: _int(json['updated']),
        unchanged: _int(json['unchanged']),
        failed: [
          for (final entry in (json['failed'] as List? ?? const []))
            if (entry is Map)
              SnVitepressSyncFailure.fromJson(Map<String, dynamic>.from(entry)),
        ],
        limitReached: json['limit_reached'] == true,
      );
}
