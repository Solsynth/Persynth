import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:snya/personality/agent_extensions.dart';
import 'package:snya/personality/console_models.dart';
import 'package:snya/personality/knowledge_models.dart';
import 'package:snya/personality/local_tool.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

export 'package:snya/personality/agent_extensions.dart';
export 'package:snya/personality/console_models.dart';
export 'package:snya/personality/knowledge_models.dart';

part 'personality_api.g.dart';

// ---------------------------------------------------------------------------
// Models — local client-side mirrors of the PersonalityCore backend
// (`/personality`). Kept dependency-free (plain fromJson) since these are not
// part of the typed solar_network_sdk surface.
// ---------------------------------------------------------------------------

class SnPersonalityAgent {
  final String id;
  final String name;
  final String? description;

  /// Legacy config field, kept for older servers. New servers publish the
  /// optional convenience default under `default_model`.
  final String? model;
  final String? defaultModel;
  final List<String> abilities;
  final List<String> defaultSkills;
  final List<String> alwaysSkills;
  final List<String> defaultKnowledgeBases;
  final List<String> alwaysKnowledgeBases;
  final String? systemPrompt;
  final bool enabled;
  final bool hidden;
  final String? ownerAccountId;
  final String source;
  final double? temperature;
  final double? topP;
  final int? maxCompletionTokens;
  final int? chatMaxCompletionTokens;
  final bool? disableThinking;

  const SnPersonalityAgent({
    required this.id,
    required this.name,
    this.description,
    this.model,
    this.defaultModel,
    this.abilities = const [],
    this.defaultSkills = const [],
    this.alwaysSkills = const [],
    this.defaultKnowledgeBases = const [],
    this.alwaysKnowledgeBases = const [],
    this.systemPrompt,
    this.enabled = false,
    this.hidden = false,
    this.ownerAccountId,
    this.source = '',
    this.temperature,
    this.topP,
    this.maxCompletionTokens,
    this.chatMaxCompletionTokens,
    this.disableThinking,
  });

  /// Whether this agent belongs to the signed-in user and can be edited or
  /// deleted through the public agent endpoints.
  bool get isUserOwned =>
      source == 'user' ||
      (ownerAccountId != null && ownerAccountId!.isNotEmpty);

  /// The model a new conversation defaults to, when the agent names one.
  String? get resolvedDefaultModel {
    final preferred = defaultModel?.trim() ?? '';
    if (preferred.isNotEmpty) return preferred;
    final legacy = model?.trim() ?? '';
    return legacy.isEmpty ? null : legacy;
  }

  factory SnPersonalityAgent.fromJson(Map<String, dynamic> json) {
    final rawAgents = json['abilities'];
    final abilities = rawAgents is List
        ? rawAgents.map((e) => e.toString()).toList()
        : const <String>[];
    List<String> stringList(dynamic value) => value is List
        ? value.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final defaultModel = json['default_model']?.toString().trim();
    final legacyModel = json['model']?.toString().trim();
    return SnPersonalityAgent(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString(),
      model: legacyModel == null || legacyModel.isEmpty ? null : legacyModel,
      defaultModel: defaultModel == null || defaultModel.isEmpty
          ? null
          : defaultModel,
      abilities: abilities,
      defaultSkills: stringList(json['default_skills']),
      alwaysSkills: stringList(json['always_skills']),
      defaultKnowledgeBases: stringList(json['default_knowledge_bases']),
      alwaysKnowledgeBases: stringList(json['always_knowledge_bases']),
      systemPrompt: json['system_prompt']?.toString(),
      enabled: json['enabled'] is bool ? json['enabled'] : false,
      hidden: json['hidden'] == true,
      ownerAccountId: json['owner_account_id']?.toString(),
      source: json['source']?.toString() ?? '',
      temperature: (json['temperature'] as num?)?.toDouble(),
      topP: (json['top_p'] as num?)?.toDouble(),
      maxCompletionTokens: (json['max_completion_tokens'] as num?)?.toInt(),
      chatMaxCompletionTokens: (json['chat_max_completion_tokens'] as num?)
          ?.toInt(),
      disableThinking: json['disable_thinking'] is bool
          ? json['disable_thinking'] as bool
          : null,
    );
  }
}

/// One capability the client can load on request.
///
/// Sent with every run so the server can offer it in `list_skills` next to its
/// own skills — one catalogue for the model to ask about, whichever side of
/// the wire the tools end up running on.
@immutable
class SnClientSkill {
  const SnClientSkill({required this.name, required this.description});

  /// The name the model activates it under, e.g. `local_device`.
  final String name;

  /// One line describing the capability, in the third person.
  final String description;

  Map<String, dynamic> toJson() => {'name': name, 'description': description};
}

/// One persisted thread (`GET /persona/conversations`), newest first.
@immutable
class SnPersonalityConversation {
  final String id;
  final String agentId;
  final String title;
  final DateTime? lastMessageAt;

  /// The account-owned group this thread belongs to, or null when it is
  /// ungrouped. A thread belongs to at most one group.
  final String? groupId;

  /// `thread` for an ordinary conversation, `main` for an agent's persistent
  /// default conversation. Older servers omit it, which reads as `thread`.
  final String kind;

  /// The thread-level model override persisted by the server, if any.
  final String? model;

  const SnPersonalityConversation({
    required this.id,
    required this.agentId,
    required this.title,
    this.lastMessageAt,
    this.groupId,
    this.kind = 'thread',
    this.model,
  });

  bool get isMain => kind == 'main';

  factory SnPersonalityConversation.fromJson(Map<String, dynamic> json) {
    final groupId = json['group_id']?.toString();
    final rawKind = json['kind']?.toString().trim().toLowerCase() ?? '';
    final model = json['model']?.toString().trim() ?? '';
    return SnPersonalityConversation(
      id: json['id']?.toString() ?? '',
      agentId: json['agent_id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      lastMessageAt: DateTime.tryParse(
        json['last_message_at']?.toString() ?? '',
      )?.toLocal(),
      groupId: groupId == null || groupId.isEmpty ? null : groupId,
      kind: rawKind == 'main' ? 'main' : 'thread',
      model: model.isEmpty ? null : model,
    );
  }
}

/// A named collection of an account's threads
/// (`GET /persona/conversation-groups`).
///
/// What the agent learns while talking in a grouped conversation is pinned in
/// the memory store, so the group is the account's way of marking a thread
/// important. [conversationCount] counts the group's live threads.
@immutable
class SnConversationGroup {
  final String id;
  final String name;
  final String description;

  /// Whether the group has been archived: it and its conversations leave the
  /// main list, but the retention it granted is untouched.
  final bool archived;

  final int conversationCount;

  const SnConversationGroup({
    required this.id,
    required this.name,
    this.description = '',
    this.archived = false,
    this.conversationCount = 0,
  });

  factory SnConversationGroup.fromJson(Map<String, dynamic> json) {
    final count = json['conversation_count'];
    return SnConversationGroup(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      archived: json['archived'] == true,
      conversationCount: count is int
          ? count
          : int.tryParse(count?.toString() ?? '') ?? 0,
    );
  }
}

/// A tool the assistant asked for while answering (metadata of a message).
@immutable
class SnPersonalityToolCall {
  final String id;
  final String name;

  /// Raw JSON arguments string, exactly as persisted by the backend.
  final String arguments;

  const SnPersonalityToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  /// Reads `metadata.tool_calls`, which nests the OpenAI `function` envelope:
  /// `[{"id": ..., "function": {"name": ..., "arguments": ...}}]`.
  static List<SnPersonalityToolCall> listFromJson(dynamic raw) {
    if (raw is! List) return const [];
    final calls = <SnPersonalityToolCall>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final fn = entry['function'];
      calls.add(
        SnPersonalityToolCall(
          id: entry['id']?.toString() ?? '',
          name: fn is Map ? fn['name']?.toString() ?? '' : '',
          arguments: fn is Map ? fn['arguments']?.toString() ?? '' : '',
        ),
      );
    }
    return calls;
  }
}

/// One part of a multimodal user message: text the caller contributes
/// directly, or a drive file the model reads as an image.
///
/// Text travels as text — never as an uploaded file — which is what lets a
/// pasted document reach the model without the drive, and stay editable on the
/// caller's device until the turn is sent, [name] labels a text part as an
/// attached document, so the model reads it under the name the reader saw.
@immutable
class SnRunInputPart {
  const SnRunInputPart._({
    required this.type,
    this.text,
    this.name,
    this.attachmentId,
  });

  /// A block of text the caller sends directly, optionally named as a file.
  const SnRunInputPart.text(String text, {String name = ''})
    : this._(type: 'text', text: text, name: name);

  /// A drive file the model reads as an image.
  const SnRunInputPart.image(String attachmentId)
    : this._(type: 'image', attachmentId: attachmentId);

  final String type;
  final String? text;
  final String? name;
  final String? attachmentId;

  /// The parts the server stored with a persisted message.
  static List<SnRunInputPart> listFromJson(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final entry in raw.whereType<Map>())
        if (entry['type'] != null)
          SnRunInputPart._(
            type: entry['type'].toString(),
            text: entry['text']?.toString(),
            name: entry['name']?.toString(),
            attachmentId: entry['attachment_id']?.toString(),
          ),
    ];
  }

  Map<String, dynamic> toJson() => {
    'type': type,
    if (text != null && text!.isNotEmpty) 'text': text,
    if (name != null && name!.isNotEmpty) 'name': name,
    if (attachmentId != null && attachmentId!.isNotEmpty)
      'attachment_id': attachmentId,
  };
}

/// One persisted message. Reasoning, tool calls, usage, and attachments ride
/// under the message's `metadata` bag rather than as top-level fields.
@immutable
class SnPersonalityMessage {
  final String? id;
  final String role;
  final String content;
  final int? sequence;
  final String? runId;
  final List<String> attachmentIds;
  final List<SnRunInputPart> inputParts;
  final String? reasoningContent;
  final List<SnPersonalityToolCall> toolCalls;
  final String? toolCallId;
  final String? toolName;
  final SnRunUsage? usage;

  /// When the server recorded the message. Absent on older servers and
  /// fixtures; the timeline skips time separators it cannot place.
  final DateTime? createdAt;

  const SnPersonalityMessage({
    this.id,
    required this.role,
    required this.content,
    this.sequence,
    this.runId,
    this.attachmentIds = const [],
    this.inputParts = const [],
    this.reasoningContent,
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.usage,
    this.createdAt,
  });

  factory SnPersonalityMessage.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['metadata'];
    final meta = rawMeta is Map
        ? Map<String, dynamic>.from(rawMeta)
        : const <String, dynamic>{};
    final reasoning = meta['reasoning_content']?.toString().trim() ?? '';
    final rawAttachments = meta['attachment_ids'];
    final rawId = json['id']?.toString().trim() ?? '';
    final rawRunId = json['run_id']?.toString().trim() ?? '';
    return SnPersonalityMessage(
      id: rawId.isEmpty ? null : rawId,
      role: json['role']?.toString() ?? 'user',
      content: json['content']?.toString() ?? '',
      sequence: _positiveOrNull(json['sequence']),
      runId: rawRunId.isEmpty ? null : rawRunId,
      attachmentIds: rawAttachments is List
          ? [
              for (final id in rawAttachments)
                if (id.toString().isNotEmpty) id.toString(),
            ]
          : const [],
      inputParts: SnRunInputPart.listFromJson(meta['input_parts']),
      reasoningContent: reasoning.isEmpty ? null : reasoning,
      toolCalls: SnPersonalityToolCall.listFromJson(meta['tool_calls']),
      toolCallId: meta['tool_call_id']?.toString(),
      toolName: meta['tool_name']?.toString(),
      usage: SnRunUsage.fromMessageMetadata(meta),
      createdAt: DateTime.tryParse(
        json['created_at']?.toString() ?? '',
      )?.toLocal(),
    );
  }
}

// ---------------------------------------------------------------------------
// Run usage — what a turn spent, and what the conversation has spent in total
// ---------------------------------------------------------------------------

/// Billed cost for one completed run, from `/persona/billing/me/ledger`.
@immutable
class SnRunCost {
  const SnRunCost({
    required this.runId,
    required this.amount,
    required this.currency,
  });

  final String runId;
  final String amount;
  final String currency;

  double? get numericAmount => double.tryParse(amount.trim());
  bool get hasNonZeroAmount => (numericAmount ?? 0) > 0;

  factory SnRunCost.fromLedgerJson(Map<String, dynamic> json) {
    final original = json['original_amount']?.toString().trim() ?? '';
    final fallback = json['amount']?.toString().trim() ?? '';
    return SnRunCost(
      runId: json['run_id']?.toString().trim() ?? '',
      amount: original.isNotEmpty ? original : fallback,
      currency: json['currency']?.toString().trim() ?? '',
    );
  }
}

/// How much one run spent.
///
/// A tool-calling run calls the model once per round and the server reports the
/// sum, so [inputTokens] is the run's whole prompt cost rather than the last
/// call's. [contextUsedTokens] is the fullest single prompt the run sent —
/// what the model's context was actually filled with — measured against
/// [contextWindowTokens] when the server knows the model's ceiling. Without a
/// known window the server omits the ratio rather than guessing one, and the
/// UI should do the same.
@immutable
class SnRunUsage {
  const SnRunUsage({
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.rounds,
    this.cachedInputTokens = 0,
    this.cacheWriteTokens = 0,
    this.cacheHitPercent,
    this.reasoningTokens = 0,
    this.ttftMs,
    this.durationMs,
    this.contextUsedTokens,
    this.contextWindowTokens,
    this.contextUsedRatio,
    this.costAmount,
    this.costCurrency,
  });

  final int inputTokens;
  final int cachedInputTokens;
  final int cacheWriteTokens;
  final double? cacheHitPercent;
  final int outputTokens;
  final int reasoningTokens;
  final int totalTokens;

  /// Model calls the run made. A tool-calling turn makes one per round.
  final int rounds;

  /// Time to first token in milliseconds, when measured by the streaming run.
  final int? ttftMs;

  /// Total model generation duration in milliseconds.
  final int? durationMs;

  final int? contextUsedTokens;
  final int? contextWindowTokens;
  final double? contextUsedRatio;

  /// Billed cost of the run (populated from the billing ledger, e.g. in Golds).
  final String? costAmount;
  final String? costCurrency;

  /// Whether a ratio can be shown at all.
  bool get hasContextWindow => (contextWindowTokens ?? 0) > 0;

  /// Effective cache hit percentage: uses the server-reported value or derives
  /// it from cached input tokens when available.
  double? get effectiveCacheHitPercent {
    if (cacheHitPercent != null) return cacheHitPercent;
    if (inputTokens > 0 && cachedInputTokens > 0) {
      return (cachedInputTokens / inputTokens) * 100.0;
    }
    return null;
  }

  bool get hasCost {
    final amount = double.tryParse(costAmount?.trim() ?? '');
    return amount != null && amount > 0;
  }

  SnRunUsage copyWith({
    int? inputTokens,
    int? cachedInputTokens,
    int? cacheWriteTokens,
    double? cacheHitPercent,
    int? outputTokens,
    int? reasoningTokens,
    int? totalTokens,
    int? rounds,
    int? ttftMs,
    int? durationMs,
    int? contextUsedTokens,
    int? contextWindowTokens,
    double? contextUsedRatio,
    String? costAmount,
    String? costCurrency,
  }) => SnRunUsage(
    inputTokens: inputTokens ?? this.inputTokens,
    cachedInputTokens: cachedInputTokens ?? this.cachedInputTokens,
    cacheWriteTokens: cacheWriteTokens ?? this.cacheWriteTokens,
    cacheHitPercent: cacheHitPercent ?? this.cacheHitPercent,
    outputTokens: outputTokens ?? this.outputTokens,
    reasoningTokens: reasoningTokens ?? this.reasoningTokens,
    totalTokens: totalTokens ?? this.totalTokens,
    rounds: rounds ?? this.rounds,
    ttftMs: ttftMs ?? this.ttftMs,
    durationMs: durationMs ?? this.durationMs,
    contextUsedTokens: contextUsedTokens ?? this.contextUsedTokens,
    contextWindowTokens: contextWindowTokens ?? this.contextWindowTokens,
    contextUsedRatio: contextUsedRatio ?? this.contextUsedRatio,
    costAmount: costAmount ?? this.costAmount,
    costCurrency: costCurrency ?? this.costCurrency,
  );

  /// Reads a run's `usage` bag. A run the provider reported nothing for stores
  /// `{}`, which parses to null so callers render no footer instead of zeros.
  static SnRunUsage? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final json = Map<String, dynamic>.from(raw);
    final input = _usageInt(json['input_tokens']);
    final output = _usageInt(json['output_tokens']);
    final total = _usageInt(json['total_tokens']);
    final ttft = _nonNegativeIntOrNull(json['ttft_ms']);
    final duration = _positiveOrNull(json['duration_ms']);
    if (input == 0 && output == 0 && total == 0 && ttft == null) return null;

    final context = json['context'];
    final contextJson = context is Map
        ? Map<String, dynamic>.from(context)
        : const <String, dynamic>{};
    return SnRunUsage(
      inputTokens: input,
      cachedInputTokens: _usageInt(json['cached_input_tokens']),
      cacheWriteTokens: _usageInt(json['cache_write_tokens']),
      cacheHitPercent: _usageDouble(json['cache_hit_percent']),
      outputTokens: output,
      reasoningTokens: _usageInt(json['reasoning_tokens']),
      totalTokens: total == 0 ? input + output : total,
      rounds: _usageInt(json['rounds']),
      ttftMs: ttft,
      durationMs: duration,
      contextUsedTokens: _positiveOrNull(contextJson['used_tokens']),
      contextWindowTokens: _positiveOrNull(contextJson['window_tokens']),
      contextUsedRatio: _usageDouble(contextJson['used_ratio']),
    );
  }

  /// Reads per-turn metadata persisted on an assistant message by LightBeam's
  /// `turnMessageMetadata` (`usage`, `ttft_ms`, `duration_ms`, `cache_hit_percent`).
  static SnRunUsage? fromMessageMetadata(Map<String, dynamic> meta) {
    final rawUsage = meta['usage'];
    final usageJson = rawUsage is Map
        ? Map<String, dynamic>.from(rawUsage)
        : <String, dynamic>{};
    final ttft = _nonNegativeIntOrNull(meta['ttft_ms']);
    final duration = _positiveOrNull(meta['duration_ms']);
    final cachePct = _usageDouble(meta['cache_hit_percent']);
    if (usageJson.isEmpty && ttft == null && duration == null) return null;
    final merged = <String, dynamic>{
      ...usageJson,
      'ttft_ms': ?ttft,
      'duration_ms': ?duration,
      if (cachePct != null && usageJson['cache_hit_percent'] == null)
        'cache_hit_percent': cachePct,
    };
    return fromJson(merged);
  }
}

/// The token total across every run in one conversation
/// (`GET /persona/conversations/:id/usage`).
@immutable
class SnConversationUsage {
  const SnConversationUsage({
    required this.runs,
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    this.cachedInputTokens = 0,
    this.cacheWriteTokens = 0,
    this.cacheHitPercent,
    this.reasoningTokens = 0,
    this.peakContextUsedTokens,
    this.contextWindowTokens,
  });

  /// Runs that recorded usage; runs the provider reported nothing for are not
  /// counted, so this can be smaller than the conversation's run count.
  final int runs;

  final int inputTokens;
  final int cachedInputTokens;
  final int cacheWriteTokens;
  final double? cacheHitPercent;
  final int outputTokens;
  final int reasoningTokens;
  final int totalTokens;

  /// The fullest single prompt any run in the conversation sent.
  final int? peakContextUsedTokens;

  /// The largest resolved window seen across the conversation's runs.
  final int? contextWindowTokens;

  factory SnConversationUsage.fromJson(Map<String, dynamic> json) =>
      SnConversationUsage(
        runs: _usageInt(json['runs']),
        inputTokens: _usageInt(json['input_tokens']),
        cachedInputTokens: _usageInt(json['cached_input_tokens']),
        cacheWriteTokens: _usageInt(json['cache_write_tokens']),
        cacheHitPercent: _usageDouble(json['cache_hit_percent']),
        outputTokens: _usageInt(json['output_tokens']),
        reasoningTokens: _usageInt(json['reasoning_tokens']),
        totalTokens: _usageInt(json['total_tokens']),
        peakContextUsedTokens: _positiveOrNull(
          json['peak_context_used_tokens'],
        ),
        contextWindowTokens: _positiveOrNull(json['context_window_tokens']),
      );
}

int _usageInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw?.toString() ?? '') ?? 0;
}

double? _usageDouble(dynamic raw) {
  if (raw is num) return raw.toDouble();
  if (raw is String) return double.tryParse(raw.trim());
  return null;
}

int? _nonNegativeIntOrNull(dynamic raw) {
  if (raw == null) return null;
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num) {
    final v = raw.toInt();
    return v >= 0 ? v : null;
  }
  final parsed = int.tryParse(raw.toString().trim());
  return parsed != null && parsed >= 0 ? parsed : null;
}

int? _positiveOrNull(dynamic raw) {
  final value = _usageInt(raw);
  return value > 0 ? value : null;
}

/// Reads a counter out of a small JSON envelope (`{"deleted": n}`), treating
/// anything missing or unparseable as none.
int _intField(dynamic data, String key) {
  if (data is! Map) return 0;
  return _usageInt(data[key]);
}

// ---------------------------------------------------------------------------
// Run events — the `POST /persona/conversations/:id/runs` SSE grammar
// ---------------------------------------------------------------------------

/// One event of a streamed or durable assistant turn.
sealed class PersonalityRunEvent {
  const PersonalityRunEvent();
}

/// Client-side marker emitted when the server accepts an async run, before
/// event tailing begins. Not a wire event.
class PersonalityRunStarted extends PersonalityRunEvent {
  const PersonalityRunStarted(this.runId);
  final String runId;
}

class PersonalityRunAttemptStarted extends PersonalityRunEvent {
  const PersonalityRunAttemptStarted(this.attempt);
  final int attempt;
}

class PersonalityMessageDelta extends PersonalityRunEvent {
  const PersonalityMessageDelta(this.delta);
  final String delta;
}

class PersonalityReasoningDelta extends PersonalityRunEvent {
  const PersonalityReasoningDelta(this.delta);
  final String delta;
}

class PersonalityToolCallStarted extends PersonalityRunEvent {
  const PersonalityToolCallStarted({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final Map<String, dynamic> arguments;
}

/// The run paused on a client-owned tool call: this device must execute the
/// tool and resume the run with the result (POST
/// /conversations/:id/runs/:runId/tool-results).
class PersonalityToolCallClient extends PersonalityRunEvent {
  const PersonalityToolCallClient({
    required this.runId,
    this.jobId = '',
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String runId;
  final String jobId;
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
}

class PersonalityToolCallCompleted extends PersonalityRunEvent {
  const PersonalityToolCallCompleted({
    this.runId = '',
    this.jobId = '',
    required this.id,
    required this.name,
    required this.arguments,
    required this.result,
  });

  final String runId;
  final String jobId;
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
  final String result;
}

class PersonalityToolCallInterrupted extends PersonalityRunEvent {
  const PersonalityToolCallInterrupted({
    required this.runId,
    required this.jobId,
    required this.id,
    required this.name,
    required this.error,
  });

  final String runId;
  final String jobId;
  final String id;
  final String name;
  final String error;
}

/// Live output from a server or user-node tool (stdout/stderr/log lines).
class PersonalityToolOutput extends PersonalityRunEvent {
  const PersonalityToolOutput({
    required this.runId,
    required this.jobId,
    required this.stream,
    required this.delta,
  });

  final String runId;
  final String jobId;
  final String stream;
  final String delta;
}

/// A user-node tool wants approval before it runs.
class PersonalityToolApprovalRequired extends PersonalityRunEvent {
  const PersonalityToolApprovalRequired({
    required this.runId,
    required this.jobId,
    required this.id,
    required this.name,
    required this.arguments,
    this.reason = '',
  });

  final String runId;
  final String jobId;
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
  final String reason;
}

/// A durable job paused for human input. For `kind == question`, [request]
/// carries the normalized `ask_user` questions. A cloud loop-limit pause
/// carries `kind == continue_required` and no `jobId`.
class PersonalityRunAwaitingInput extends PersonalityRunEvent {
  const PersonalityRunAwaitingInput({
    required this.runId,
    required this.jobId,
    required this.kind,
    this.request,
  });

  final String runId;
  final String jobId;
  final String kind;
  final Map<String, dynamic>? request;
}

/// A manually continued run was accepted and resumed with a fresh budget.
class PersonalityRunContinued extends PersonalityRunEvent {
  const PersonalityRunContinued({required this.runId, this.turnBaseline = 0});

  final String runId;
  final int turnBaseline;
}

/// The persisted assistant text; the authoritative version of the deltas.
class PersonalityRunCompleted extends PersonalityRunEvent {
  const PersonalityRunCompleted(this.content, {this.messageId = ''});
  final String content;
  final String messageId;
}

/// What the finished run spent, reported after its text.
///
/// `message.completed` carries the assistant text and `run.completed` follows
/// with the run's token usage, so this is the last event of a successful turn.
class PersonalityUsageReported extends PersonalityRunEvent {
  const PersonalityUsageReported(this.usage, {this.runId = ''});
  final SnRunUsage usage;
  final String runId;
}

class PersonalityRunFailed extends PersonalityRunEvent {
  const PersonalityRunFailed(this.error);
  final String error;
}

class PersonalityRunCanceled extends PersonalityRunEvent {
  const PersonalityRunCanceled({required this.runId});
  final String runId;
}

/// A Personality request failed; [message] is server-authored when available.
class PersonalityException implements Exception {
  const PersonalityException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A short, user-facing message for a failed Personality request.
String personalityErrorMessage(Object error) {
  if (error is PersonalityException) return error.message;
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['message'] != null) {
      return data['message'].toString();
    }
    return error.message ?? error.toString();
  }
  return error.toString();
}

const kAIAuthorizationRequiredCode = 'AI_AUTHORIZATION_REQUIRED';
const kDefaultAITermsUrl = 'https://solsynth.dev/terms/user-agreement';

/// Metadata carried by the server's AI authorization error, or null when the
/// error is something else.
Map<String, dynamic>? aiAuthorizationErrorMeta(Object error) {
  if (error is! DioException) return null;
  final data = error.response?.data;
  if (data is! Map || data['code'] != kAIAuthorizationRequiredCode) {
    return null;
  }
  final meta = data['meta'];
  return meta is Map
      ? Map<String, dynamic>.from(meta)
      : const <String, dynamic>{};
}

bool isAIAuthorizationRequired(Object error) =>
    aiAuthorizationErrorMeta(error) != null;

/// Whether [error] is Solar Network refusing the request itself: no session,
/// an expired one, or an account without the right to what was asked for.
///
/// The distinction matters to the UI. A refused request is not a hiccup the
/// user can retry past, so the surfaces show an unauthorized status — with the
/// sign-in — instead of an error banner over a dead composer. The AI
/// authorization error is a different gate: the account is signed in and the
/// client prompts for Persona's OAuth grant instead.
bool isPersonalityUnauthorized(Object error) {
  if (error is DioException) {
    if (isAIAuthorizationRequired(error)) return false;
    final status = error.response?.statusCode;
    return status == 401 || status == 403;
  }
  return false;
}

/// One frame of a durable run SSE stream, with its global cursor id and the
/// typed event the UI understands (null for machine-only events).
@immutable
class PersonalityRunEventRecord {
  const PersonalityRunEventRecord({
    this.id,
    required this.type,
    required this.data,
    this.event,
  });

  final int? id;
  final String type;
  final Map<String, dynamic> data;
  final PersonalityRunEvent? event;
}

String _rawToString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  if (value is Map || value is List) {
    try {
      return jsonEncode(value);
    } catch (_) {
      return value.toString();
    }
  }
  return value.toString();
}

PersonalityRunEvent? _eventFromRecord(
  String? event,
  Map<String, dynamic> json,
) {
  switch (event) {
    case 'run.attempt_started':
      final attempt = json['attempt'];
      final value = attempt is int
          ? attempt
          : int.tryParse(attempt?.toString() ?? '');
      return value == null ? null : PersonalityRunAttemptStarted(value);
    case 'message.delta':
      final delta = json['delta'];
      return delta is String && delta.isNotEmpty
          ? PersonalityMessageDelta(delta)
          : null;
    case 'reasoning.delta':
      final delta = json['delta'];
      return delta is String && delta.isNotEmpty
          ? PersonalityReasoningDelta(delta)
          : null;
    case 'tool_call.delta':
      final name = json['name'];
      if (name is! String || name.isEmpty) return null;
      return PersonalityToolCallStarted(
        id: json['id']?.toString() ?? '',
        name: name,
        arguments: parsePersonalityToolArguments(json['arguments']),
      );
    case 'tool_call.client':
      final name = json['name'];
      final id = json['id']?.toString() ?? '';
      final runId = json['run_id']?.toString() ?? '';
      if (name is! String || name.isEmpty || id.isEmpty || runId.isEmpty) {
        return null;
      }
      return PersonalityToolCallClient(
        runId: runId,
        jobId: json['job_id']?.toString() ?? '',
        id: id,
        name: name,
        arguments: parsePersonalityToolArguments(json['arguments']),
      );
    case 'tool_call.approval_required':
      final name = json['name'];
      final id = json['id']?.toString() ?? '';
      final runId = json['run_id']?.toString() ?? '';
      final jobId = json['job_id']?.toString() ?? '';
      if (name is! String || name.isEmpty || id.isEmpty || jobId.isEmpty) {
        return null;
      }
      return PersonalityToolApprovalRequired(
        runId: runId,
        jobId: jobId,
        id: id,
        name: name,
        arguments: parsePersonalityToolArguments(json['arguments']),
        reason: json['reason']?.toString() ?? '',
      );
    case 'tool_call.output':
      final delta = json['delta'];
      if (delta is! String || delta.isEmpty) return null;
      return PersonalityToolOutput(
        runId: json['run_id']?.toString() ?? '',
        jobId: json['job_id']?.toString() ?? '',
        stream: json['stream']?.toString() ?? 'log',
        delta: delta,
      );
    case 'tool_call.completed':
      final name = json['name'];
      final result = json['result'];
      if (name is! String || name.isEmpty || result == null) return null;
      return PersonalityToolCallCompleted(
        runId: json['run_id']?.toString() ?? '',
        jobId: json['job_id']?.toString() ?? '',
        id: json['id']?.toString() ?? '',
        name: name,
        arguments: parsePersonalityToolArguments(json['arguments']),
        result: _rawToString(result),
      );
    case 'tool_call.interrupted':
      final name = json['name'];
      if (name is! String || name.isEmpty) return null;
      return PersonalityToolCallInterrupted(
        runId: json['run_id']?.toString() ?? '',
        jobId: json['job_id']?.toString() ?? '',
        id: json['id']?.toString() ?? '',
        name: name,
        error: json['error']?.toString() ?? 'tool interrupted',
      );
    case 'run.awaiting_input':
      final kind = json['kind']?.toString() ?? '';
      final jobId = json['job_id']?.toString() ?? '';
      final continueRequired = kind == 'continue_required';
      if (kind.isEmpty || (!continueRequired && jobId.isEmpty)) return null;
      final rawRequest = json['request'];
      final request = rawRequest is Map
          ? Map<String, dynamic>.from(rawRequest)
          : null;
      return PersonalityRunAwaitingInput(
        runId: json['run_id']?.toString() ?? '',
        jobId: jobId,
        kind: kind,
        request: request,
      );
    case 'run.continued':
      return PersonalityRunContinued(
        runId: json['run_id']?.toString() ?? '',
        turnBaseline:
            int.tryParse(json['turn_baseline']?.toString() ?? '') ?? 0,
      );
    case 'message.completed':
      final content = json['content'];
      if (content is! String || content.trim().isEmpty) return null;
      return PersonalityRunCompleted(
        content.trim(),
        messageId: json['message_id']?.toString() ?? '',
      );
    case 'run.completed':
      final usage = SnRunUsage.fromJson(json['usage']);
      return usage == null
          ? null
          : PersonalityUsageReported(
              usage,
              runId: json['run_id']?.toString().trim() ?? '',
            );
    case 'run.failed':
      final error = json['error'];
      return PersonalityRunFailed(
        error is String && error.isNotEmpty
            ? error
            : 'Conversation run failed.',
      );
    case 'run.canceled':
      return PersonalityRunCanceled(runId: json['run_id']?.toString() ?? '');
    default:
      return null;
  }
}

/// Parses `text/event-stream` bytes into cursor-aware records.
///
/// Unknown events and malformed payloads are dropped from the typed stream but
/// still returned as records so a tailing client can advance its cursor and
/// recognise terminal events.
Stream<PersonalityRunEventRecord> parsePersonalityRunEventRecords(
  Stream<List<int>> bytes,
) async* {
  String? eventName;
  int? eventId;
  final dataLines = <String>[];

  PersonalityRunEventRecord? dispatch() {
    final type = eventName;
    final id = eventId;
    eventName = null;
    eventId = null;
    if (dataLines.isEmpty) return null;
    final payload = dataLines.join('\n');
    dataLines.clear();
    if (type == null || type.isEmpty) return null;

    dynamic decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final json = Map<String, dynamic>.from(decoded);
    return PersonalityRunEventRecord(
      id: id,
      type: type,
      data: json,
      event: _eventFromRecord(type, json),
    );
  }

  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      final record = dispatch();
      if (record != null) yield record;
      continue;
    }
    if (line.startsWith(':')) continue; // ping / comment
    if (line.startsWith('id:')) {
      final raw = line.substring(3).trim();
      eventId = int.tryParse(raw);
      continue;
    }
    if (line.startsWith('event:')) {
      eventName = line.substring(6).trim();
      continue;
    }
    if (line.startsWith('data:')) {
      dataLines.add(line.substring(5).trim());
    }
  }

  final trailing = dispatch();
  if (trailing != null) yield trailing;
}

/// Parses the run endpoint's `text/event-stream` framing into typed events.
Stream<PersonalityRunEvent> parsePersonalityRunEvents(
  Stream<List<int>> bytes,
) async* {
  await for (final record in parsePersonalityRunEventRecords(bytes)) {
    final event = record.event;
    if (event != null) yield event;
  }
}

/// Tool arguments arrive either as a JSON object or as a JSON string.
Map<String, dynamic> parsePersonalityToolArguments(dynamic raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Malformed arguments: keep the trace visible without failing the turn.
    }
  }
  return const {};
}

// ---------------------------------------------------------------------------
// Client
// ---------------------------------------------------------------------------

// `personalityApiProvider` (the PersonalityApi instance) and
// `personalityApiClientProvider` (the authenticated Dio) live in
// `lib/personality/personality_network.dart`.

@riverpod
Future<List<SnPersonalityAgent>> personalityAgents(Ref ref) async {
  final dio = ref.read(personalityApiClientProvider);
  final resp = await dio.get('/persona/agents');
  final data = resp.data;
  if (data is List) {
    return [
      for (final e in data)
        SnPersonalityAgent.fromJson(e as Map<String, dynamic>),
    ];
  }
  return const [];
}

/// The account's threads, newest first.
@riverpod
Future<List<SnPersonalityConversation>> personalityConversations(Ref ref) {
  return ref.watch(personalityApiProvider).listConversations();
}

/// The account's conversation groups, ordered by name.
@riverpod
Future<List<SnConversationGroup>> personalityConversationGroups(Ref ref) {
  return ref.watch(personalityApiProvider).listConversationGroups();
}

/// The account's personality threads and messages, plus the run stream that
/// drives one assistant turn.
class PersonalityApi {
  const PersonalityApi(this._client);

  final Dio _client;

  /// A copy of the API client with streaming timeouts disabled: a run may idle
  /// for minutes between deltas while a tool executes.
  Dio _streamClient() {
    final dio = Dio(
      _client.options.copyWith(
        receiveTimeout: Duration.zero,
        sendTimeout: Duration.zero,
      ),
    );
    dio.interceptors.addAll(_client.interceptors);
    return dio;
  }

  Future<List<SnPersonalityConversation>> listConversations({
    int take = 50,
    int offset = 0,
    String? agentId,
    String? kind,
  }) async {
    final resp = await _client.get(
      '/persona/conversations',
      queryParameters: {
        'take': take,
        'offset': offset,
        if (agentId != null && agentId.trim().isNotEmpty)
          'agent_id': agentId.trim(),
        if (kind != null && kind.trim().isNotEmpty) 'kind': kind.trim(),
      },
    );
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final e in data.whereType<Map>())
        SnPersonalityConversation.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// Resolves (creating on first use) the account's persistent main
  /// conversation for [agentId]. The returned thread is an ordinary
  /// conversation with `kind == 'main'`.
  Future<SnPersonalityConversation> resolveMainConversation(
    String agentId,
  ) async {
    final resp = await _client.post(
      '/persona/conversations',
      data: {'agent_id': agentId, 'kind': 'main', 'title': ''},
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Main conversation returned no thread.');
    }
    final conversation = SnPersonalityConversation.fromJson(
      Map<String, dynamic>.from(data),
    );
    if (conversation.id.isEmpty) {
      throw const PersonalityException('Main conversation returned no id.');
    }
    return conversation;
  }

  /// Messages of one thread, ordered by sequence ascending.
  Future<List<SnPersonalityMessage>> listMessages(
    String conversationId, {
    int take = 200,
    int offset = 0,
  }) async {
    final resp = await _client.get(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/messages',
      queryParameters: {'take': take, 'offset': offset},
    );
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final e in data.whereType<Map>())
        SnPersonalityMessage.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  Future<String> createConversation({
    required String agentId,
    String title = '',
  }) async {
    final resp = await _client.post(
      '/persona/conversations',
      data: {'agent_id': agentId, 'title': title},
    );
    final data = resp.data;
    final id = data is Map ? data['id']?.toString() : null;
    if (id == null || id.isEmpty) {
      throw const PersonalityException('Conversation creation returned no id.');
    }
    return id;
  }

  /// Deletes one thread, and with it its messages and runs. What the agent
  /// learned from it stays in the memory store — removing memories is its own
  /// explicit action.
  Future<void> deleteConversation(String id) async {
    await _client.delete('/persona/conversations/${Uri.encodeComponent(id)}');
  }

  /// Deletes many threads in one call, returning how many were removed.
  ///
  /// Ids are trimmed, de-duplicated and capped by the server; ids that are not
  /// the account's live threads are skipped rather than failing the call, so
  /// the count is what actually went.
  Future<int> deleteConversations(List<String> ids) async {
    final resp = await _client.post(
      '/persona/conversations/batch-delete',
      data: {'ids': ids},
    );
    return _intField(resp.data, 'deleted');
  }

  /// Moves [ids] into [groupId], or clears their membership when it is null.
  /// Returns how many rows were assigned or cleared.
  Future<int> setConversationGroup(List<String> ids, String? groupId) async {
    final resp = await _client.post(
      '/persona/conversations/group',
      data: {'ids': ids, 'group_id': groupId ?? ''},
    );
    return _intField(resp.data, 'updated');
  }

  /// The account's conversation groups, ordered by name.
  Future<List<SnConversationGroup>> listConversationGroups() async {
    final resp = await _client.get('/persona/conversation-groups');
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final e in data.whereType<Map>())
        SnConversationGroup.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// Creates a group the account owns.
  Future<SnConversationGroup> createConversationGroup({
    required String name,
    String description = '',
  }) async {
    final resp = await _client.post(
      '/persona/conversation-groups',
      data: {'name': name, 'description': description},
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Group creation returned no group.');
    }
    return SnConversationGroup.fromJson(Map<String, dynamic>.from(data));
  }

  /// Renames a group, replaces its description, and/or archives it. Omitted
  /// fields are left alone; the server needs at least one of them.
  Future<SnConversationGroup> updateConversationGroup(
    String id, {
    String? name,
    String? description,
    bool? archived,
  }) async {
    final resp = await _client.patch(
      '/persona/conversation-groups/${Uri.encodeComponent(id)}',
      data: {'name': ?name, 'description': ?description, 'archived': ?archived},
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Group update returned no group.');
    }
    return SnConversationGroup.fromJson(Map<String, dynamic>.from(data));
  }

  /// Deletes a group. Its threads survive and become ungrouped, and the
  /// retention the group granted is released.
  Future<void> deleteConversationGroup(String id) async {
    await _client.delete(
      '/persona/conversation-groups/${Uri.encodeComponent(id)}',
    );
  }

  /// Starts one assistant turn and relays its streamed events. [cancelToken]
  /// aborts the turn; the caller keeps whatever text already arrived.
  ///
  /// [context] is system prompt text the caller contributes for this run:
  /// the server appends it after the agent's own prompt, so a client-side
  /// capability can say what its tools mean without the deployment having to
  /// know about it. [clientSkills] names the capabilities the caller could
  /// still load, so the server's `list_skills` can offer them beside its own.
  ///
  /// [overrides] names the server-owned tools the caller has replaced. The
  /// server leaves its own copies out of the tool list and stops advertising
  /// the skills they belong to, so the model is offered one tool per job.
  ///
  /// [inputParts] carries text the caller contributes as a message part — a
  /// pasted document the model should read under its own name — alongside the
  /// drive files in [attachmentIds].
  ///
  /// [reasoningEffort] and [disableReasoning] are the run's reasoning
  /// controls, mirroring the OpenAI-compatible shape the providers accept:
  /// the effort is forwarded verbatim and [disableReasoning] turns the
  /// provider's thinking mode off, which wins over any effort. Both are read
  /// when the run starts, so a client that cares states them on every run.
  ///
  /// [disableReasoning] is tri-state. Null leaves the agent's own setting in
  /// charge — the model's default, as the composer's unlit pill promises;
  /// false re-enables reasoning an agent ships with it disabled, which is what
  /// an explicit effort level asks for; true turns thinking off outright.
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
    final selectedModel = model?.trim() ?? '';
    final response = await _streamClient().post<ResponseBody>(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs',
      data: {
        'message': message,
        // Async by default: the server accepts the run with a durable winner
        // and we tail its persisted events. Older deployments that answer this
        // request with an event stream are still accepted directly below.
        'stream': false,
        if (attachmentIds.isNotEmpty) 'attachment_ids': attachmentIds,
        if (inputParts.isNotEmpty)
          'input_parts': [for (final part in inputParts) part.toJson()],
        if (clientTools.isNotEmpty)
          'client_tools': [for (final tool in clientTools) tool.toOpenAiTool()],
        if (clientSkills.isNotEmpty)
          'client_skills': [for (final skill in clientSkills) skill.toJson()],
        if (overrides.isNotEmpty) 'overrides': overrides,
        if (context.isNotEmpty) 'context': context,
        if (selectedModel.isNotEmpty) 'model': selectedModel,
        if (reasoningEffort != null && reasoningEffort.trim().isNotEmpty)
          'reasoning_effort': reasoningEffort.trim(),
        'disable_reasoning': ?disableReasoning,
      },
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: Duration.zero,
        sendTimeout: Duration.zero,
        headers: {'Accept': 'text/event-stream, application/json'},
      ),
    );

    final body = response.data;
    if (body == null) {
      throw const PersonalityException('Conversation run unavailable.');
    }
    final contentType =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    if (contentType.contains('text/event-stream')) {
      yield* parsePersonalityRunEvents(body.stream.cast<List<int>>());
      return;
    }

    final bytes = <int>[];
    await for (final chunk in body.stream) {
      bytes.addAll(chunk);
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const PersonalityException('Invalid run response.');
    }
    if (decoded is! Map) {
      throw const PersonalityException('Invalid run response.');
    }
    final submitted = SnSubmittedRun.fromJson(
      Map<String, dynamic>.from(decoded),
    );
    if (submitted.runId.isEmpty) {
      throw const PersonalityException('Run submission returned no run id.');
    }
    yield PersonalityRunStarted(submitted.runId);
    yield* _tailRun(
      conversationId: conversationId,
      runId: submitted.runId,
      cancelToken: cancelToken,
    );
  }

  /// Tails a run's persisted events starting after [afterId]. Reconnects with
  /// `Last-Event-ID`/`after` after a dropped connection and finishes once the
  /// run reaches a terminal status.
  Stream<PersonalityRunEvent> watchRunEvents({
    required String conversationId,
    required String runId,
    int afterId = 0,
    CancelToken? cancelToken,
  }) => _tailRun(
    conversationId: conversationId,
    runId: runId,
    afterId: afterId,
    cancelToken: cancelToken,
  );

  Stream<PersonalityRunEvent> _tailRun({
    required String conversationId,
    required String runId,
    int afterId = 0,
    CancelToken? cancelToken,
  }) async* {
    var cursor = afterId;
    var attempts = 0;
    while (true) {
      if (cancelToken?.isCancelled ?? false) return;
      try {
        final response = await _streamClient().get<ResponseBody>(
          '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
          '${Uri.encodeComponent(runId)}/events',
          queryParameters: {if (cursor > 0) 'after': '$cursor'},
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            receiveTimeout: Duration.zero,
            sendTimeout: Duration.zero,
            headers: {
              'Accept': 'text/event-stream',
              if (cursor > 0) 'Last-Event-ID': '$cursor',
            },
          ),
        );
        final body = response.data;
        if (body == null) {
          throw const PersonalityException('Run event stream unavailable.');
        }
        var terminal = false;
        await for (final record in parsePersonalityRunEventRecords(
          body.stream.cast<List<int>>(),
        )) {
          if (record.id != null && record.id! > cursor) cursor = record.id!;
          final event = record.event;
          if (event != null) yield event;
          if (_isTerminalRunEvent(record.type)) terminal = true;
        }
        if (terminal) return;
        final run = await getRun(
          conversationId,
          runId,
          cancelToken: cancelToken,
        );
        if (run.isTerminal) return;
      } catch (error) {
        if (cancelToken?.isCancelled ?? false) return;
        if (error is DioException && error.type == DioExceptionType.cancel) {
          return;
        }
        if (isPersonalityUnauthorized(error)) rethrow;
        if (error is DioException) {
          final status = error.response?.statusCode;
          if (status == 404 || status == 410) rethrow;
        }
        if (attempts > 30) rethrow;
      }
      attempts++;
      if (attempts > 30) {
        throw const PersonalityException(
          'Lost the connection to the run event stream.',
        );
      }
      final delayMs = 250 * (attempts.clamp(1, 4));
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
  }

  bool _isTerminalRunEvent(String type) =>
      type == 'run.completed' || type == 'run.failed' || type == 'run.canceled';

  /// The conversation's token total, summed from every run in it.
  ///
  /// Cheaper and more consistent than walking the run list: the server totals
  /// the stored per-run usage, so the number never re-prices history against
  /// today's provider configuration.
  Future<SnConversationUsage> conversationUsage(String conversationId) async {
    final resp = await _client.get(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/usage',
    );
    final data = resp.data;
    if (data is! Map) {
      return const SnConversationUsage(
        runs: 0,
        inputTokens: 0,
        outputTokens: 0,
        totalTokens: 0,
      );
    }
    return SnConversationUsage.fromJson(Map<String, dynamic>.from(data));
  }

  /// Resumes a streamed run paused on a client-owned tool call. The result
  /// string is persisted as a tool message and replayed on the run stream
  /// (`tool_call.completed`) exactly like a server tool result.
  ///
  /// [clientTools] are definitions to add to the run before it continues: what
  /// a call to `load_skill` just made callable. The server keeps
  /// them for the rest of the run, so a capability the model loaded mid-turn
  /// is usable in the same turn instead of only from the next message.
  ///
  /// [overrides] carries the same addition for the server tools a newly loaded
  /// plugin replaces: its tools are on the run from here, so the server's own
  /// copies have to leave it in the same step.
  Future<void> submitClientToolResult({
    required String conversationId,
    required String runId,
    required String toolCallId,
    required String result,
    List<SnLocalTool> clientTools = const [],
    List<String> overrides = const [],
  }) async {
    await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
      '${Uri.encodeComponent(runId)}/tool-results',
      data: {
        'tool_call_id': toolCallId,
        'result': result,
        if (clientTools.isNotEmpty)
          'client_tools': [for (final tool in clientTools) tool.toOpenAiTool()],
        if (overrides.isNotEmpty) 'overrides': overrides,
      },
    );
  }

  /// Reads one run's current state (used for polling and reconnect checks).
  Future<SnConversationRun> getRun(
    String conversationId,
    String runId, {
    CancelToken? cancelToken,
  }) async {
    final resp = await _client.get(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
      '${Uri.encodeComponent(runId)}',
      cancelToken: cancelToken,
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid run response.');
    }
    return SnConversationRun.fromJson(Map<String, dynamic>.from(data));
  }

  /// Requests cancellation of a run. The server persists the cancellation and
  /// emits `run.canceled`; the caller can keep watching the event stream until
  /// that event drains.
  Future<void> cancelRun(String conversationId, String runId) async {
    await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
      '${Uri.encodeComponent(runId)}/cancel',
    );
  }

  /// Resumes a run parked in `awaiting_input` by the cloud event-loop limit,
  /// granting a fresh turn and duration window. The active event stream
  /// continues to deliver the resumed run's events.
  Future<void> continueRun(String conversationId, String runId) async {
    await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
      '${Uri.encodeComponent(runId)}/continue',
    );
  }

  /// Answers a durable `ask_user` job. Replaying the same answers is
  /// idempotent; a conflicting replay surfaces the server error.
  Future<void> answerRunJob({
    required String conversationId,
    required String runId,
    required String jobId,
    required List<SnAskUserAnswer> answers,
  }) async {
    await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
      '${Uri.encodeComponent(runId)}/jobs/${Uri.encodeComponent(jobId)}/answer',
      data: {
        'answers': [for (final answer in answers) answer.toJson()],
      },
    );
  }

  /// Approves or denies a node tool job awaiting human approval.
  Future<void> decideRunJob({
    required String conversationId,
    required String runId,
    required String jobId,
    required bool approved,
    String reason = '',
  }) async {
    await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/runs/'
      '${Uri.encodeComponent(runId)}/jobs/${Uri.encodeComponent(jobId)}/decision',
      data: {
        'approved': approved,
        if (reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
  }

  /// The conversation's context budget, structured checkpoint and token
  /// breakdown for diagnostics.
  Future<SnConversationContext> conversationContext(
    String conversationId,
  ) async {
    final resp = await _client.get(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/context',
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid context response.');
    }
    return SnConversationContext.fromJson(Map<String, dynamic>.from(data));
  }

  /// Asks the server to compact the thread's context now, optionally keeping
  /// [keepRecent] messages or steering the summary with [instructions].
  Future<SnCompactConversationResult> compactConversation(
    String conversationId, {
    int? keepRecent,
    String? instructions,
  }) async {
    final trimmed = instructions?.trim() ?? '';
    final body = <String, dynamic>{
      'keep_recent': ?keepRecent,
      if (trimmed.isNotEmpty) 'instructions': trimmed,
    };
    final resp = await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/compact',
      data: body.isEmpty ? null : body,
    );
    final data = resp.data;
    if (data is Map) {
      return SnCompactConversationResult.fromJson(
        Map<String, dynamic>.from(data),
      );
    }
    return const SnCompactConversationResult();
  }

  /// Non-destructively shakes heavy payloads (tool results, attachments,
  /// reasoning traces) from model replay while preserving chat history.
  Future<SnShakeConversationResult> shakeConversation(
    String conversationId, {
    int? keepRecent,
    bool? shakeToolResults,
    bool? shakeAttachments,
    bool? shakeReasoning,
    int? toolResultMinBytes,
  }) async {
    final body = <String, dynamic>{
      'keep_recent': ?keepRecent,
      'shake_tool_results': ?shakeToolResults,
      'shake_attachments': ?shakeAttachments,
      'shake_reasoning': ?shakeReasoning,
      'tool_result_min_bytes': ?toolResultMinBytes,
    };
    final resp = await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/shake',
      data: body.isEmpty ? null : body,
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid shake response.');
    }
    return SnShakeConversationResult.fromJson(Map<String, dynamic>.from(data));
  }

  /// Forks an existing conversation into a new independent thread, optionally
  /// stopping at [upToMessageId] or [upToSequence] and overriding [title].
  Future<SnForkConversationResult> forkConversation(
    String conversationId, {
    String? upToMessageId,
    int? upToSequence,
    String? title,
    String? groupId,
  }) async {
    final trimmedMsg = upToMessageId?.trim() ?? '';
    final trimmedTitle = title?.trim() ?? '';
    final body = <String, dynamic>{
      if (trimmedMsg.isNotEmpty) 'up_to_message_id': trimmedMsg,
      'up_to_sequence': ?upToSequence,
      if (trimmedTitle.isNotEmpty) 'title': trimmedTitle,
      'group_id': ?groupId,
    };
    final resp = await _client.post(
      '/persona/conversations/${Uri.encodeComponent(conversationId)}/fork',
      data: body.isEmpty ? null : body,
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid fork response.');
    }
    return SnForkConversationResult.fromJson(Map<String, dynamic>.from(data));
  }

  /// Looks up the billed cost of a single run from the account's ledger.
  Future<SnRunCost?> runBillingCost(String runId) async {
    final id = runId.trim();
    if (id.isEmpty) return null;
    final resp = await _client.get(
      '/persona/billing/me/ledger',
      queryParameters: {'run_id': id, 'take': 1},
    );
    final data = resp.data;
    if (data is! List || data.isEmpty) return null;
    final first = data.first;
    if (first is! Map) return null;
    return SnRunCost.fromLedgerJson(Map<String, dynamic>.from(first));
  }

  /// Looks up recent billed run costs from the account's ledger, keyed by
  /// `run_id`, so persisted assistant replies can display their Golds cost.
  Future<Map<String, SnRunCost>> recentRunBillingCosts({int take = 50}) async {
    final resp = await _client.get(
      '/persona/billing/me/ledger',
      queryParameters: {'take': take},
    );
    final data = resp.data;
    if (data is! List) return const {};
    final costs = <String, SnRunCost>{};
    for (final entry in data.whereType<Map>()) {
      final cost = SnRunCost.fromLedgerJson(Map<String, dynamic>.from(entry));
      if (cost.runId.isNotEmpty) {
        costs.putIfAbsent(cost.runId, () => cost);
      }
    }
    return costs;
  }

  /// The account-wide inbox, or one agent's inbox when [agentId] is given.
  Future<SnAgentInbox> listAgentInbox({String? agentId}) async {
    final path = agentId == null || agentId.trim().isEmpty
        ? '/persona/agents/inbox'
        : '/persona/agents/${Uri.encodeComponent(agentId.trim())}/inbox';
    final resp = await _client.get(path);
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid inbox response.');
    }
    return SnAgentInbox.fromJson(Map<String, dynamic>.from(data));
  }

  Future<List<SnNotification>> listNotifications({
    bool unreadOnly = false,
    int take = 50,
    int offset = 0,
  }) async {
    final resp = await _client.get(
      '/persona/notifications',
      queryParameters: {
        'take': take,
        'offset': offset,
        if (unreadOnly) 'unread': 'true',
      },
    );
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnNotification.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  Future<SnNotification> markNotificationRead(String id) async {
    final resp = await _client.post(
      '/persona/notifications/${Uri.encodeComponent(id)}/read',
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid notification response.');
    }
    return SnNotification.fromJson(Map<String, dynamic>.from(data));
  }

  Future<SnNotificationPreference> notificationPreference() async {
    final resp = await _client.get('/persona/notifications/preference');
    final data = resp.data;
    if (data is! Map) return const SnNotificationPreference();
    return SnNotificationPreference.fromJson(Map<String, dynamic>.from(data));
  }

  Future<SnNotificationPreference> setNotificationPreference({
    bool? enabled,
    String? minPriority,
  }) async {
    final resp = await _client.put(
      '/persona/notifications/preference',
      data: {'enabled': ?enabled, 'min_priority': ?minPriority},
    );
    final data = resp.data;
    if (data is! Map) return const SnNotificationPreference();
    return SnNotificationPreference.fromJson(Map<String, dynamic>.from(data));
  }

  /// Creates a user-owned agent. [id] is optional and, when omitted, the
  /// server generates a `usr_` identifier.
  Future<SnPersonalityAgent> createAgent({
    String? id,
    required String name,
    String description = '',
    String systemPrompt = '',
    String? defaultModel,
    double? temperature,
    double? topP,
    int? maxCompletionTokens,
    int? chatMaxCompletionTokens,
    bool? disableThinking,
    List<String> abilities = const [],
    List<String> defaultSkills = const [],
    List<String> alwaysSkills = const [],
    List<String> defaultKnowledgeBases = const [],
    List<String> alwaysKnowledgeBases = const [],
    bool enabled = true,
  }) async {
    final resp = await _client.post(
      '/persona/agents',
      data: {
        if (id != null && id.trim().isNotEmpty) 'id': id.trim(),
        'name': name,
        'description': description,
        'system_prompt': systemPrompt,
        'default_model': ?defaultModel,
        'temperature': ?temperature,
        'top_p': ?topP,
        'max_completion_tokens': ?maxCompletionTokens,
        'chat_max_completion_tokens': ?chatMaxCompletionTokens,
        'disable_thinking': ?disableThinking,
        'abilities': abilities,
        'default_skills': defaultSkills,
        'always_skills': alwaysSkills,
        'default_knowledge_bases': defaultKnowledgeBases,
        'always_knowledge_bases': alwaysKnowledgeBases,
        'enabled': enabled,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Agent creation returned no agent.');
    }
    return SnPersonalityAgent.fromJson(Map<String, dynamic>.from(data));
  }

  /// PATCHes one agent. Only keys present in [patch] are sent; a null value
  /// explicitly clears a nullable field on the server.
  Future<SnPersonalityAgent> updateAgent(
    String id,
    Map<String, dynamic> patch,
  ) async {
    final resp = await _client.patch(
      '/persona/agents/${Uri.encodeComponent(id)}',
      data: patch,
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Agent update returned no agent.');
    }
    return SnPersonalityAgent.fromJson(Map<String, dynamic>.from(data));
  }

  /// Deletes one user-owned agent. System agents are refused by the server.
  Future<void> deleteAgent(String id) async {
    await _client.delete('/persona/agents/${Uri.encodeComponent(id)}');
  }

  /// Triggers an autonomous run for an agent configured with the autonomous
  /// ability. [threadId], [roomId], or [targetAccountId] selects the thread the
  /// run lands in.
  Future<SnSubmittedRun> triggerAutonomousRun(
    String agentId, {
    String threadId = '',
    String roomId = '',
    String targetAccountName = '',
    String targetAccountId = '',
    String prompt = '',
    String trigger = 'manual',
  }) async {
    final resp = await _client.post(
      '/persona/agents/${Uri.encodeComponent(agentId)}/autonomous-runs',
      data: {
        if (threadId.trim().isNotEmpty) 'thread_id': threadId.trim(),
        if (roomId.trim().isNotEmpty) 'room_id': roomId.trim(),
        if (targetAccountName.trim().isNotEmpty)
          'target_account_name': targetAccountName.trim(),
        if (targetAccountId.trim().isNotEmpty)
          'target_account_id': targetAccountId.trim(),
        if (prompt.trim().isNotEmpty) 'prompt': prompt.trim(),
        if (trigger.trim().isNotEmpty) 'trigger': trigger.trim(),
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid autonomous run response.');
    }
    return SnSubmittedRun.fromJson(Map<String, dynamic>.from(data));
  }

  /// Reports whether the server holds an active Solar Network OAuth token for
  /// server-side user skills.
  Future<SnSolarOAuthStatus> solarOAuthStatus() async {
    final resp = await _client.get('/persona/auth/oauth/status');
    final data = resp.data;
    if (data is! Map) return const SnSolarOAuthStatus();
    return SnSolarOAuthStatus.fromJson(Map<String, dynamic>.from(data));
  }

  /// Records the account's acceptance of the current Solar Network AI terms.
  Future<SnSolarOAuthStatus> acceptSolarOAuthTerms() async {
    final resp = await _client.post('/persona/auth/oauth/terms');
    final data = resp.data;
    if (data is! Map) return const SnSolarOAuthStatus();
    return SnSolarOAuthStatus.fromJson(Map<String, dynamic>.from(data));
  }

  /// Starts a server-side Solar Network OAuth PKCE flow and returns the
  /// authorization URL to open in the user's browser.
  Future<SnSolarOAuthStart> startSolarOAuth({
    String? redirectUri,
    List<String>? scopes,
  }) async {
    final resp = await _client.post(
      '/persona/auth/oauth/start',
      data: {
        if (redirectUri != null && redirectUri.trim().isNotEmpty)
          'redirect_uri': redirectUri.trim(),
        if (scopes != null && scopes.isNotEmpty) 'scopes': scopes,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid OAuth start response.');
    }
    return SnSolarOAuthStart.fromJson(Map<String, dynamic>.from(data));
  }

  /// Exchanges an authorization code + optional PKCE verifier directly on the
  /// server and saves the resulting token for server-side tools.
  Future<SnSolarOAuthStatus> exchangeSolarOAuthCode({
    required String code,
    String? codeVerifier,
    String? redirectUri,
  }) async {
    final resp = await _client.post(
      '/persona/auth/oauth/exchange',
      data: {
        'code': code.trim(),
        if (codeVerifier != null && codeVerifier.trim().isNotEmpty)
          'code_verifier': codeVerifier.trim(),
        if (redirectUri != null && redirectUri.trim().isNotEmpty)
          'redirect_uri': redirectUri.trim(),
      },
    );
    final data = resp.data;
    if (data is! Map) return const SnSolarOAuthStatus();
    return SnSolarOAuthStatus.fromJson(Map<String, dynamic>.from(data));
  }

  /// Disconnects and deletes the server's saved Solar Network OAuth token.
  Future<void> disconnectSolarOAuth() async {
    await _client.delete('/persona/auth/oauth');
  }

  /// Lists all configured external service connectors and their connection
  /// status for the signed-in account.
  Future<List<SnConnectorStatus>> listConnectorStatuses() async {
    final resp = await _client.get('/persona/connectors');
    final data = resp.data;
    final raw = data is Map ? data['connectors'] : data;
    if (raw is! List) return const [];
    return [
      for (final entry in raw.whereType<Map>())
        SnConnectorStatus.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Reads the connection status for one external service connector.
  Future<SnConnectorStatus> connectorStatus(String provider) async {
    final resp = await _client.get(
      '/persona/connectors/${Uri.encodeComponent(provider.trim())}/status',
    );
    final data = resp.data;
    if (data is! Map) {
      return SnConnectorStatus(provider: provider.trim());
    }
    return SnConnectorStatus.fromJson(Map<String, dynamic>.from(data));
  }

  /// Starts an OAuth authorization flow for one external service connector.
  Future<SnConnectorOAuthStart> startConnectorOAuth(
    String provider, {
    String? redirectUri,
    List<String>? scopes,
  }) async {
    final resp = await _client.post(
      '/persona/connectors/${Uri.encodeComponent(provider.trim())}/start',
      data: {
        if (redirectUri != null && redirectUri.trim().isNotEmpty)
          'redirect_uri': redirectUri.trim(),
        if (scopes != null && scopes.isNotEmpty) 'scopes': scopes,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid connector OAuth start response.');
    }
    return SnConnectorOAuthStart.fromJson(Map<String, dynamic>.from(data));
  }

  /// Connects an external service connector using a personal access token.
  Future<SnConnectorStatus> connectConnectorWithToken(
    String provider, {
    required String token,
  }) async {
    final resp = await _client.post(
      '/persona/connectors/${Uri.encodeComponent(provider.trim())}/token',
      data: {'token': token.trim()},
    );
    final data = resp.data;
    if (data is! Map) {
      return SnConnectorStatus(provider: provider.trim(), connected: true);
    }
    return SnConnectorStatus.fromJson(Map<String, dynamic>.from(data));
  }

  /// Disconnects a locally stored credential for one external connector.
  Future<SnConnectorStatus> disconnectConnector(String provider) async {
    final resp = await _client.delete(
      '/persona/connectors/${Uri.encodeComponent(provider.trim())}',
    );
    final data = resp.data;
    if (data is! Map) {
      return SnConnectorStatus(provider: provider.trim());
    }
    return SnConnectorStatus.fromJson(Map<String, dynamic>.from(data));
  }

  /// Reads the account's write-tool approval policy (`always_ask`,
  /// `auto_review`, or `always_allow`) and per-skill overrides.
  Future<SnToolApprovalPreference> toolApprovalPreference() async {
    final resp = await _client.get('/persona/tools/approval-preference');
    final data = resp.data;
    if (data is! Map) return const SnToolApprovalPreference();
    return SnToolApprovalPreference.fromJson(Map<String, dynamic>.from(data));
  }

  /// Updates the account's write-tool approval policy and per-skill overrides.
  Future<SnToolApprovalPreference> setToolApprovalPreference({
    required String mode,
    Map<String, String>? skillModes,
  }) async {
    final resp = await _client.put(
      '/persona/tools/approval-preference',
      data: {'mode': mode, 'skill_modes': ?skillModes},
    );
    final data = resp.data;
    if (data is! Map) {
      return SnToolApprovalPreference(
        mode: mode,
        skillModes: skillModes ?? const {},
      );
    }
    return SnToolApprovalPreference.fromJson(Map<String, dynamic>.from(data));
  }

  /// Reads the account's personalization consent flags.
  Future<SnPersonalizationPreference> personalizationPreference() async {
    final resp = await _client.get('/persona/profiles/personalization');
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid personalization response.');
    }
    return SnPersonalizationPreference.fromJson(
      Map<String, dynamic>.from(data),
    );
  }

  /// Updates the account's personalization consent. Omitted flags keep their
  /// stored value; disabling personalization also clears the deeper consents.
  Future<SnPersonalizationPreference> setPersonalizationPreference({
    bool? personalizationEnabled,
    bool? allowPosts,
    bool? allowChats,
    bool? allowEmail,
  }) async {
    final resp = await _client.put(
      '/persona/profiles/personalization',
      data: {
        'personalization_enabled': ?personalizationEnabled,
        'allow_posts': ?allowPosts,
        'allow_chats': ?allowChats,
        'allow_email': ?allowEmail,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid personalization response.');
    }
    return SnPersonalizationPreference.fromJson(
      Map<String, dynamic>.from(data),
    );
  }

  /// Lists the providers visible to the account, system and user-owned alike.
  Future<List<SnAiProvider>> listAiProviders() async {
    final resp = await _client.get('/persona/providers');
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnAiProvider.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Creates a user-owned custom provider. Requires `persona.providers.create`.
  Future<SnAiProvider> createAiProvider(Map<String, dynamic> input) async {
    final resp = await _client.post('/persona/providers', data: input);
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Provider creation returned no provider.',
      );
    }
    return SnAiProvider.fromJson(Map<String, dynamic>.from(data));
  }

  /// PATCHes one user-owned custom provider.
  Future<SnAiProvider> updateAiProvider(
    String id,
    Map<String, dynamic> patch,
  ) async {
    final resp = await _client.patch(
      '/persona/providers/${Uri.encodeComponent(id)}',
      data: patch,
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Provider update returned no provider.');
    }
    return SnAiProvider.fromJson(Map<String, dynamic>.from(data));
  }

  /// Deletes a user-owned custom provider.
  Future<void> deleteAiProvider(String id) async {
    await _client.delete('/persona/providers/${Uri.encodeComponent(id)}');
  }

  /// Probes a provider's `/models` endpoint and persists the discovered models.
  Future<SnAiProvider> discoverAiProviderModels(
    String id, {
    bool refreshPricing = false,
  }) async {
    final resp = await _client.post(
      '/persona/providers/${Uri.encodeComponent(id)}/discover',
      queryParameters: {if (refreshPricing) 'refresh_pricing': 'true'},
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Provider model discovery returned no provider.',
      );
    }
    return SnAiProvider.fromJson(Map<String, dynamic>.from(data));
  }

  /// The fixed-endpoint providers that accept bring-your-own-key keys.
  Future<List<SnByokPreset>> byokPresets() async {
    final resp = await _client.get('/persona/byok/presets');
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnByokPreset.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// The account's stored BYOK credentials, without secrets.
  Future<List<SnByokCredential>> byokCredentials() async {
    final resp = await _client.get('/persona/byok');
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnByokCredential.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Creates or replaces the account's BYOK key for one built-in provider.
  Future<SnByokCredential> setByokCredential(
    String provider, {
    required String name,
    required String apiKey,
  }) async {
    final resp = await _client.put(
      '/persona/byok/${Uri.encodeComponent(provider)}',
      data: {'name': name.trim(), 'api_key': apiKey.trim()},
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('BYOK key save returned no credential.');
    }
    return SnByokCredential.fromJson(Map<String, dynamic>.from(data));
  }

  /// Removes the account's BYOK key for one built-in provider.
  Future<void> deleteByokCredential(String provider) async {
    await _client.delete('/persona/byok/${Uri.encodeComponent(provider)}');
  }

  /// Preview templates and available models for connecting a local coding
  /// agent to Persona's OpenAI-compatible endpoint.
  Future<SnLocalAgentSetupGuide> localAgentSetupGuide({String? baseUrl}) async {
    final resp = await _client.get(
      '/persona/local-agents/setup',
      queryParameters: {
        if (baseUrl != null && baseUrl.trim().isNotEmpty)
          'base_url': baseUrl.trim(),
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid local agent setup guide.');
    }
    return SnLocalAgentSetupGuide.fromJson(Map<String, dynamic>.from(data));
  }

  /// Mints a scoped API credential and generates configuration and/or a
  /// provider plugin for one local coding agent.
  Future<SnLocalAgentSetupResult> setupLocalAgent({
    required String target,
    String mode = 'config',
    String name = '',
    List<String> agentIds = const [],
    List<String> providers = const [],
    List<String> models = const [],
    String usageLimit = '',
    String usageCurrency = '',
    String baseUrl = '',
  }) async {
    final resp = await _client.post(
      '/persona/local-agents/setup',
      data: {
        'target': target.trim(),
        if (mode.trim().isNotEmpty) 'mode': mode.trim(),
        if (name.trim().isNotEmpty) 'name': name.trim(),
        if (agentIds.isNotEmpty) 'agent_ids': agentIds,
        if (providers.isNotEmpty) 'providers': providers,
        if (models.isNotEmpty) 'models': models,
        if (usageLimit.trim().isNotEmpty) 'usage_limit': usageLimit.trim(),
        if (usageCurrency.trim().isNotEmpty)
          'usage_currency': usageCurrency.trim().toUpperCase(),
        if (baseUrl.trim().isNotEmpty) 'base_url': baseUrl.trim(),
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid local agent setup response.');
    }
    return SnLocalAgentSetupResult.fromJson(Map<String, dynamic>.from(data));
  }

  /// The account's billing ledger cost time series for one window and filter.
  Future<SnBillingTimeseries> billingLedgerTimeseries(
    SnBillingTimeseriesQuery query,
  ) async {
    final resp = await _client.get(
      '/persona/billing/me/ledger/timeseries',
      queryParameters: query.toQueryParameters(),
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Invalid ledger timeseries response.');
    }
    return SnBillingTimeseries.fromJson(Map<String, dynamic>.from(data));
  }

  /// The account's durable memories for one agent, narrowed by [query].
  Future<List<SnAgentMemory>> listAgentMemories(
    String agentId, {
    String query = '',
    int limit = 50,
  }) async {
    final resp = await _client.get(
      '/persona/memories',
      queryParameters: {
        'agent_id': agentId,
        'limit': '$limit',
        if (query.trim().isNotEmpty) 'q': query.trim(),
      },
    );
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnAgentMemory.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Adds or supersedes one manual memory for an agent.
  Future<SnAgentMemory> saveAgentMemory({
    required String agentId,
    required String category,
    required String key,
    required String content,
    String scope = 'user',
    double confidence = 1,
    bool confirmed = true,
  }) async {
    final resp = await _client.post(
      '/persona/memories',
      data: {
        'agent_id': agentId,
        'scope': scope,
        'category': category,
        'key': key,
        'content': content,
        'confidence': confidence,
        'confirmed': confirmed,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Memory save returned no memory.');
    }
    return SnAgentMemory.fromJson(Map<String, dynamic>.from(data));
  }

  /// Forgets one memory. The memory id is paired with its agent on the query.
  Future<void> deleteAgentMemory({
    required String agentId,
    required String memoryId,
  }) async {
    await _client.delete(
      '/persona/memories/${Uri.encodeComponent(memoryId)}',
      queryParameters: {'agent_id': agentId},
    );
  }

  /// Purges every memory the agent holds for this account.
  Future<void> resetAgentMemories(String agentId) async {
    await _client.delete(
      '/persona/agents/${Uri.encodeComponent(agentId)}/memories',
    );
  }

  // -------------------------------------------------------------------------
  // Knowledge bases
  // -------------------------------------------------------------------------

  String _knowledgePath(String suffix) =>
      '/persona/knowledge-bases${suffix.isEmpty ? '' : '/$suffix'}';

  /// Every knowledge base the account owns.
  Future<List<SnKnowledgeBase>> listKnowledgeBases() async {
    final resp = await _client.get(_knowledgePath(''));
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnKnowledgeBase.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Creates an account-owned knowledge base. An empty [embeddingModel] asks
  /// the server to use its default embedding model.
  Future<SnKnowledgeBase> createKnowledgeBase({
    required String name,
    String description = '',
    String embeddingModel = '',
    bool? isPublic,
  }) async {
    final resp = await _client.post(
      _knowledgePath(''),
      data: {
        'name': name.trim(),
        'description': description.trim(),
        'embedding_model': embeddingModel.trim(),
        'is_public': ?isPublic,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Knowledge base creation returned no knowledge base.',
      );
    }
    return SnKnowledgeBase.fromJson(Map<String, dynamic>.from(data));
  }

  /// Renames a knowledge base or changes its description.
  Future<SnKnowledgeBase> updateKnowledgeBase(
    String id, {
    required String name,
    String description = '',
    bool? isPublic,
  }) async {
    final resp = await _client.patch(
      _knowledgePath(Uri.encodeComponent(id)),
      data: {
        'name': name.trim(),
        'description': description.trim(),
        'is_public': ?isPublic,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Knowledge base update returned no knowledge base.',
      );
    }
    return SnKnowledgeBase.fromJson(Map<String, dynamic>.from(data));
  }

  /// Deletes a knowledge base and everything indexed in it. Source files stay
  /// in Solar Drive.
  Future<void> deleteKnowledgeBase(String id) async {
    await _client.delete(_knowledgePath(Uri.encodeComponent(id)));
  }

  /// Saves the recurring VitePress sync binding on a knowledge base. An
  /// enabled binding is picked up by the background worker immediately.
  Future<SnKnowledgeBase> saveKnowledgeSyncConfig(
    String kbId,
    SnKnowledgeSyncConfig config,
  ) async {
    final resp = await _client.put(
      _knowledgePath('${Uri.encodeComponent(kbId)}/sync'),
      data: config.toJson(),
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Knowledge sync update returned no knowledge base.',
      );
    }
    return SnKnowledgeBase.fromJson(Map<String, dynamic>.from(data));
  }

  /// Removes the recurring sync binding from a knowledge base.
  Future<void> deleteKnowledgeSyncConfig(String kbId) async {
    await _client.delete(_knowledgePath('${Uri.encodeComponent(kbId)}/sync'));
  }

  /// The logical sources attached to a knowledge base.
  Future<List<SnKnowledgeSource>> listKnowledgeSources(String kbId) async {
    final resp = await _client.get(
      _knowledgePath('${Uri.encodeComponent(kbId)}/sources'),
    );
    final data = resp.data;
    if (data is! List) return const [];
    return [
      for (final entry in data.whereType<Map>())
        SnKnowledgeSource.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Attaches one Solar Drive file as a new source and queues its ingestion.
  Future<SnKnowledgeSourceDetail> createKnowledgeSource(
    String kbId, {
    required String driveFileId,
    String title = '',
    String sourceType = '',
  }) async {
    final resp = await _client.post(
      _knowledgePath('${Uri.encodeComponent(kbId)}/sources'),
      data: {
        'drive_file_id': driveFileId.trim(),
        if (title.trim().isNotEmpty) 'title': title.trim(),
        if (sourceType.trim().isNotEmpty) 'source_type': sourceType.trim(),
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Knowledge source creation returned no source.',
      );
    }
    return SnKnowledgeSourceDetail.fromJson(Map<String, dynamic>.from(data));
  }

  /// One source with its full version history.
  Future<SnKnowledgeSourceDetail> getKnowledgeSource(
    String kbId,
    String sourceId,
  ) async {
    final resp = await _client.get(
      _knowledgePath(
        '${Uri.encodeComponent(kbId)}/sources/${Uri.encodeComponent(sourceId)}',
      ),
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Knowledge source lookup returned no source.',
      );
    }
    return SnKnowledgeSourceDetail.fromJson(Map<String, dynamic>.from(data));
  }

  /// Adds another immutable version to an existing source. Unchanged chunks
  /// reuse their stored embeddings on the server.
  Future<SnKnowledgeSourceVersion> createKnowledgeSourceVersion(
    String kbId,
    String sourceId, {
    required String driveFileId,
    String title = '',
    String sourceType = '',
  }) async {
    final resp = await _client.post(
      _knowledgePath(
        '${Uri.encodeComponent(kbId)}/sources/${Uri.encodeComponent(sourceId)}/versions',
      ),
      data: {
        'drive_file_id': driveFileId.trim(),
        if (title.trim().isNotEmpty) 'title': title.trim(),
        if (sourceType.trim().isNotEmpty) 'source_type': sourceType.trim(),
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException(
        'Knowledge source update returned no version.',
      );
    }
    return SnKnowledgeSourceVersion.fromJson(Map<String, dynamic>.from(data));
  }

  /// Removes a source and its indexed chunks. The Drive file is untouched.
  Future<void> deleteKnowledgeSource(String kbId, String sourceId) async {
    await _client.delete(
      _knowledgePath(
        '${Uri.encodeComponent(kbId)}/sources/${Uri.encodeComponent(sourceId)}',
      ),
    );
  }

  /// Syncs a VitePress site into a knowledge base, either from a deployed URL
  /// (sitemap + rendered HTML) or a server-allowed local docs directory.
  Future<SnVitepressSyncReport> syncKnowledgeBaseFromVitePress(
    String kbId, {
    String url = '',
    String path = '',
    String siteUrl = '',
    String pathPrefix = '',
    int? limit,
  }) async {
    final resp = await _client.post(
      _knowledgePath('${Uri.encodeComponent(kbId)}/sync/vitepress'),
      data: {
        if (url.trim().isNotEmpty) 'url': url.trim(),
        if (path.trim().isNotEmpty) 'path': path.trim(),
        if (siteUrl.trim().isNotEmpty) 'site_url': siteUrl.trim(),
        if (pathPrefix.trim().isNotEmpty) 'path_prefix': pathPrefix.trim(),
        if (limit != null && limit > 0) 'limit': limit,
      },
      // Syncing fetches and converts pages before queueing ingestion; a large
      // docs checkout can take far longer than the default request timeout.
      options: Options(receiveTimeout: const Duration(minutes: 3)),
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('VitePress sync returned no report.');
    }
    return SnVitepressSyncReport.fromJson(Map<String, dynamic>.from(data));
  }

  /// Runs hybrid search inside one knowledge base.
  Future<SnKnowledgeSearchResponse> searchKnowledgeBase(
    String kbId, {
    required String query,
    String sourceId = '',
    String modality = '',
    int? limit,
  }) async {
    final resp = await _client.post(
      _knowledgePath('${Uri.encodeComponent(kbId)}/search'),
      data: {
        'query': query.trim(),
        if (sourceId.trim().isNotEmpty) 'source_id': sourceId.trim(),
        if (modality.trim().isNotEmpty) 'modality': modality.trim(),
        if (limit != null && limit > 0) 'limit': limit,
      },
    );
    final data = resp.data;
    if (data is! Map) {
      throw const PersonalityException('Knowledge search returned no results.');
    }
    return SnKnowledgeSearchResponse.fromJson(Map<String, dynamic>.from(data));
  }
}
