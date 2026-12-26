import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Client-side mirrors of the durable interaction, inbox, and notification
/// surfaces exposed by Personality Core. Kept dependency-free so tests and
/// widgets can parse JSON without a typed SDK.

String _extString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  final text = value.toString().trim();
  return text.isEmpty ? fallback : text;
}

int _extInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime? _extDate(dynamic value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString())?.toLocal();
}

Map<String, dynamic>? _extMap(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

List<dynamic> _extList(dynamic value) =>
    value is List ? List<dynamic>.from(value) : const [];

/// One structured choice in an `ask_user` question.
@immutable
class SnAskUserOption {
  const SnAskUserOption({required this.label, this.description = ''});

  final String label;
  final String description;

  factory SnAskUserOption.fromJson(Map<String, dynamic> json) =>
      SnAskUserOption(
        label: _extString(json['label']),
        description: _extString(json['description']),
      );
}

/// One question asked by a durable `ask_user` tool call.
@immutable
class SnAskUserQuestion {
  const SnAskUserQuestion({
    required this.id,
    this.header = '',
    required this.question,
    this.options = const [],
    this.multiSelect = false,
    this.allowFreeText = false,
    this.defaultValue = '',
  });

  final String id;
  final String header;
  final String question;
  final List<SnAskUserOption> options;
  final bool multiSelect;
  final bool allowFreeText;
  final String defaultValue;

  factory SnAskUserQuestion.fromJson(Map<String, dynamic> json) {
    final options = [
      for (final entry in _extList(json['options']))
        if (entry is Map)
          SnAskUserOption.fromJson(Map<String, dynamic>.from(entry)),
    ];
    return SnAskUserQuestion(
      id: _extString(json['id']),
      header: _extString(json['header']),
      question: _extString(json['question']),
      options: options,
      multiSelect: json['multi_select'] == true,
      allowFreeText: json['allow_free_text'] == true || options.isEmpty,
      defaultValue: _extString(json['default']),
    );
  }
}

/// One answer to an `ask_user` question, sent to the durable job endpoint.
@immutable
class SnAskUserAnswer {
  const SnAskUserAnswer({
    required this.id,
    this.selected = const [],
    this.text = '',
  });

  final String id;
  final List<String> selected;
  final String text;

  Map<String, dynamic> toJson() => {
    'id': id,
    if (selected.isNotEmpty) 'selected': selected,
    if (text.trim().isNotEmpty) 'text': text.trim(),
  };
}

/// Parses the `questions` array out of an inbox item / event `request` bag.
List<SnAskUserQuestion> parseSnAskUserQuestions(dynamic raw) {
  Map<String, dynamic>? map;
  if (raw is Map) {
    map = Map<String, dynamic>.from(raw);
  } else if (raw is String && raw.trim().isNotEmpty) {
    try {
      map = _extMap(jsonDecode(raw));
    } catch (_) {
      map = null;
    }
  }
  if (map == null) return const [];
  return [
    for (final entry in _extList(map['questions']))
      if (entry is Map)
        SnAskUserQuestion.fromJson(Map<String, dynamic>.from(entry)),
  ];
}

@immutable
class SnInboxCounts {
  const SnInboxCounts({
    this.questions = 0,
    this.approvals = 0,
    this.notifications = 0,
  });

  final int questions;
  final int approvals;
  final int notifications;

  int get total => questions + approvals + notifications;

  factory SnInboxCounts.fromJson(dynamic raw) {
    final json = _extMap(raw) ?? const <String, dynamic>{};
    return SnInboxCounts(
      questions: _extInt(json['questions']),
      approvals: _extInt(json['approvals']),
      notifications: _extInt(json['notifications']),
    );
  }
}

@immutable
class SnInboxAgentSummary {
  const SnInboxAgentSummary({
    required this.agentId,
    this.mainConversationId = '',
    this.pendingCount = 0,
    this.unreadCount = 0,
  });

  final String agentId;
  final String mainConversationId;
  final int pendingCount;
  final int unreadCount;

  factory SnInboxAgentSummary.fromJson(Map<String, dynamic> json) =>
      SnInboxAgentSummary(
        agentId: _extString(json['agent_id']),
        mainConversationId: _extString(json['main_conversation_id']),
        pendingCount: _extInt(json['pending_count']),
        unreadCount: _extInt(json['unread_count']),
      );
}

@immutable
class SnInboxItem {
  const SnInboxItem({
    required this.id,
    required this.kind,
    this.status = '',
    this.agentId = '',
    this.threadId = '',
    this.runId = '',
    this.jobId = '',
    this.createdAt,
    this.request,
    this.title = '',
    this.body = '',
    this.priority = '',
    this.deepLink = '',
    this.actions = const [],
    this.read = false,
  });

  /// The server's composite id (for example `job:tj_…` or `nt_…`).
  final String id;

  /// `question`, `approval` or `notification`.
  final String kind;
  final String status;
  final String agentId;
  final String threadId;
  final String runId;
  final String jobId;
  final DateTime? createdAt;
  final Map<String, dynamic>? request;
  final String title;
  final String body;
  final String priority;
  final String deepLink;
  final List<SnNotificationAction> actions;
  final bool read;

  bool get isQuestion => kind == 'question';
  bool get isApproval => kind == 'approval';
  bool get isNotification => kind == 'notification';

  /// Questions carried by a pending `ask_user` job.
  List<SnAskUserQuestion> get questions => parseSnAskUserQuestions(request);

  /// The tool payload behind a pending node approval: `{kind:"approval", data:{...}}`.
  Map<String, dynamic> get approvalData {
    final req = request;
    if (req == null) return const {};
    final data = req['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return const {};
  }

  factory SnInboxItem.fromJson(Map<String, dynamic> json) => SnInboxItem(
    id: _extString(json['id']),
    kind: _extString(json['kind'], 'notification'),
    status: _extString(json['status']),
    agentId: _extString(json['agent_id']),
    threadId: _extString(json['thread_id']),
    runId: _extString(json['run_id']),
    jobId: _extString(json['job_id']),
    createdAt: _extDate(json['created_at']),
    request: _extMap(json['request']),
    title: _extString(json['title']),
    body: _extString(json['body']),
    priority: _extString(json['priority'], 'info'),
    deepLink: _extString(json['deep_link']),
    actions: [
      for (final entry in _extList(json['actions']))
        if (entry is Map)
          SnNotificationAction.fromJson(Map<String, dynamic>.from(entry)),
    ],
    read: json['read_at'] != null || _extString(json['status']) == 'read',
  );
}

@immutable
class SnNotificationAction {
  const SnNotificationAction({
    required this.id,
    required this.label,
    required this.intent,
  });

  final String id;
  final String label;
  final String intent;

  factory SnNotificationAction.fromJson(Map<String, dynamic> json) =>
      SnNotificationAction(
        id: _extString(json['id']),
        label: _extString(json['label']),
        intent: _extString(json['intent']),
      );
}

@immutable
class SnAgentInbox {
  const SnAgentInbox({
    this.counts = const SnInboxCounts(),
    this.agents = const [],
    this.items = const [],
    this.mainConversationId = '',
  });

  final SnInboxCounts counts;
  final List<SnInboxAgentSummary> agents;
  final List<SnInboxItem> items;
  final String mainConversationId;

  factory SnAgentInbox.fromJson(Map<String, dynamic> json) => SnAgentInbox(
    counts: SnInboxCounts.fromJson(json['counts']),
    agents: [
      for (final entry in _extList(json['agents']))
        if (entry is Map)
          SnInboxAgentSummary.fromJson(Map<String, dynamic>.from(entry)),
    ],
    items: [
      for (final entry in _extList(json['items']))
        if (entry is Map)
          SnInboxItem.fromJson(Map<String, dynamic>.from(entry)),
    ],
    mainConversationId: _extString(json['main_conversation_id']),
  );
}

@immutable
class SnNotification {
  const SnNotification({
    required this.id,
    required this.agentId,
    this.threadId = '',
    this.runId = '',
    this.jobId = '',
    this.kind = 'notification',
    required this.title,
    required this.body,
    this.priority = 'info',
    this.deepLink = '',
    this.actions = const [],
    this.status = 'sent',
    this.readAt,
    this.createdAt,
  });

  final String id;
  final String agentId;
  final String threadId;
  final String runId;
  final String jobId;
  final String kind;
  final String title;
  final String body;
  final String priority;
  final String deepLink;
  final List<SnNotificationAction> actions;
  final String status;
  final DateTime? readAt;
  final DateTime? createdAt;

  bool get isRead => readAt != null || status == 'read';

  factory SnNotification.fromJson(Map<String, dynamic> json) => SnNotification(
    id: _extString(json['id']),
    agentId: _extString(json['agent_id']),
    threadId: _extString(json['thread_id']),
    runId: _extString(json['run_id']),
    jobId: _extString(json['job_id']),
    kind: _extString(json['kind'], 'notification'),
    title: _extString(json['title']),
    body: _extString(json['body']),
    priority: _extString(json['priority'], 'info'),
    deepLink: _extString(json['deep_link']),
    actions: [
      for (final entry in _extList(json['actions']))
        if (entry is Map)
          SnNotificationAction.fromJson(Map<String, dynamic>.from(entry)),
    ],
    status: _extString(json['status'], 'sent'),
    readAt: _extDate(json['read_at']),
    createdAt: _extDate(json['created_at']),
  );
}

@immutable
class SnNotificationPreference {
  const SnNotificationPreference({
    this.enabled = true,
    this.minPriority = 'info',
  });

  final bool enabled;
  final String minPriority;

  factory SnNotificationPreference.fromJson(Map<String, dynamic> json) =>
      SnNotificationPreference(
        enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
        minPriority: _extString(json['min_priority'], 'info'),
      );
}

double? _extDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

@immutable
class SnContextSectionBreakdown {
  const SnContextSectionBreakdown({
    this.key = '',
    this.label = '',
    this.tokens = 0,
    this.bytes = 0,
  });

  final String key;
  final String label;
  final int tokens;
  final int bytes;

  factory SnContextSectionBreakdown.fromJson(Map<String, dynamic> json) =>
      SnContextSectionBreakdown(
        key: _extString(json['key']),
        label: _extString(json['label'], _extString(json['key'])),
        tokens: _extInt(json['tokens']),
        bytes: _extInt(json['bytes']),
      );
}

@immutable
class SnContextToolBreakdown {
  const SnContextToolBreakdown({
    this.name = '',
    this.tokens = 0,
    this.bytes = 0,
    this.paramCount = 0,
  });

  final String name;
  final int tokens;
  final int bytes;
  final int paramCount;

  factory SnContextToolBreakdown.fromJson(Map<String, dynamic> json) =>
      SnContextToolBreakdown(
        name: _extString(json['name']),
        tokens: _extInt(json['tokens']),
        bytes: _extInt(json['bytes']),
        paramCount: _extInt(json['param_count']),
      );
}

@immutable
class SnContextSkillBreakdown {
  const SnContextSkillBreakdown({
    this.name = '',
    this.description = '',
    this.source = '',
    this.toolCount = 0,
    this.tokens = 0,
    this.bytes = 0,
    this.tools = const [],
  });

  final String name;
  final String description;
  final String source;
  final int toolCount;
  final int tokens;
  final int bytes;
  final List<SnContextToolBreakdown> tools;

  factory SnContextSkillBreakdown.fromJson(Map<String, dynamic> json) =>
      SnContextSkillBreakdown(
        name: _extString(json['name']),
        description: _extString(json['description']),
        source: _extString(json['source']),
        toolCount: _extInt(json['tool_count']),
        tokens: _extInt(json['tokens']),
        bytes: _extInt(json['bytes']),
        tools: [
          for (final entry in _extList(json['tools']))
            if (entry is Map)
              SnContextToolBreakdown.fromJson(Map<String, dynamic>.from(entry)),
        ],
      );
}

@immutable
class SnContextHistoryRoleBreakdown {
  const SnContextHistoryRoleBreakdown({
    this.count = 0,
    this.tokens = 0,
    this.bytes = 0,
  });

  final int count;
  final int tokens;
  final int bytes;

  factory SnContextHistoryRoleBreakdown.fromJson(dynamic raw) {
    final json = _extMap(raw) ?? const <String, dynamic>{};
    return SnContextHistoryRoleBreakdown(
      count: _extInt(json['count']),
      tokens: _extInt(json['tokens']),
      bytes: _extInt(json['bytes']),
    );
  }
}

@immutable
class SnContextToolResultSummary {
  const SnContextToolResultSummary({
    this.toolName = '',
    this.count = 0,
    this.tokens = 0,
    this.bytes = 0,
  });

  final String toolName;
  final int count;
  final int tokens;
  final int bytes;

  factory SnContextToolResultSummary.fromJson(Map<String, dynamic> json) =>
      SnContextToolResultSummary(
        toolName: _extString(json['tool_name']),
        count: _extInt(json['count']),
        tokens: _extInt(json['tokens']),
        bytes: _extInt(json['bytes']),
      );
}

@immutable
class SnContextHistoryBreakdown {
  const SnContextHistoryBreakdown({
    this.totalMessages = 0,
    this.compactedCount = 0,
    this.omittedCount = 0,
    this.user = const SnContextHistoryRoleBreakdown(),
    this.assistant = const SnContextHistoryRoleBreakdown(),
    this.toolCalls = const SnContextHistoryRoleBreakdown(),
    this.toolResults = const SnContextHistoryRoleBreakdown(),
    this.reasoning = const SnContextHistoryRoleBreakdown(),
    this.system = const SnContextHistoryRoleBreakdown(),
    this.attachments = const SnContextHistoryRoleBreakdown(),
    this.toolResultsByName = const [],
  });

  final int totalMessages;
  final int compactedCount;
  final int omittedCount;
  final SnContextHistoryRoleBreakdown user;
  final SnContextHistoryRoleBreakdown assistant;
  final SnContextHistoryRoleBreakdown toolCalls;
  final SnContextHistoryRoleBreakdown toolResults;
  final SnContextHistoryRoleBreakdown reasoning;
  final SnContextHistoryRoleBreakdown system;
  final SnContextHistoryRoleBreakdown attachments;
  final List<SnContextToolResultSummary> toolResultsByName;

  factory SnContextHistoryBreakdown.fromJson(dynamic raw) {
    final json = _extMap(raw) ?? const <String, dynamic>{};
    return SnContextHistoryBreakdown(
      totalMessages: _extInt(json['total_messages']),
      compactedCount: _extInt(json['compacted_count']),
      omittedCount: _extInt(json['omitted_count']),
      user: SnContextHistoryRoleBreakdown.fromJson(json['user']),
      assistant: SnContextHistoryRoleBreakdown.fromJson(json['assistant']),
      toolCalls: SnContextHistoryRoleBreakdown.fromJson(json['tool_calls']),
      toolResults: SnContextHistoryRoleBreakdown.fromJson(json['tool_results']),
      reasoning: SnContextHistoryRoleBreakdown.fromJson(json['reasoning']),
      system: SnContextHistoryRoleBreakdown.fromJson(json['system']),
      attachments: SnContextHistoryRoleBreakdown.fromJson(json['attachments']),
      toolResultsByName: [
        for (final entry in _extList(json['tool_results_by_name']))
          if (entry is Map)
            SnContextToolResultSummary.fromJson(
              Map<String, dynamic>.from(entry),
            ),
      ],
    );
  }
}

@immutable
class SnConversationContextBreakdown {
  const SnConversationContextBreakdown({
    this.systemPrompt = 0,
    this.overlays = 0,
    this.tools = 0,
    this.summary = 0,
    this.messages = 0,
    this.userMessages = 0,
    this.assistantMessages = 0,
    this.toolCalls = 0,
    this.toolResults = 0,
    this.reasoning = 0,
    this.systemMessages = 0,
    this.reserve = 0,
    this.totalEstimated = 0,
    this.systemSections = const [],
    this.skills = const [],
    this.history = const SnContextHistoryBreakdown(),
  });

  final int systemPrompt;
  final int overlays;
  final int tools;
  final int summary;
  final int messages;
  final int userMessages;
  final int assistantMessages;
  final int toolCalls;
  final int toolResults;
  final int reasoning;
  final int systemMessages;
  final int reserve;
  final int totalEstimated;
  final List<SnContextSectionBreakdown> systemSections;
  final List<SnContextSkillBreakdown> skills;
  final SnContextHistoryBreakdown history;

  factory SnConversationContextBreakdown.fromJson(dynamic raw) {
    final json = _extMap(raw) ?? const <String, dynamic>{};
    return SnConversationContextBreakdown(
      systemPrompt: _extInt(json['system_prompt']),
      overlays: _extInt(json['overlays']),
      tools: _extInt(json['tools']),
      summary: _extInt(json['summary']),
      messages: _extInt(json['messages']),
      userMessages: _extInt(json['user_messages']),
      assistantMessages: _extInt(json['assistant_messages']),
      toolCalls: _extInt(json['tool_calls']),
      toolResults: _extInt(json['tool_results']),
      reasoning: _extInt(json['reasoning']),
      systemMessages: _extInt(json['system_messages']),
      reserve: _extInt(json['reserve']),
      totalEstimated: _extInt(json['total_estimated']),
      systemSections: [
        for (final entry in _extList(json['system_sections']))
          if (entry is Map)
            SnContextSectionBreakdown.fromJson(
              Map<String, dynamic>.from(entry),
            ),
      ],
      skills: [
        for (final entry in _extList(json['skills']))
          if (entry is Map)
            SnContextSkillBreakdown.fromJson(Map<String, dynamic>.from(entry)),
      ],
      history: SnContextHistoryBreakdown.fromJson(json['history']),
    );
  }
}

@immutable
class SnConversationContext {
  const SnConversationContext({
    required this.threadId,
    this.model = '',
    this.contextWindowTokens = 0,
    this.historyTokenBudget = 0,
    this.maxHistoryMessages = 0,
    this.availableTokens = 0,
    this.estimatedUsageRatio,
    this.lastRunPromptTokens = 0,
    this.lastRunCachedTokens = 0,
    this.lastRunAt,
    this.summary = '',
    this.summarySeq = 0,
    this.summaryAt,
    this.state,
    this.breakdown = const SnConversationContextBreakdown(),
    this.pendingJobs = 0,
  });

  final String threadId;
  final String model;
  final int contextWindowTokens;
  final int historyTokenBudget;
  final int maxHistoryMessages;
  final int availableTokens;
  final double? estimatedUsageRatio;
  final int lastRunPromptTokens;
  final int lastRunCachedTokens;
  final DateTime? lastRunAt;
  final String summary;
  final int summarySeq;
  final DateTime? summaryAt;
  final Map<String, dynamic>? state;
  final SnConversationContextBreakdown breakdown;
  final int pendingJobs;

  factory SnConversationContext.fromJson(Map<String, dynamic> json) =>
      SnConversationContext(
        threadId: _extString(json['thread_id']),
        model: _extString(json['model']),
        contextWindowTokens: _extInt(json['context_window_tokens']),
        historyTokenBudget: _extInt(json['history_token_budget']),
        maxHistoryMessages: _extInt(json['max_history_messages']),
        availableTokens: _extInt(json['available_tokens']),
        estimatedUsageRatio: _extDouble(json['estimated_usage_ratio']),
        lastRunPromptTokens: _extInt(json['last_run_prompt_tokens']),
        lastRunCachedTokens: _extInt(json['last_run_cached_tokens']),
        lastRunAt: _extDate(json['last_run_at']),
        summary: _extString(json['summary']),
        summarySeq: _extInt(json['summary_seq']),
        summaryAt: _extDate(json['summary_at']),
        state: _extMap(json['state']),
        breakdown: SnConversationContextBreakdown.fromJson(json['breakdown']),
        pendingJobs: _extInt(json['pending_jobs']),
      );
}

@immutable
class SnShakeConversationResult {
  const SnShakeConversationResult({
    this.threadId = '',
    this.shakenMessages = 0,
    this.shakenToolResults = 0,
    this.shakenAttachments = 0,
    this.shakenReasoning = 0,
    this.tokensBefore = 0,
    this.tokensAfter = 0,
    this.estimatedTokensSaved = 0,
    this.context,
  });

  final String threadId;
  final int shakenMessages;
  final int shakenToolResults;
  final int shakenAttachments;
  final int shakenReasoning;
  final int tokensBefore;
  final int tokensAfter;
  final int estimatedTokensSaved;
  final SnConversationContext? context;

  factory SnShakeConversationResult.fromJson(Map<String, dynamic> json) {
    final rawCtx = _extMap(json['context']);
    return SnShakeConversationResult(
      threadId: _extString(json['thread_id']),
      shakenMessages: _extInt(json['shaken_messages']),
      shakenToolResults: _extInt(json['shaken_tool_results']),
      shakenAttachments: _extInt(json['shaken_attachments']),
      shakenReasoning: _extInt(json['shaken_reasoning']),
      tokensBefore: _extInt(json['tokens_before']),
      tokensAfter: _extInt(json['tokens_after']),
      estimatedTokensSaved: _extInt(json['estimated_tokens_saved']),
      context: rawCtx == null ? null : SnConversationContext.fromJson(rawCtx),
    );
  }
}

@immutable
class SnCompactConversationResult {
  const SnCompactConversationResult({
    this.compactedMessages = 0,
    this.previousSummarySeq = 0,
    this.tokensBefore = 0,
    this.tokensAfter = 0,
    this.estimatedTokensSaved = 0,
    this.context,
  });

  final int compactedMessages;
  final int previousSummarySeq;
  final int tokensBefore;
  final int tokensAfter;
  final int estimatedTokensSaved;
  final SnConversationContext? context;

  factory SnCompactConversationResult.fromJson(Map<String, dynamic> json) {
    final rawCtx = _extMap(json['context']);
    return SnCompactConversationResult(
      compactedMessages: _extInt(json['compacted_messages']),
      previousSummarySeq: _extInt(json['previous_summary_seq']),
      tokensBefore: _extInt(json['tokens_before']),
      tokensAfter: _extInt(json['tokens_after']),
      estimatedTokensSaved: _extInt(json['estimated_tokens_saved']),
      context: rawCtx == null ? null : SnConversationContext.fromJson(rawCtx),
    );
  }
}

@immutable
class SnForkConversationResult {
  const SnForkConversationResult({
    required this.id,
    this.agentId = '',
    this.title = '',
    this.groupId,
    this.sourceThreadId = '',
    this.copiedMessages = 0,
    this.forkedAtSequence = 0,
    this.copiedSummary = false,
  });

  final String id;
  final String agentId;
  final String title;
  final String? groupId;
  final String sourceThreadId;
  final int copiedMessages;
  final int forkedAtSequence;
  final bool copiedSummary;

  factory SnForkConversationResult.fromJson(Map<String, dynamic> json) {
    final group = _extString(json['group_id']);
    return SnForkConversationResult(
      id: _extString(json['id']),
      agentId: _extString(json['agent_id']),
      title: _extString(json['title']),
      groupId: group.isEmpty ? null : group,
      sourceThreadId: _extString(json['source_thread_id']),
      copiedMessages: _extInt(json['copied_messages']),
      forkedAtSequence: _extInt(json['forked_at_sequence']),
      copiedSummary: json['copied_summary'] == true,
    );
  }
}

/// The accepted async run returned by `POST /persona/conversations/:id/runs`.
@immutable
class SnSubmittedRun {
  const SnSubmittedRun({
    required this.runId,
    required this.threadId,
    this.agentId = '',
    this.status = 'queued',
    this.model = '',
  });

  final String runId;
  final String threadId;
  final String agentId;
  final String status;
  final String model;

  factory SnSubmittedRun.fromJson(Map<String, dynamic> json) {
    final run = _extMap(json['run']) ?? const <String, dynamic>{};
    final thread = _extMap(json['thread']) ?? const <String, dynamic>{};
    return SnSubmittedRun(
      runId: _extString(run['id']),
      threadId: _extString(thread['id']),
      agentId: _extString(run['agent_id']),
      status: _extString(run['status'], 'queued'),
      model: _extString(run['model']),
    );
  }
}

@immutable
class SnConversationRun {
  const SnConversationRun({
    required this.id,
    required this.threadId,
    this.agentId = '',
    this.status = 'queued',
    this.model = '',
    this.error,
    this.createdAt,
    this.completedAt,
  });

  final String id;
  final String threadId;
  final String agentId;
  final String status;
  final String model;
  final String? error;
  final DateTime? createdAt;
  final DateTime? completedAt;

  bool get isTerminal =>
      status == 'completed' || status == 'failed' || status == 'canceled';

  factory SnConversationRun.fromJson(Map<String, dynamic> json) =>
      SnConversationRun(
        id: _extString(json['id']),
        threadId: _extString(json['thread_id']),
        agentId: _extString(json['agent_id']),
        status: _extString(json['status'], 'queued'),
        model: _extString(json['model']),
        error: _extString(json['error']).isEmpty
            ? null
            : _extString(json['error']),
        createdAt: _extDate(json['created_at']),
        completedAt: _extDate(json['completed_at']),
      );
}

/// Connection status of the user's server-side Solar Network OAuth token
/// (`GET /persona/auth/oauth/status`).
@immutable
class SnSolarOAuthStatus {
  const SnSolarOAuthStatus({
    this.connected = false,
    this.scopes = const [],
    this.expiresAt,
    this.revokedAt,
    this.needsReauth = false,
    this.hasRefresh = false,
    this.configured = false,
    this.updatedAt,
    this.termsAccepted = false,
    this.termsVersion = '',
    this.termsUrl = '',
  });

  final bool connected;
  final List<String> scopes;
  final DateTime? expiresAt;
  final DateTime? revokedAt;
  final bool needsReauth;
  final bool hasRefresh;
  final bool configured;
  final DateTime? updatedAt;
  final bool termsAccepted;
  final String termsVersion;
  final String termsUrl;

  factory SnSolarOAuthStatus.fromJson(Map<String, dynamic> json) {
    final rawScopes = json['scopes'];
    final scopes = rawScopes is List
        ? [
            for (final item in rawScopes)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ]
        : const <String>[];
    return SnSolarOAuthStatus(
      connected: json['connected'] == true,
      scopes: scopes,
      expiresAt: _extDate(json['expires_at']),
      revokedAt: _extDate(json['revoked_at']),
      needsReauth: json['needs_reauth'] == true,
      hasRefresh: json['has_refresh'] == true,
      configured: json['configured'] == true,
      updatedAt: _extDate(json['updated_at']),
      termsAccepted: json['terms_accepted'] == true,
      termsVersion: _extString(json['terms_version']),
      termsUrl: _extString(json['terms_url']),
    );
  }
}

/// Result of starting a server-side OAuth PKCE handshake
/// (`POST /persona/auth/oauth/start`).
@immutable
class SnSolarOAuthStart {
  const SnSolarOAuthStart({
    required this.authorizationUrl,
    required this.state,
    this.scopes = const [],
    this.expiresAt,
  });

  final String authorizationUrl;
  final String state;
  final List<String> scopes;
  final DateTime? expiresAt;

  factory SnSolarOAuthStart.fromJson(Map<String, dynamic> json) {
    final rawScopes = json['scopes'];
    final scopes = rawScopes is List
        ? [
            for (final item in rawScopes)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ]
        : const <String>[];
    return SnSolarOAuthStart(
      authorizationUrl: _extString(json['authorization_url']),
      state: _extString(json['state']),
      scopes: scopes,
      expiresAt: _extDate(json['expires_at']),
    );
  }
}

/// Connection state of one external service connector (e.g. GitHub)
/// (`GET /persona/connectors` or `GET /persona/connectors/:provider/status`).
@immutable
class SnConnectorStatus {
  const SnConnectorStatus({
    required this.provider,
    this.name = '',
    this.broker = '',
    this.configured = false,
    this.oauthAvailable = false,
    this.connected = false,
    this.scopes = const [],
    this.externalAccountId = '',
    this.username = '',
    this.expiresAt,
    this.revokedAt,
    this.needsReauth = false,
    this.hasRefresh = false,
    this.updatedAt,
  });

  final String provider;
  final String name;
  final String broker;
  final bool configured;
  final bool oauthAvailable;
  final bool connected;
  final List<String> scopes;
  final String externalAccountId;
  final String username;
  final DateTime? expiresAt;
  final DateTime? revokedAt;
  final bool needsReauth;
  final bool hasRefresh;
  final DateTime? updatedAt;

  String get displayName => name.isNotEmpty ? name : provider;

  factory SnConnectorStatus.fromJson(Map<String, dynamic> json) {
    final rawScopes = json['scopes'];
    final scopes = rawScopes is List
        ? [
            for (final item in rawScopes)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ]
        : const <String>[];
    return SnConnectorStatus(
      provider: _extString(json['provider']),
      name: _extString(json['name']),
      broker: _extString(json['broker']),
      configured: json['configured'] == true,
      oauthAvailable: json['oauth_available'] == true,
      connected: json['connected'] == true,
      scopes: scopes,
      externalAccountId: _extString(json['external_account_id']),
      username: _extString(json['username']),
      expiresAt: _extDate(json['expires_at']),
      revokedAt: _extDate(json['revoked_at']),
      needsReauth: json['needs_reauth'] == true,
      hasRefresh: json['has_refresh'] == true,
      updatedAt: _extDate(json['updated_at']),
    );
  }
}

/// Result of starting an external connector OAuth flow
/// (`POST /persona/connectors/:provider/start`).
@immutable
class SnConnectorOAuthStart {
  const SnConnectorOAuthStart({
    required this.provider,
    this.broker = '',
    required this.authorizationUrl,
    this.state = '',
    this.scopes = const [],
    this.expiresAt,
  });

  final String provider;
  final String broker;
  final String authorizationUrl;
  final String state;
  final List<String> scopes;
  final DateTime? expiresAt;

  factory SnConnectorOAuthStart.fromJson(Map<String, dynamic> json) {
    final rawScopes = json['scopes'];
    final scopes = rawScopes is List
        ? [
            for (final item in rawScopes)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ]
        : const <String>[];
    return SnConnectorOAuthStart(
      provider: _extString(json['provider']),
      broker: _extString(json['broker']),
      authorizationUrl: _extString(json['authorization_url']),
      state: _extString(json['state']),
      scopes: scopes,
      expiresAt: _extDate(json['expires_at']),
    );
  }
}

/// Account-level approval policy for server-side write tools
/// (`GET/PUT /persona/tools/approval-preference`).
@immutable
class SnToolApprovalPreference {
  const SnToolApprovalPreference({
    this.accountId = '',
    this.mode = 'always_ask',
    this.skillModes = const {},
    this.updatedAt,
  });

  final String accountId;
  final String mode;
  final Map<String, String> skillModes;
  final DateTime? updatedAt;

  factory SnToolApprovalPreference.fromJson(Map<String, dynamic> json) {
    final rawSkills = _extMap(json['skill_modes']);
    final skillModes = <String, String>{};
    if (rawSkills != null) {
      for (final entry in rawSkills.entries) {
        final key = entry.key.trim();
        final value = entry.value?.toString().trim() ?? '';
        if (key.isNotEmpty && value.isNotEmpty) {
          skillModes[key] = value;
        }
      }
    }
    return SnToolApprovalPreference(
      accountId: _extString(json['account_id']),
      mode: _extString(json['mode'], 'always_ask'),
      skillModes: skillModes,
      updatedAt: _extDate(json['updated_at']),
    );
  }
}
