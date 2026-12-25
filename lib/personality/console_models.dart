import 'package:flutter/foundation.dart';

/// Client-side mirrors of the Persona account surfaces added on the server:
/// personalization consent, providers and BYOK keys, local-agent setup,
/// ledger time series, and agent memories. Kept dependency-free (plain JSON
/// parsing) like [agent_extensions.dart].

String _str(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  final text = value.toString().trim();
  return text.isEmpty ? fallback : text;
}

String? _optionalStr(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

int _int(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

double? _double(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

bool? _optionalBool(dynamic value) {
  if (value is bool) return value;
  return null;
}

DateTime? _date(dynamic value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString())?.toLocal();
}

List<dynamic> _list(dynamic value) =>
    value is List ? List<dynamic>.from(value) : const <dynamic>[];

List<String> _strings(dynamic value) => [
  for (final item in _list(value))
    if (_str(item).isNotEmpty) _str(item),
];

Map<String, String> _stringMap(dynamic value) {
  if (value is! Map) return const {};
  final out = <String, String>{};
  for (final entry in value.entries) {
    final key = entry.key?.toString() ?? '';
    if (key.isEmpty) continue;
    out[key] = entry.value?.toString() ?? '';
  }
  return out;
}

// ---------------------------------------------------------------------------
// Personalization consent
// ---------------------------------------------------------------------------

@immutable
class SnPersonalizationPreference {
  const SnPersonalizationPreference({
    this.personalizationEnabled = true,
    this.allowPosts = false,
    this.allowChats = false,
    this.allowEmail = false,
  });

  final bool personalizationEnabled;
  final bool allowPosts;
  final bool allowChats;
  final bool allowEmail;

  factory SnPersonalizationPreference.fromJson(Map<String, dynamic> json) =>
      SnPersonalizationPreference(
        personalizationEnabled: json['personalization_enabled'] is bool
            ? json['personalization_enabled'] as bool
            : true,
        allowPosts: json['allow_posts'] == true,
        allowChats: json['allow_chats'] == true,
        allowEmail: json['allow_email'] == true,
      );
}

// ---------------------------------------------------------------------------
// AI providers and BYOK credentials
// ---------------------------------------------------------------------------

@immutable
class SnAiProviderModel {
  const SnAiProviderModel({
    required this.name,
    this.type = '',
    this.modalities = const [],
    this.maxCompletionTokens = 0,
    this.contextWindow = 0,
    this.temperature,
    this.topP,
  });

  final String name;
  final String type;
  final List<String> modalities;
  final int maxCompletionTokens;
  final int contextWindow;
  final double? temperature;
  final double? topP;

  factory SnAiProviderModel.fromJson(Map<String, dynamic> json) =>
      SnAiProviderModel(
        name: _str(json['name']),
        type: _str(json['type']),
        modalities: _strings(json['modalities']),
        maxCompletionTokens: _int(json['max_completion_tokens']),
        contextWindow: _int(json['context_window']),
        temperature: _double(json['temperature']),
        topP: _double(json['top_p']),
      );
}

@immutable
class SnAiProvider {
  const SnAiProvider({
    required this.id,
    this.ownerAccountId,
    this.source = '',
    this.type = '',
    this.baseUrl = '',
    this.supportsVision,
    this.timeout = '',
    this.maxCompletionTokens = 0,
    this.contextWindow = 0,
    this.decisionsPath = '',
    this.discoverContextWindow = false,
    this.temperature,
    this.topP,
    this.models = const [],
    this.workspaceIds = const [],
    this.enabled = true,
    this.hasApiKey = false,
    this.apiKeyPrefix = '',
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String? ownerAccountId;
  final String source;
  final String type;
  final String baseUrl;
  final bool? supportsVision;
  final String timeout;
  final int maxCompletionTokens;
  final int contextWindow;
  final String decisionsPath;
  final bool discoverContextWindow;
  final double? temperature;
  final double? topP;
  final List<SnAiProviderModel> models;
  final List<String> workspaceIds;
  final bool enabled;
  final bool hasApiKey;
  final String apiKeyPrefix;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isUserOwned => source == 'user';

  factory SnAiProvider.fromJson(Map<String, dynamic> json) => SnAiProvider(
    id: _str(json['id']),
    ownerAccountId: _optionalStr(json['owner_account_id']),
    source: _str(json['source']),
    type: _str(json['type']),
    baseUrl: _str(json['base_url']),
    supportsVision: _optionalBool(json['supports_vision']),
    timeout: _str(json['timeout']),
    maxCompletionTokens: _int(json['max_completion_tokens']),
    contextWindow: _int(json['context_window']),
    decisionsPath: _str(json['decisions_path']),
    discoverContextWindow: json['discover_context_window'] == true,
    temperature: _double(json['temperature']),
    topP: _double(json['top_p']),
    models: [
      for (final entry in _list(json['models']))
        if (entry is Map)
          SnAiProviderModel.fromJson(Map<String, dynamic>.from(entry)),
    ],
    workspaceIds: _strings(json['workspace_ids']),
    enabled: json['enabled'] != false,
    hasApiKey: json['has_api_key'] == true,
    apiKeyPrefix: _str(json['api_key_prefix']),
    createdAt: _date(json['created_at']),
    updatedAt: _date(json['updated_at']),
  );
}

@immutable
class SnByokPreset {
  const SnByokPreset({
    required this.id,
    required this.label,
    this.aliases = const [],
    this.type = '',
    this.baseUrl = '',
    this.models = const [],
  });

  final String id;
  final String label;
  final List<String> aliases;
  final String type;
  final String baseUrl;
  final List<String> models;

  factory SnByokPreset.fromJson(Map<String, dynamic> json) => SnByokPreset(
    id: _str(json['id']),
    label: _str(json['label'], _str(json['id'])),
    aliases: _strings(json['aliases']),
    type: _str(json['type']),
    baseUrl: _str(json['base_url']),
    models: _strings(json['models']),
  );
}

@immutable
class SnByokCredential {
  const SnByokCredential({
    required this.id,
    required this.provider,
    required this.name,
    required this.apiKeyPrefix,
    this.enabled = true,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String provider;
  final String name;
  final String apiKeyPrefix;
  final bool enabled;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory SnByokCredential.fromJson(Map<String, dynamic> json) =>
      SnByokCredential(
        id: _str(json['id']),
        provider: _str(json['provider']),
        name: _str(json['name']),
        apiKeyPrefix: _str(json['api_key_prefix']),
        enabled: json['enabled'] != false,
        createdAt: _date(json['created_at']),
        updatedAt: _date(json['updated_at']),
      );
}

// ---------------------------------------------------------------------------
// Local agent setup
// ---------------------------------------------------------------------------

@immutable
class SnLocalAgentTarget {
  const SnLocalAgentTarget({
    required this.target,
    required this.displayName,
    this.mode = '',
    this.supportsPlugin = false,
    this.configPathHint = '',
    this.configContent = '',
    this.pluginPathHint = '',
    this.pluginContent = '',
    this.env = const {},
    this.verifyCommand = '',
    this.setupSteps = const [],
  });

  final String target;
  final String displayName;
  final String mode;
  final bool supportsPlugin;
  final String configPathHint;
  final String configContent;
  final String pluginPathHint;
  final String pluginContent;
  final Map<String, String> env;
  final String verifyCommand;
  final List<String> setupSteps;

  factory SnLocalAgentTarget.fromJson(Map<String, dynamic> json) =>
      SnLocalAgentTarget(
        target: _str(json['target']),
        displayName: _str(json['display_name'], _str(json['target'])),
        mode: _str(json['mode']),
        supportsPlugin: json['supports_plugin'] == true,
        configPathHint: _str(json['config_path_hint']),
        configContent: _str(json['config_content']),
        pluginPathHint: _str(json['plugin_path_hint']),
        pluginContent: _str(json['plugin_content']),
        env: _stringMap(json['env']),
        verifyCommand: _str(json['verify_command']),
        setupSteps: _strings(json['setup_steps']),
      );
}

@immutable
class SnLocalAgentSetupGuide {
  const SnLocalAgentSetupGuide({
    required this.baseUrl,
    required this.chatCompletionsUrl,
    this.defaultModel = '',
    this.availableModels = const [],
    this.targets = const [],
  });

  final String baseUrl;
  final String chatCompletionsUrl;
  final String defaultModel;
  final List<String> availableModels;
  final List<SnLocalAgentTarget> targets;

  factory SnLocalAgentSetupGuide.fromJson(Map<String, dynamic> json) =>
      SnLocalAgentSetupGuide(
        baseUrl: _str(json['base_url']),
        chatCompletionsUrl: _str(json['chat_completions_url']),
        defaultModel: _str(json['default_model']),
        availableModels: _strings(json['available_models']),
        targets: [
          for (final entry in _list(json['targets']))
            if (entry is Map)
              SnLocalAgentTarget.fromJson(Map<String, dynamic>.from(entry)),
        ],
      );
}

@immutable
class SnLocalAgentSetupResult {
  const SnLocalAgentSetupResult({
    required this.token,
    required this.baseUrl,
    required this.chatCompletionsUrl,
    this.defaultModel = '',
    this.setup,
  });

  final String token;
  final String baseUrl;
  final String chatCompletionsUrl;
  final String defaultModel;
  final SnLocalAgentTarget? setup;

  factory SnLocalAgentSetupResult.fromJson(Map<String, dynamic> json) {
    final setup = json['setup'];
    return SnLocalAgentSetupResult(
      token: _str(json['token']),
      baseUrl: _str(json['base_url']),
      chatCompletionsUrl: _str(json['chat_completions_url']),
      defaultModel: _str(json['default_model']),
      setup: setup is Map
          ? SnLocalAgentTarget.fromJson(Map<String, dynamic>.from(setup))
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// Billing ledger time series
// ---------------------------------------------------------------------------

@immutable
class SnBillingTimeseriesQuery {
  const SnBillingTimeseriesQuery({
    this.days = 7,
    this.granularity = 'day',
    this.key,
    this.value,
  });

  final int days;
  final String granularity;
  final String? key;
  final String? value;

  Map<String, String> toQueryParameters() {
    final now = DateTime.now().toUtc();
    final from = now.subtract(Duration(days: days));
    return {
      'from': from.toIso8601String(),
      'to': now.toIso8601String(),
      'granularity': granularity,
      if (key == 'action' && value != null) 'action': value!,
      if (key == 'surface' && value != null) 'surface': value!,
      if (key == 'device' && value != null) 'device_id': value!,
      if (key == 'ip' && value != null) 'client_ip': value!,
      if (key == 'credential' && value != null) 'credential_id': value!,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SnBillingTimeseriesQuery &&
      other.days == days &&
      other.granularity == granularity &&
      other.key == key &&
      other.value == value;

  @override
  int get hashCode => Object.hash(days, granularity, key, value);
}

@immutable
class SnBillingTimeseriesBucket {
  const SnBillingTimeseriesBucket({
    required this.key,
    required this.currency,
    this.entries = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.amount = '0',
  });

  final String key;
  final String currency;
  final int entries;
  final int inputTokens;
  final int outputTokens;
  final String amount;

  factory SnBillingTimeseriesBucket.fromJson(Map<String, dynamic> json) =>
      SnBillingTimeseriesBucket(
        key: _str(json['key']),
        currency: _str(json['currency']),
        entries: _int(json['entries']),
        inputTokens: _int(json['input_tokens']),
        outputTokens: _int(json['output_tokens']),
        amount: _str(json['amount'], '0'),
      );
}

@immutable
class SnBillingTimeseriesTotal {
  const SnBillingTimeseriesTotal({
    required this.currency,
    this.entries = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.amount = '0',
  });

  final String currency;
  final int entries;
  final int inputTokens;
  final int outputTokens;
  final String amount;

  factory SnBillingTimeseriesTotal.fromJson(Map<String, dynamic> json) =>
      SnBillingTimeseriesTotal(
        currency: _str(json['currency']),
        entries: _int(json['entries']),
        inputTokens: _int(json['input_tokens']),
        outputTokens: _int(json['output_tokens']),
        amount: _str(json['amount'], '0'),
      );
}

@immutable
class SnBillingTimeseries {
  const SnBillingTimeseries({
    this.granularity = 'day',
    this.from,
    this.to,
    this.buckets = const [],
    this.totals = const [],
  });

  final String granularity;
  final DateTime? from;
  final DateTime? to;
  final List<SnBillingTimeseriesBucket> buckets;
  final List<SnBillingTimeseriesTotal> totals;

  factory SnBillingTimeseries.fromJson(
    Map<String, dynamic> json,
  ) => SnBillingTimeseries(
    granularity: _str(json['granularity'], 'day'),
    from: _date(json['from']),
    to: _date(json['to']),
    buckets: [
      for (final entry in _list(json['buckets']))
        if (entry is Map)
          SnBillingTimeseriesBucket.fromJson(Map<String, dynamic>.from(entry)),
    ],
    totals: [
      for (final entry in _list(json['totals']))
        if (entry is Map)
          SnBillingTimeseriesTotal.fromJson(Map<String, dynamic>.from(entry)),
    ],
  );
}

// ---------------------------------------------------------------------------
// Agent memories
// ---------------------------------------------------------------------------

@immutable
class SnAgentMemory {
  const SnAgentMemory({
    required this.id,
    required this.agentId,
    this.accountId = '',
    this.scope = 'user',
    this.category = '',
    this.key = '',
    this.content = '',
    this.confidence = 0,
    this.confirmed = false,
    this.pinned = false,
    this.status = '',
    this.groupId = '',
    this.lastObservedAt,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String accountId;
  final String agentId;
  final String scope;
  final String category;
  final String key;
  final String content;
  final double confidence;
  final bool confirmed;
  final bool pinned;
  final String status;
  final String groupId;
  final DateTime? lastObservedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory SnAgentMemory.fromJson(Map<String, dynamic> json) => SnAgentMemory(
    id: _str(json['id']),
    accountId: _str(json['account_id']),
    agentId: _str(json['agent_id']),
    scope: _str(json['scope'], 'user'),
    category: _str(json['category']),
    key: _str(json['key']),
    content: _str(json['content']),
    confidence: _double(json['confidence']) ?? 0,
    confirmed: json['confirmed'] == true,
    pinned: json['pinned'] == true,
    status: _str(json['status']),
    groupId: _str(json['group_id']),
    lastObservedAt: _date(json['last_observed_at']),
    createdAt: _date(json['created_at']),
    updatedAt: _date(json['updated_at']),
  );
}
