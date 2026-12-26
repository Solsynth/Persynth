import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show CancelToken, DioException, DioExceptionType;
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:persynth/personality/model_settings.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/reasoning_settings.dart';
import 'package:persynth/plugins/plugin.dart';
import 'package:persynth/plugins/plugin_registry.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'insight_chat_controller.g.dart';

/// Tool results that never come from the stream: recorded by history replay,
/// or by a turn that ended before the tool reported back. Kept as sentinels so
/// the raw protocol value survives in state and is localized at render time.
const String kPersonalityToolResultInterrupted = 'interrupted';
const String kPersonalityToolResultEarlierTurn = 'earlier turn';
const String kPersonalityToolResultUnknownTool = 'unknown tool';

/// Maximum time one client-owned tool call may run before it is timed out and
/// reported back to the server as an error, preventing a stalled plugin or
/// transport from hanging the turn indefinitely.
const Duration kClientToolExecutionTimeout = Duration(seconds: 60);

/// Overridable deadline for client tool execution (used by tests).
final clientToolExecutionTimeoutProvider = Provider<Duration>(
  (ref) => kClientToolExecutionTimeout,
);

class _ClientToolCanceledException implements Exception {
  const _ClientToolCanceledException();
}

enum InsightBubbleKind { user, assistant, thinking, tool }

/// Where an image chosen for the next message has got to.
enum InsightAttachmentUpload {
  /// Nothing is outstanding: the drive has the file, or the attachment is text
  /// that never becomes one.
  ready,

  /// The file is on its way up. [InsightAttachment.progress] says how far.
  uploading,

  /// The upload did not finish. The attachment stays in the queue — visibly
  /// failed, retryable, removable — and the turn it belongs to is not sent
  /// until it is resolved, so a file the reader picked never goes missing
  /// between picking it and sending it.
  failed,
}

/// An image the picker chose, before the queue has it. The picker's own file
/// type does not travel past this point: what the controller needs from a pick
/// is the path the file is read from, what to call it, and how big it is.
@immutable
class InsightPickedImage {
  const InsightPickedImage({
    required this.name,
    required this.path,
    this.byteSize,
    this.contentType,
  });

  final String name;
  final String path;
  final int? byteSize;

  /// The MIME type to store it as, when the picker knew the extension.
  final String? contentType;
}

/// One file riding with a user turn.
///
/// An image is uploaded as soon as it is picked, so it carries the drive
/// [fileId] it was stored as, the [localPath] it was read from, and how far
/// that upload has got. A block of text the reader pasted never leaves this
/// device as a file: it carries its [text] and [name], is sent to the server as
/// a text part of the run, and stays editable until it is.
@immutable
class InsightAttachment {
  const InsightAttachment({
    this.id = 0,
    this.fileId,
    this.text,
    this.name = '',
    this.isText = false,
    this.localPath,
    this.byteSize,
    this.contentType,
    this.upload = InsightAttachmentUpload.ready,
    this.progress,
    this.error,
  });

  /// Identifies this attachment for as long as it is in the queue. An upload
  /// reports back against it, so a tile removed mid-flight — or the same file
  /// picked again — can never be mistaken for another.
  final int id;

  /// The drive file behind the attachment: an image, and only an image.
  final String? fileId;

  /// The body of a text attachment. It is held here rather than on the drive.
  final String? text;

  /// The file's name: what the reader sees, and what the model is told.
  final String name;

  /// Whether this is a pasted block of text rather than a picked image.
  final bool isText;

  /// The picked file on this device. It is what the tile previews, and it stays
  /// after the upload so the preview costs no network request.
  final String? localPath;

  /// What the picker said the file weighs, when it said anything.
  final int? byteSize;

  /// The MIME type the file is uploaded as.
  final String? contentType;

  final InsightAttachmentUpload upload;

  /// How much of the upload has left this device, 0…1. Null until the client
  /// reports its first chunk, which is what an indeterminate tile shows.
  final double? progress;

  /// Why an upload failed, for the tile's tooltip.
  final String? error;

  bool get isUploading => upload == InsightAttachmentUpload.uploading;

  bool get hasFailed => upload == InsightAttachmentUpload.failed;

  /// Whether this attachment can ride a run: text always can, an image once
  /// the drive has answered with its id.
  bool get isSendable =>
      isText ||
      (upload == InsightAttachmentUpload.ready &&
          (fileId != null && fileId!.isNotEmpty));

  int get characterCount => text?.length ?? 0;

  /// The same attachment as the run protocol carries it. An image is a drive
  /// file the server resolves; text is sent whole.
  SnRunInputPart toInputPart() => isText
      ? SnRunInputPart.text(text ?? '', name: name)
      : SnRunInputPart.image(fileId ?? '');

  InsightAttachment copyWith({
    String? fileId,
    String? text,
    String? name,
    String? localPath,
    int? byteSize,
    String? contentType,
    InsightAttachmentUpload? upload,
    double? progress,
    String? error,
    bool clearProgress = false,
    bool clearError = false,
  }) => InsightAttachment(
    id: id,
    fileId: fileId ?? this.fileId,
    text: text ?? this.text,
    name: name ?? this.name,
    isText: isText,
    localPath: localPath ?? this.localPath,
    byteSize: byteSize ?? this.byteSize,
    contentType: contentType ?? this.contentType,
    upload: upload ?? this.upload,
    progress: clearProgress ? null : (progress ?? this.progress),
    error: clearError ? null : (error ?? this.error),
  );
}

/// One row of the conversation log. Assistant replies, reasoning traces and
/// tool calls are separate rows, exactly as the stream emits them.
@immutable
class InsightBubble {
  final InsightBubbleKind kind;
  final String text;
  final bool streaming;

  /// Trace detail folded away; a folded row reads as one log line.
  final bool collapsed;

  /// The reader toggled this row; auto-folding leaves it alone.
  final bool touched;

  /// Files persisted with a user message, or held for the next one.
  final List<InsightAttachment> attachments;

  /// Identifies the turn that created this row, so a completed turn can
  /// replace its streamed segments with the authoritative text.
  final int? turnId;

  final String? toolCallId;
  final Map<String, dynamic>? toolArgs;

  /// Resolved tool result, or a sentinel while it is still running.
  final String? toolResult;
  final bool toolRunning;

  /// What the turn that produced this row spent, reported when its run ends.
  /// Only the assistant row of a turn carries it.
  final SnRunUsage? usage;

  /// Durable server run id that produced this assistant reply, when known.
  final String? runId;

  /// Persisted server message id, used for actions like "Fork from here".
  final String? messageId;

  /// When this message was written, when the server or the clock knew. Used
  /// for the timeline's time dividers; traces carry none.
  final DateTime? time;

  const InsightBubble({
    required this.kind,
    required this.text,
    this.streaming = false,
    this.collapsed = false,
    this.touched = false,
    this.attachments = const [],
    this.turnId,
    this.toolCallId,
    this.toolArgs,
    this.toolResult,
    this.toolRunning = false,
    this.usage,
    this.runId,
    this.messageId,
    this.time,
  });

  InsightBubble copyWith({
    String? text,
    bool? streaming,
    bool? collapsed,
    bool? touched,
    List<InsightAttachment>? attachments,
    Map<String, dynamic>? toolArgs,
    String? toolResult,
    bool? toolRunning,
    SnRunUsage? usage,
    String? runId,
    String? messageId,
  }) => InsightBubble(
    kind: kind,
    text: text ?? this.text,
    streaming: streaming ?? this.streaming,
    collapsed: collapsed ?? this.collapsed,
    touched: touched ?? this.touched,
    attachments: attachments ?? this.attachments,
    turnId: turnId,
    toolCallId: toolCallId,
    toolArgs: toolArgs ?? this.toolArgs,
    toolResult: toolResult ?? this.toolResult,
    toolRunning: toolRunning ?? this.toolRunning,
    usage: usage ?? this.usage,
    runId: runId ?? this.runId,
    messageId: messageId ?? this.messageId,
    time: time,
  );
}

/// A durable `ask_user` job paused on the open run, waiting for this user's
/// answers before the worker continues the turn.
@immutable
class InsightPendingQuestion {
  const InsightPendingQuestion({
    required this.runId,
    required this.jobId,
    required this.questions,
  });

  final String runId;
  final String jobId;
  final List<SnAskUserQuestion> questions;
}

/// A user-node tool job paused for approval (`write_file`, `shell_exec`, …).
@immutable
class InsightPendingApproval {
  const InsightPendingApproval({
    required this.runId,
    required this.jobId,
    this.toolCallId = '',
    this.name = '',
    this.arguments = const {},
    this.reason = '',
  });

  final String runId;
  final String jobId;
  final String toolCallId;
  final String name;
  final Map<String, dynamic> arguments;
  final String reason;
}

/// A cloud run paused on its turn or wall-clock limit. The server parks it in
/// `awaiting_input` with `kind: continue_required` and waits for a manual
/// continuation before granting a fresh budget window.
@immutable
class InsightPendingContinue {
  const InsightPendingContinue({
    required this.runId,
    this.reason = '',
    this.message = '',
    this.turnsUsed = 0,
    this.maxTurns = 0,
    this.elapsedSeconds = 0,
    this.maxDurationSeconds = 0,
  });

  final String runId;
  final String reason;
  final String message;
  final int turnsUsed;
  final int maxTurns;
  final int elapsedSeconds;
  final int maxDurationSeconds;
}

@immutable
class InsightChatState {
  final List<InsightBubble> bubbles;

  /// Files picked, or text pasted, for the next message.
  final List<InsightAttachment> pendingAttachments;

  final String? conversationId;
  final String? agentId;
  final bool busy;

  /// A thread is being fetched and replayed. The chat surface shows its
  /// loading state instead of the welcome card until the messages land.
  final bool loadingConversation;
  final String? error;

  /// Solar Network refused an operation outright: no session, an expired one,
  /// or no right to what was asked for.
  ///
  /// Kept apart from [error] because it is not a failure the reader can carry
  /// on past — retrying re-sends the same refusal — so the page shows a status
  /// with the sign-in rather than a dismissible banner over a dead composer.
  final bool unauthorized;

  /// The conversation's token total, as the server reports it. Null until a
  /// thread is open and the total has been read.
  final SnConversationUsage? conversationUsage;

  /// The open run's pending `ask_user` job, when the model is waiting for an
  /// answer on screen.
  final InsightPendingQuestion? pendingQuestion;

  /// The open run's pending node-tool approval, when one is waiting on screen.
  final InsightPendingApproval? pendingApproval;

  /// The open run's pending cloud loop-limit continuation, when paused.
  final InsightPendingContinue? pendingContinue;

  const InsightChatState({
    this.bubbles = const [],
    this.pendingAttachments = const [],
    this.conversationId,
    this.agentId,
    this.busy = false,
    this.loadingConversation = false,
    this.error,
    this.unauthorized = false,
    this.conversationUsage,
    this.pendingQuestion,
    this.pendingApproval,
    this.pendingContinue,
  });

  InsightChatState copyWith({
    List<InsightBubble>? bubbles,
    List<InsightAttachment>? pendingAttachments,
    String? conversationId,
    bool clearConversationId = false,
    String? agentId,
    bool? busy,
    bool? loadingConversation,
    String? error,
    bool clearError = false,
    bool? unauthorized,
    SnConversationUsage? conversationUsage,
    bool clearConversationUsage = false,
    InsightPendingQuestion? pendingQuestion,
    bool clearPendingQuestion = false,
    InsightPendingApproval? pendingApproval,
    bool clearPendingApproval = false,
    InsightPendingContinue? pendingContinue,
    bool clearPendingContinue = false,
  }) => InsightChatState(
    bubbles: bubbles ?? this.bubbles,
    pendingAttachments: pendingAttachments ?? this.pendingAttachments,
    conversationId: clearConversationId
        ? null
        : conversationId ?? this.conversationId,
    agentId: agentId ?? this.agentId,
    busy: busy ?? this.busy,
    loadingConversation: loadingConversation ?? this.loadingConversation,
    error: clearError ? null : error ?? this.error,
    unauthorized: unauthorized ?? this.unauthorized,
    conversationUsage: clearConversationUsage
        ? null
        : conversationUsage ?? this.conversationUsage,
    pendingQuestion: clearPendingQuestion
        ? null
        : pendingQuestion ?? this.pendingQuestion,
    pendingApproval: clearPendingApproval
        ? null
        : pendingApproval ?? this.pendingApproval,
    pendingContinue: clearPendingContinue
        ? null
        : pendingContinue ?? this.pendingContinue,
  );

  /// Whether any queued file is still on its way to the drive. The next turn
  /// waits for them: the attachments it was written with are the ones it is
  /// sent with.
  bool get attachmentsUploading =>
      pendingAttachments.any((attachment) => attachment.isUploading);

  /// Whether any queued file failed to upload. Also holds the turn: sending
  /// past one would drop it silently, so the reader retries it or takes it out.
  bool get attachmentsFailed =>
      pendingAttachments.any((attachment) => attachment.hasFailed);

  /// Whether the queue holds something a run could actually carry.
  bool get hasSendableAttachments =>
      pendingAttachments.any((attachment) => attachment.isSendable);

  /// How many queued files are still uploading, for the composer's copy.
  int get uploadingAttachmentCount =>
      pendingAttachments.where((attachment) => attachment.isUploading).length;
}

/// The Insight page: one live conversation against the Personality backend,
/// plus the account's thread list. Port of FloatLand's `pages/pet/index.vue` run
/// handling, including its reasoning/tool trace folding rules.
@riverpod
class InsightChatController extends _$InsightChatController {
  CancelToken? _cancelToken;
  String? _currentRunId;
  final Map<String, String> _jobToolCallIds = {};
  int _turnSerial = 0;
  bool _disposed = false;

  /// The agent whose main thread is being resolved right now, so a rebuild
  /// while the request is in flight never asks the server twice.
  String? _resolvingMainFor;

  @override
  InsightChatState build() {
    ref.onDispose(() {
      _disposed = true;
      _cancelToken?.cancel();
      _cancelToken = null;
      // A page that is gone has no tiles left to report to, and a half-sent
      // file is not worth finishing.
      _abortAllUploads();
    });
    return const InsightChatState();
  }

  PersonalityApi get _api => ref.read(personalityApiProvider);

  /// riverpod throws when a provider is written after disposal, and every
  /// write here can land after the page is popped mid-turn.
  void _set(InsightChatState next) {
    if (_disposed) return;
    state = next;
  }

  // ── Thread selection ─────────────────────────────────────────────────────

  void selectAgent(String agentId) {
    if (state.busy || agentId == state.agentId) return;
    _forgetLoadedPlugins();
    _jobToolCallIds.clear();
    _set(
      state.copyWith(
        agentId: agentId,
        clearConversationId: true,
        loadingConversation: false,
        bubbles: const [],
        clearConversationUsage: true,
        clearPendingQuestion: true,
        clearPendingApproval: true,
        clearPendingContinue: true,
      ),
    );
  }

  void newConversation() {
    if (state.busy) return;
    _resetConversation();
  }

  /// A conversation was deleted from the thread list. When it is the open one,
  /// the composer and thread reset exactly as starting a new chat does; a
  /// deletion somewhere else leaves the open thread alone.
  void conversationRemoved(String id) {
    if (state.conversationId != id) return;
    _resetConversation();
  }

  /// Clears the open thread back to a fresh conversation.
  void _resetConversation() {
    _forgetLoadedPlugins();
    _jobToolCallIds.clear();
    _set(
      state.copyWith(
        clearConversationId: true,
        loadingConversation: false,
        bubbles: const [],
        clearError: true,
        clearConversationUsage: true,
        clearPendingQuestion: true,
        clearPendingApproval: true,
        clearPendingContinue: true,
      ),
    );
  }

  /// A loaded plugin belongs to the conversation it was loaded in: the next
  /// one starts with only what the user enabled, not with whatever the model
  /// asked for while talking to a different agent.
  void _forgetLoadedPlugins() =>
      ref.read(activePluginsProvider.notifier).clear();

  void dismissError() => _set(state.copyWith(clearError: true));

  /// Dismisses the unauthorized status: a fresh sign-in, or a refusal that did
  /// not hold, has left the surface usable again.
  void clearUnauthorized() => _set(state.copyWith(unauthorized: false));

  /// Records a failed operation.
  ///
  /// An authorization refusal becomes the page's status and takes the error
  /// banner's message off screen with it, so one failure is never reported
  /// twice; everything else is a message the reader can dismiss.
  void _fail(Object error) {
    // An aborted turn keeps its partial text and ends silently.
    if (_isAbort(error)) return;
    if (isPersonalityUnauthorized(error)) {
      _set(state.copyWith(unauthorized: true, clearError: true));
      return;
    }
    _set(state.copyWith(error: personalityErrorMessage(error)));
  }

  // ── Conversations ────────────────────────────────────────────────────────

  /// Opens a persisted thread and replays its messages into the log.
  Future<void> openConversation(String conversationId) async {
    if (state.busy) return;
    _forgetLoadedPlugins();
    _set(
      state.copyWith(
        loadingConversation: true,
        clearConversationUsage: true,
        clearError: true,
      ),
    );
    try {
      final messages = await _api.listMessages(conversationId);
      if (_disposed) return;
      final agentId =
          ref
              .read(personalityConversationsProvider)
              .value
              ?.firstWhereOrNull((c) => c.id == conversationId)
              ?.agentId ??
          state.agentId;
      _jobToolCallIds.clear();
      _set(
        state.copyWith(
          conversationId: conversationId,
          agentId: agentId,
          loadingConversation: false,
          bubbles: [
            for (final message in messages) ..._bubblesFromMessage(message),
          ],
          clearError: true,
          unauthorized: false,
          clearPendingQuestion: true,
          clearPendingApproval: true,
          clearPendingContinue: true,
        ),
      );
      unawaited(_refreshUsage());
      unawaited(_hydrateConversationCosts(conversationId));
    } catch (e) {
      _set(state.copyWith(loadingConversation: false));
      _fail(e);
    }
  }

  /// Opens the agent's persistent main conversation from the launch surface.
  ///
  /// Called when the chat mounts and after an agent switch. A draft started
  /// with [newConversation] leaves an open conversation behind, so the page's
  /// launch hook does not fire for it; the reader stays in their new chat.
  Future<void> ensureMainConversation(String agentId) async {
    if (state.busy || state.conversationId != null) return;
    await openMainConversation(agentId);
  }

  /// Opens (creating on first use) the agent's persistent main conversation.
  /// It is an ordinary conversation on the server; this shortcut resolves its
  /// id from the loaded list when it is already there, and otherwise through
  /// the idempotent `kind: main` create endpoint.
  Future<void> openMainConversation(String agentId) async {
    if (state.busy) return;
    if (_resolvingMainFor == agentId) return;
    _resolvingMainFor = agentId;
    final startConversationId = state.conversationId;
    _forgetLoadedPlugins();
    _set(
      state.copyWith(
        agentId: agentId,
        loadingConversation: true,
        clearConversationUsage: true,
        clearError: true,
      ),
    );
    try {
      final cached = ref
          .read(personalityConversationsProvider)
          .value
          ?.firstWhereOrNull((c) => c.agentId == agentId && c.isMain);
      final conversation =
          cached ?? await _api.resolveMainConversation(agentId);
      if (_disposed) return;
      // A thread opened (or a turn started) while the main id was resolving
      // owns the surface now; the slower answer must not clobber it.
      if (state.conversationId != startConversationId &&
          state.conversationId != null) {
        _set(state.copyWith(loadingConversation: false));
        return;
      }
      ref.invalidate(personalityConversationsProvider);
      await openConversation(conversation.id);
    } catch (e) {
      if (_disposed) return;
      _set(state.copyWith(loadingConversation: false));
      _fail(e);
    } finally {
      if (_resolvingMainFor == agentId) _resolvingMainFor = null;
    }
  }

  // ── Attachments ──────────────────────────────────────────────────────────

  /// Uploads that may be in flight at once. Three is what a composer needs:
  /// a handful of picked images go up together instead of one after another,
  /// and a single large file still leaves the rest of the pool to catch up.
  static const int _uploadsInFlight = 3;

  int _attachmentSerial = 0;

  /// Aborts for the uploads in flight, by attachment id. Taking an attachment
  /// out of the queue completes the entry, which stops its request; an upload
  /// whose entry is gone reports nothing when it fails.
  final Map<int, Completer<void>> _uploadAborts = {};

  /// Attachments waiting for a slot, oldest first.
  final List<int> _uploadQueue = [];

  int _uploadsRunning = 0;

  /// Queues picked images and starts sending them to the drive.
  ///
  /// The tiles appear as soon as the pick is queued — the reader sees what they
  /// chose, and how far it has got, instead of watching an empty strip until
  /// the network is done — and the files go up on a small pool of their own, so
  /// picking a second image while the first is in flight is not a wait. The
  /// same file picked twice is one attachment while it is still queued.
  void queueImages(List<InsightPickedImage> images) {
    if (images.isEmpty) return;
    final next = List.of(state.pendingAttachments);
    final queued = <int>[];
    for (final image in images) {
      if (image.path.isEmpty) continue;
      if (next.any((attachment) => attachment.localPath == image.path)) {
        continue;
      }
      final attachment = InsightAttachment(
        id: ++_attachmentSerial,
        name: image.name,
        localPath: image.path,
        byteSize: image.byteSize,
        contentType: image.contentType,
        upload: InsightAttachmentUpload.uploading,
      );
      next.add(attachment);
      queued.add(attachment.id);
    }
    if (queued.isEmpty) return;
    _set(state.copyWith(pendingAttachments: next));
    _uploadQueue.addAll(queued);
    _pumpUploads();
  }

  /// Queues a file the drive already holds, by id.
  ///
  /// Nothing is uploaded and nothing leaves this device but the id: the turn
  /// references the file the reader linked, and the tile previews it from the
  /// drive. The attachment is sendable the moment it is queued — there is no
  /// upload to wait for — which is what makes a file from months ago as cheap
  /// to attach as one just picked. The same file linked twice is one
  /// attachment while it is still queued.
  void linkCloudFile({required String fileId, String name = ''}) {
    final id = fileId.trim();
    if (id.isEmpty) return;
    if (state.pendingAttachments.any((queued) => queued.fileId == id)) {
      return;
    }
    _set(
      state.copyWith(
        pendingAttachments: [
          ...state.pendingAttachments,
          InsightAttachment(
            id: ++_attachmentSerial,
            fileId: id,
            name: name,
            upload: InsightAttachmentUpload.ready,
          ),
        ],
      ),
    );
  }

  /// Sends one failed attachment up again.
  void retryAttachment(int index) {
    if (index < 0 || index >= state.pendingAttachments.length) return;
    final attachment = state.pendingAttachments[index];
    if (!attachment.hasFailed || attachment.localPath == null) return;
    _updateAttachment(
      attachment.id,
      (queued) => queued.copyWith(
        upload: InsightAttachmentUpload.uploading,
        clearError: true,
        clearProgress: true,
      ),
    );
    _uploadQueue.add(attachment.id);
    _pumpUploads();
  }

  /// Queues a pasted block of text as an attachment. The text stays on this
  /// device — and stays editable — until the message is sent, when it travels
  /// as a part of the run rather than as an uploaded file.
  void attachText(String text, {String? name}) {
    if (text.trim().isEmpty) return;
    _set(
      state.copyWith(
        pendingAttachments: [
          ...state.pendingAttachments,
          InsightAttachment(
            id: ++_attachmentSerial,
            text: text,
            name: name ?? _pastedTextFileName(DateTime.now()),
            isText: true,
          ),
        ],
      ),
    );
  }

  /// Replaces the body of one queued text attachment. Text the reader empties
  /// out is no attachment at all, so it leaves the queue.
  void updatePendingText(int index, String text) {
    if (index < 0 || index >= state.pendingAttachments.length) return;
    final attachment = state.pendingAttachments[index];
    if (!attachment.isText) return;
    if (text.trim().isEmpty) {
      removePendingAttachment(index);
      return;
    }
    final next = List.of(state.pendingAttachments);
    next[index] = attachment.copyWith(text: text);
    _set(state.copyWith(pendingAttachments: next));
  }

  /// Takes an attachment out of the queue, aborting its upload if it is still
  /// going up: the reader asked for the file to be gone, not for it to arrive
  /// quietly after the fact.
  void removePendingAttachment(int index) {
    if (index < 0 || index >= state.pendingAttachments.length) return;
    final attachment = state.pendingAttachments[index];
    if (attachment.isUploading) _abortUpload(attachment.id);
    final next = List.of(state.pendingAttachments)..removeAt(index);
    _set(state.copyWith(pendingAttachments: next));
  }

  /// Starts uploads until the pool is busy or the queue is empty.
  void _pumpUploads() {
    while (_uploadsRunning < _uploadsInFlight && _uploadQueue.isNotEmpty) {
      final id = _uploadQueue.removeAt(0);
      final attachment = _attachmentWithId(id);
      // Removed, or already done, while it waited for a slot.
      if (attachment == null || !attachment.isUploading) continue;
      _uploadsRunning++;
      unawaited(
        _uploadAttachment(attachment).whenComplete(() {
          _uploadsRunning--;
          if (!_disposed) _pumpUploads();
        }),
      );
    }
  }

  Future<void> _uploadAttachment(InsightAttachment attachment) async {
    final abort = Completer<void>();
    _uploadAborts[attachment.id] = abort;
    try {
      final fileId = await ref
          .read(personalityCoreServiceProvider)
          .uploadAttachment(
            filePath: attachment.localPath!,
            driveBaseUrl: ref.read(personalityDriveBaseUrlProvider),
            contentType: attachment.contentType,
            abortTrigger: abort.future,
            onProgress: (sent, total) =>
                _reportUploadProgress(attachment.id, sent, total),
          );
      _updateAttachment(
        attachment.id,
        (queued) => queued.copyWith(
          fileId: fileId,
          upload: InsightAttachmentUpload.ready,
          clearProgress: true,
          clearError: true,
        ),
      );
    } catch (error) {
      // An attachment the reader already took back has nothing to report, and
      // neither has one whose page is gone.
      if (!_uploadAborts.containsKey(attachment.id)) return;
      _updateAttachment(
        attachment.id,
        (queued) => queued.copyWith(
          upload: InsightAttachmentUpload.failed,
          error: personalityErrorMessage(error),
          clearProgress: true,
        ),
      );
    } finally {
      _uploadAborts.remove(attachment.id);
    }
  }

  /// Records how far an upload has got, in steps coarse enough that a large
  /// file does not rebuild the composer for every socket write.
  void _reportUploadProgress(int id, int sent, int total) {
    if (total <= 0) return;
    final ratio = (sent / total).clamp(0.0, 1.0);
    final current = _attachmentWithId(id);
    if (current == null || !current.isUploading) return;
    final previous = current.progress;
    if (previous != null && ratio < 1 && ratio - previous < 0.01) return;
    _updateAttachment(id, (queued) => queued.copyWith(progress: ratio));
  }

  void _abortUpload(int id) {
    _uploadQueue.remove(id);
    final abort = _uploadAborts.remove(id);
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  void _abortAllUploads() {
    _uploadQueue.clear();
    for (final abort in _uploadAborts.values) {
      if (!abort.isCompleted) abort.complete();
    }
    _uploadAborts.clear();
  }

  InsightAttachment? _attachmentWithId(int id) {
    for (final attachment in state.pendingAttachments) {
      if (attachment.id == id) return attachment;
    }
    return null;
  }

  /// Rewrites one queued attachment in place, leaving the rest of the queue —
  /// and the order the reader sees — untouched.
  void _updateAttachment(
    int id,
    InsightAttachment Function(InsightAttachment attachment) update,
  ) {
    final current = state.pendingAttachments;
    final index = current.indexWhere((attachment) => attachment.id == id);
    if (index < 0) return;
    final next = List.of(current);
    next[index] = update(current[index]);
    _set(state.copyWith(pendingAttachments: next));
  }

  // ── Sending ──────────────────────────────────────────────────────────────

  /// Sends one user turn: creates the thread on first use, then relays the
  /// streamed assistant reply into the log. Loaded client plugins are offered
  /// on the run; when the model calls one, the run pauses and this device
  /// executes it and resumes the run with the result.
  Future<void> send(String text) async {
    final content = text.trim();
    final pending = state.pendingAttachments;
    if (state.busy || (content.isEmpty && pending.isEmpty)) return;
    // A file still on its way up, or one whose upload failed, is never left out
    // of the turn quietly: the composer holds the message until the queue is
    // settled, so what was written and what is sent are the same thing.
    if (state.attachmentsUploading || state.attachmentsFailed) return;

    final turnId = ++_turnSerial;
    // The turn goes up as written, with the attachments it named. Nothing has
    // to leave the device first: text rides the run itself.
    _set(
      state.copyWith(
        busy: true,
        clearError: true,
        bubbles: [
          ...state.bubbles,
          InsightBubble(
            kind: InsightBubbleKind.user,
            text: content,
            attachments: pending,
            time: DateTime.now(),
          ),
        ],
        pendingAttachments: const [],
      ),
    );

    try {
      var conversationId = state.conversationId;
      if (conversationId == null) {
        // The picker may never have been touched, in which case the first
        // available agent is the one the page is showing.
        final agentId =
            state.agentId ??
            ref.read(personalityAgentsProvider).value?.firstOrNull?.id;
        if (agentId == null) {
          throw const PersonalityException('No agent available.');
        }
        conversationId = await _api.createConversation(agentId: agentId);
        if (_disposed) return;
        _set(state.copyWith(conversationId: conversationId));
        // The new thread belongs at the top of the list.
        ref.invalidate(personalityConversationsProvider);
      }

      final cancelToken = CancelToken();
      _cancelToken = cancelToken;

      // What this run has been told about. A call to `load_skill` can add to
      // it mid-run, so what is sent to resume the run is the difference
      // against this — the tools and the overrides the server has not seen.
      final offeredTools = {
        for (final tool in ref.read(pluginToolsProvider)) tool.name,
      };
      final offeredOverrides = ref.read(pluginOverridesProvider).toSet();

      // Read once per turn: the server takes the reasoning controls when the
      // run starts, so a change mid-turn belongs to the next one.
      final reasoning = ref.read(reasoningSettingProvider);
      final selectedModel = ref.read(modelSettingProvider).trim();

      await for (final event in _api.runConversation(
        conversationId: conversationId,
        message: content,
        // Text the reader pasted travels as text, so it never becomes a drive
        // file; images are the files, and go by id.
        inputParts: [
          for (final attachment in pending)
            if (attachment.isText) attachment.toInputPart(),
        ],
        attachmentIds: [
          for (final attachment in pending)
            if (!attachment.isText && attachment.fileId != null)
              attachment.fileId!,
        ],
        clientTools: ref.read(pluginToolsProvider),
        clientSkills: ref.read(pluginSkillsProvider),
        overrides: ref.read(pluginOverridesProvider),
        context: ref.read(pluginSystemPromptProvider),
        reasoningEffort: reasoning.effort,
        disableReasoning: reasoning.disableReasoning,
        model: selectedModel.isEmpty ? null : selectedModel,
        cancelToken: cancelToken,
      )) {
        if (_disposed) return;
        if (event is PersonalityToolCallClient) {
          _handleEvent(event, turnId);
          await _runClientTool(
            event,
            conversationId,
            offeredTools,
            offeredOverrides,
            cancelToken,
          );
        } else {
          _handleEvent(event, turnId);
        }
      }
    } catch (e) {
      _fail(e);
    } finally {
      _cancelToken = null;
      _currentRunId = null;
      if (!_disposed) {
        _finalizeTurn();
        _set(
          state.copyWith(
            busy: false,
            clearPendingQuestion: true,
            clearPendingApproval: true,
            clearPendingContinue: true,
          ),
        );
        ref.invalidate(personalityConversationsProvider);
        // A stream that ended without its usage event still spent tokens.
        unawaited(_refreshUsage());
      }
    }
  }

  /// Answers the durable `ask_user` job currently waiting on screen.
  Future<void> answerPendingQuestion(List<SnAskUserAnswer> answers) async {
    final pending = state.pendingQuestion;
    final conversationId = state.conversationId;
    if (pending == null || conversationId == null || answers.isEmpty) return;
    try {
      await _api.answerRunJob(
        conversationId: conversationId,
        runId: pending.runId,
        jobId: pending.jobId,
        answers: answers,
      );
      if (_disposed) return;
      if (state.pendingQuestion?.jobId == pending.jobId) {
        _set(state.copyWith(clearPendingQuestion: true));
      }
    } catch (error) {
      _fail(error);
    }
  }

  /// Approves or denies the node tool job currently waiting on screen.
  Future<void> decidePendingApproval(bool approved) async {
    final pending = state.pendingApproval;
    final conversationId = state.conversationId;
    if (pending == null || conversationId == null) return;
    try {
      await _api.decideRunJob(
        conversationId: conversationId,
        runId: pending.runId,
        jobId: pending.jobId,
        approved: approved,
      );
      if (_disposed) return;
      if (state.pendingApproval?.jobId == pending.jobId) {
        _set(state.copyWith(clearPendingApproval: true));
      }
    } catch (error) {
      _fail(error);
    }
  }

  /// Resumes the open run after a cloud loop-limit pause. The active event
  /// stream stays open, so the next events arrive on the same turn.
  Future<void> continuePendingRun() async {
    final pending = state.pendingContinue;
    final conversationId = state.conversationId;
    if (pending == null || conversationId == null) return;
    try {
      await _api.continueRun(conversationId, pending.runId);
      if (_disposed) return;
      if (state.pendingContinue?.runId == pending.runId) {
        _set(state.copyWith(clearPendingContinue: true));
      }
    } catch (error) {
      _fail(error);
    }
  }

  /// Clears an on-screen prompt that was answered elsewhere (for example from
  /// the account inbox sheet) so the open conversation stops asking.
  void clearPendingInputForJob(String jobId) {
    if (jobId.isEmpty) return;
    final question = state.pendingQuestion;
    final approval = state.pendingApproval;
    if ((question != null && question.jobId == jobId) ||
        (approval != null && approval.jobId == jobId)) {
      _set(
        state.copyWith(
          clearPendingQuestion: question?.jobId == jobId,
          clearPendingApproval: approval?.jobId == jobId,
        ),
      );
    }
  }

  /// Executes one client-owned tool call on this device and resumes the run.
  /// The server has already persisted the assistant tool-call message and is
  /// waiting on the resume endpoint; the tool bubble renders here and the
  /// server's `tool_call.completed` event (after resume) finishes the trace.
  ///
  /// [offeredTools] and [offeredOverrides] are what this run has already been
  /// told about. Running a tool can load a plugin — `load_skill` — so what the
  /// resume carries is whatever the enabled set has gained since, in both
  /// directions it can gain: definitions to add, and server tools to drop.
  Future<void> _runClientTool(
    PersonalityToolCallClient event,
    String conversationId,
    Set<String> offeredTools,
    Set<String> offeredOverrides,
    CancelToken cancelToken,
  ) async {
    // The model calls a client-owned tool under the server's namespace; the
    // registry holds it under the name the app gave it.
    final called = unnamespacedToolName(event.name);
    final tools = ref.read(pluginToolsProvider);
    final tool = called == null
        ? null
        : tools.where((t) => t.name == called).firstOrNull;

    final timeout = ref.read(clientToolExecutionTimeoutProvider);
    String result;
    if (tool == null) {
      result = 'Error: unknown tool "${event.name}"';
    } else {
      try {
        result = await _executeWithDeadline(
          tool.execute(event.arguments),
          timeout: timeout,
          cancelToken: cancelToken,
        );
      } on _ClientToolCanceledException {
        return;
      } on TimeoutException {
        result =
            'Error: tool "${event.name}" timed out after '
            '${timeout.inSeconds}s';
      } catch (error) {
        result = 'Error: $error';
      }
    }

    if (_disposed || cancelToken.isCancelled) return;

    final additions = [
      for (final candidate in ref.read(pluginToolsProvider))
        if (!offeredTools.contains(candidate.name)) candidate,
    ];
    offeredTools.addAll(additions.map((tool) => tool.name));

    final overrideAdditions = [
      for (final name in ref.read(pluginOverridesProvider))
        if (!offeredOverrides.contains(name)) name,
    ];
    offeredOverrides.addAll(overrideAdditions);

    if (event.runId.isEmpty) return;
    try {
      await _api.submitClientToolResult(
        conversationId: conversationId,
        runId: event.runId,
        toolCallId: event.id,
        result: result,
        clientTools: additions,
        overrides: overrideAdditions,
      );
    } catch (error) {
      // The run may have already timed out server-side; surface the failure
      // rather than leaving the trace spinning.
      if (!_disposed) _fail(error);
    }
  }

  /// Races a client tool's execution future against [timeout] and
  /// [cancelToken], so neither a hung tool nor a user stop can wedge the turn.
  Future<String> _executeWithDeadline(
    Future<String> execution, {
    required Duration timeout,
    required CancelToken cancelToken,
  }) {
    if (cancelToken.isCancelled) {
      return Future<String>.error(const _ClientToolCanceledException());
    }
    final completer = Completer<String>();
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('Client tool execution timed out', timeout),
        );
      }
    });
    cancelToken.whenCancel.then((_) {
      if (!completer.isCompleted) {
        completer.completeError(const _ClientToolCanceledException());
      }
    });
    execution.then(
      (value) {
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    return completer.future.whenComplete(timer.cancel);
  }

  /// Stops the running turn. The stream is aborted locally and, once the server
  /// has accepted a run, a durable cancellation is requested so the worker
  /// stops on every instance rather than carrying on invisibly.
  void stop() {
    final conversationId = state.conversationId;
    final runId = _currentRunId;
    _cancelToken?.cancel();
    _cancelToken = null;
    if (conversationId != null && runId != null && runId.isNotEmpty) {
      unawaited(
        _api.cancelRun(conversationId, runId).catchError((Object _) {}),
      );
    }
    _jobToolCallIds.clear();
    _set(
      state.copyWith(clearPendingQuestion: true, clearPendingApproval: true),
    );
  }

  void toggleTrace(int index) {
    if (index < 0 || index >= state.bubbles.length) return;
    final bubble = state.bubbles[index];
    if (bubble.kind != InsightBubbleKind.thinking &&
        bubble.kind != InsightBubbleKind.tool) {
      return;
    }
    final bubbles = List.of(state.bubbles);
    bubbles[index] = bubble.copyWith(
      collapsed: !bubble.collapsed,
      touched: true,
    );
    _set(state.copyWith(bubbles: bubbles));
  }

  // ── Stream handling ──────────────────────────────────────────────────────

  void _handleEvent(PersonalityRunEvent event, int turnId) {
    switch (event) {
      case PersonalityRunStarted(:final runId):
        _currentRunId = runId;
      case PersonalityRunAttemptStarted():
        // A retry restarted this model turn; the next deltas build a fresh row.
        break;
      case PersonalityMessageDelta(:final delta):
        _appendAssistantDelta(delta, turnId);
      case PersonalityReasoningDelta(:final delta):
        _appendReasoningDelta(delta);
      case PersonalityToolCallStarted(:final id, :final name, :final arguments):
        _ensureToolBubble(id, name, arguments);
      case PersonalityToolCallClient(
        :final id,
        :final jobId,
        :final name,
        :final arguments,
      ):
        // The run paused on a call this device must answer; the server emits
        // tool_call.completed once the resumed result is replayed.
        if (jobId.isNotEmpty) _jobToolCallIds[jobId] = id;
        _ensureToolBubble(id, name, arguments);
      case PersonalityToolCallCompleted(
        :final id,
        :final jobId,
        :final name,
        :final arguments,
        :final result,
      ):
        if (jobId.isNotEmpty) _jobToolCallIds.remove(jobId);
        _clearPendingForJob(jobId);
        _completeToolCall(id, name, arguments, result);
      case PersonalityToolCallInterrupted(
        :final id,
        :final jobId,
        :final name,
        :final error,
      ):
        _jobToolCallIds.remove(jobId);
        _clearPendingForJob(jobId);
        _completeToolCall(
          id,
          name,
          const {},
          'Error: ${error.isEmpty ? 'tool interrupted' : error}',
        );
      case PersonalityToolOutput(:final jobId, :final stream, :final delta):
        _appendToolOutput(jobId, stream, delta);
      case PersonalityToolApprovalRequired(
        :final runId,
        :final jobId,
        :final id,
        :final name,
        :final arguments,
        :final reason,
      ):
        _jobToolCallIds[jobId] = id;
        _ensureToolBubble(id, name, arguments);
        _set(
          state.copyWith(
            pendingApproval: InsightPendingApproval(
              runId: runId.isNotEmpty ? runId : (_currentRunId ?? ''),
              jobId: jobId,
              toolCallId: id,
              name: name,
              arguments: arguments,
              reason: reason,
            ),
          ),
        );
      case PersonalityRunAwaitingInput(
        :final runId,
        :final jobId,
        :final kind,
        :final request,
      ):
        _handleAwaitingInput(runId, jobId, kind, request);
      case PersonalityRunContinued(:final runId):
        if (state.pendingContinue == null ||
            state.pendingContinue!.runId == runId) {
          _set(state.copyWith(clearPendingContinue: true));
        }
      case PersonalityRunCompleted(:final content, :final messageId):
        _completeTurn(content, turnId, messageId: messageId);
      case PersonalityUsageReported(:final usage, :final runId):
        final effectiveRunId = runId.isNotEmpty
            ? runId
            : (_currentRunId ?? '');
        _applyUsage(usage, turnId, runId: effectiveRunId);
      case PersonalityRunFailed(:final error):
        // The run is over; surface it as a failed turn.
        _set(
          state.copyWith(
            error: error,
            clearPendingQuestion: true,
            clearPendingApproval: true,
            clearPendingContinue: true,
          ),
        );
      case PersonalityRunCanceled():
        _set(
          state.copyWith(
            clearPendingQuestion: true,
            clearPendingApproval: true,
            clearPendingContinue: true,
          ),
        );
    }
  }

  void _handleAwaitingInput(
    String eventRunId,
    String jobId,
    String kind,
    Map<String, dynamic>? request,
  ) {
    final runId = eventRunId.isNotEmpty ? eventRunId : (_currentRunId ?? '');
    final normalizedKind = kind.trim().toLowerCase();
    if (normalizedKind == 'continue_required') {
      final payload = request ?? const <String, dynamic>{};
      int intField(String key) =>
          int.tryParse(payload[key]?.toString() ?? '') ?? 0;
      _set(
        state.copyWith(
          pendingContinue: InsightPendingContinue(
            runId: runId,
            reason: payload['reason']?.toString() ?? '',
            message: payload['message']?.toString() ?? '',
            turnsUsed: intField('turns_used'),
            maxTurns: intField('max_turns'),
            elapsedSeconds: intField('elapsed_seconds'),
            maxDurationSeconds: intField('max_duration_seconds'),
          ),
          clearPendingQuestion: true,
          clearPendingApproval: true,
        ),
      );
      return;
    }
    if (normalizedKind == 'question') {
      final questions = parseSnAskUserQuestions(request);
      if (questions.isEmpty) return;
      _set(
        state.copyWith(
          pendingQuestion: InsightPendingQuestion(
            runId: runId,
            jobId: jobId,
            questions: questions,
          ),
          clearPendingApproval: true,
          clearPendingContinue: true,
        ),
      );
      return;
    }
    if (normalizedKind == 'approval') {
      final existing = state.pendingApproval;
      if (existing == null || existing.jobId != jobId) {
        _set(
          state.copyWith(
            pendingApproval: InsightPendingApproval(runId: runId, jobId: jobId),
            clearPendingQuestion: true,
            clearPendingContinue: true,
          ),
        );
      }
    }
  }

  void _clearPendingForJob(String jobId) {
    if (jobId.isEmpty) return;
    final question = state.pendingQuestion;
    final approval = state.pendingApproval;
    if ((question?.jobId == jobId) || (approval?.jobId == jobId)) {
      _set(
        state.copyWith(
          clearPendingQuestion: question?.jobId == jobId,
          clearPendingApproval: approval?.jobId == jobId,
        ),
      );
    }
  }

  void _ensureToolBubble(
    String id,
    String name,
    Map<String, dynamic> arguments,
  ) {
    final bubbles = List.of(state.bubbles);
    final index = bubbles.lastIndexWhere(
      (bubble) => bubble.toolCallId != null && bubble.toolCallId == id,
    );
    if (index >= 0) {
      final current = bubbles[index];
      bubbles[index] = current.copyWith(
        text: current.text.trim().isEmpty ? name : current.text,
        toolArgs: arguments.isEmpty ? current.toolArgs : arguments,
      );
      _set(state.copyWith(bubbles: bubbles));
      return;
    }
    _startToolBubble(id, name, arguments);
  }

  void _appendToolOutput(String jobId, String stream, String delta) {
    if (jobId.isEmpty || delta.isEmpty) return;
    final callId = _jobToolCallIds[jobId];
    if (callId == null) return;
    final bubbles = List.of(state.bubbles);
    final index = bubbles.lastIndexWhere(
      (bubble) => bubble.toolCallId != null && bubble.toolCallId == callId,
    );
    if (index < 0) return;
    final bubble = bubbles[index];
    final existing = bubble.toolResult ?? '';
    final combined = existing + delta;
    final capped = combined.length > 65536
        ? combined.substring(combined.length - 65536)
        : combined;
    bubbles[index] = bubble.copyWith(toolResult: capped, toolRunning: true);
    _set(state.copyWith(bubbles: bubbles));
  }

  /// The finished run's tokens, attached to the reply it belongs to.
  ///
  /// The per-conversation total is then re-read from the server rather than
  /// adjusted locally, so it stays the number every other client sees. A turn
  /// that produced no assistant row (a chat agent that only called tools) has
  /// nothing to attach to; its tokens still land in that total.
  void _applyUsage(SnRunUsage usage, int turnId, {String runId = ''}) {
    final bubbles = List.of(state.bubbles);
    final index = bubbles.lastIndexWhere(
      (b) => b.turnId == turnId && b.kind == InsightBubbleKind.assistant,
    );
    if (index >= 0) {
      bubbles[index] = bubbles[index].copyWith(
        usage: usage,
        runId: runId.isNotEmpty ? runId : null,
      );
      _set(state.copyWith(bubbles: bubbles));
      if (runId.isNotEmpty) {
        unawaited(_fetchRunCost(runId, turnId: turnId));
      }
    }
    unawaited(_refreshUsage());
  }

  /// Fetches the billed Golds cost for a completed run and stamps it onto the
  /// matching assistant bubble. Because the server writes the billing row right
  /// after committing `run.completed`, this retries once briefly if the ledger
  /// entry has not yet landed.
  Future<void> _fetchRunCost(String runId, {int? turnId}) async {
    final conversationId = state.conversationId;
    if (conversationId == null || runId.isEmpty) return;
    SnRunCost? cost;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      if (_disposed || state.conversationId != conversationId) return;
      try {
        final found = await _api.runBillingCost(runId);
        if (found != null && found.currency.isNotEmpty) {
          cost = found;
          if (found.hasNonZeroAmount) break;
        }
      } catch (_) {
        return;
      }
    }
    if (cost == null || _disposed || state.conversationId != conversationId) {
      return;
    }
    final bubbles = List.of(state.bubbles);
    final index = bubbles.lastIndexWhere(
      (b) =>
          b.kind == InsightBubbleKind.assistant &&
          ((b.runId != null && b.runId == runId) ||
              (turnId != null && b.turnId == turnId)),
    );
    if (index < 0) return;
    final currentUsage = bubbles[index].usage;
    if (currentUsage == null) return;
    bubbles[index] = bubbles[index].copyWith(
      usage: currentUsage.copyWith(
        costAmount: cost.amount,
        costCurrency: cost.currency,
      ),
    );
    _set(state.copyWith(bubbles: bubbles));
  }

  /// Hydrates persisted assistant bubbles with their billed cost from the
  /// account's recent billing ledger. Best-effort and informational only.
  Future<void> _hydrateConversationCosts(String conversationId) async {
    final hasRunIds = state.bubbles.any(
      (b) =>
          b.kind == InsightBubbleKind.assistant &&
          b.runId != null &&
          b.runId!.isNotEmpty &&
          b.usage != null &&
          !b.usage!.hasCost,
    );
    if (!hasRunIds) return;
    try {
      final costs = await _api.recentRunBillingCosts(take: 50);
      if (_disposed ||
          state.conversationId != conversationId ||
          costs.isEmpty) {
        return;
      }
      var changed = false;
      final bubbles = List.of(state.bubbles);
      for (var i = 0; i < bubbles.length; i++) {
        final b = bubbles[i];
        if (b.kind != InsightBubbleKind.assistant) continue;
        final runId = b.runId;
        final usage = b.usage;
        if (runId == null || runId.isEmpty || usage == null) continue;
        final cost = costs[runId];
        if (cost == null || cost.currency.isEmpty) continue;
        bubbles[i] = b.copyWith(
          usage: usage.copyWith(
            costAmount: cost.amount,
            costCurrency: cost.currency,
          ),
        );
        changed = true;
      }
      if (changed) {
        _set(state.copyWith(bubbles: bubbles));
      }
    } catch (_) {
      // Informational only.
    }
  }

  /// Non-destructively shakes heavy payloads from the active conversation's
  /// model replay context.
  Future<SnShakeConversationResult> shakeConversation() async {
    final conversationId = state.conversationId;
    if (conversationId == null) {
      throw const PersonalityException('No active conversation to shake.');
    }
    final result = await _api.shakeConversation(conversationId);
    if (!_disposed && state.conversationId == conversationId) {
      unawaited(_refreshUsage());
    }
    return result;
  }

  /// Manually compacts the active conversation's context, optionally guided by
  /// user [instructions].
  Future<SnCompactConversationResult> compactConversation({
    int? keepRecent,
    String? instructions,
  }) async {
    final conversationId = state.conversationId;
    if (conversationId == null) {
      throw const PersonalityException('No active conversation to compact.');
    }
    final result = await _api.compactConversation(
      conversationId,
      keepRecent: keepRecent,
      instructions: instructions,
    );
    if (!_disposed && state.conversationId == conversationId) {
      unawaited(_refreshUsage());
    }
    return result;
  }

  /// Forks a conversation (defaulting to the active one) into a new independent
  /// thread, optionally up to [upToMessageId], and opens the forked thread.
  Future<SnForkConversationResult> forkConversation({
    String? conversationId,
    String? upToMessageId,
    String? title,
    bool openFork = true,
  }) async {
    final targetId = conversationId ?? state.conversationId;
    if (targetId == null || targetId.isEmpty) {
      throw const PersonalityException('No active conversation to fork.');
    }
    final result = await _api.forkConversation(
      targetId,
      upToMessageId: upToMessageId,
      title: title,
    );
    ref.invalidate(personalityConversationsProvider);
    if (openFork && !_disposed && result.id.isNotEmpty) {
      await openConversation(result.id);
    }
    return result;
  }

  /// Reads the conversation's running token total. Failures are swallowed:
  /// the counter is informational and must never fail a finished turn.
  Future<void> _refreshUsage() async {
    final conversationId = state.conversationId;
    if (conversationId == null) {
      _set(state.copyWith(clearConversationUsage: true));
      return;
    }
    try {
      final usage = await _api.conversationUsage(conversationId);
      if (_disposed || state.conversationId != conversationId) return;
      _set(state.copyWith(conversationUsage: usage));
    } catch (_) {
      // Informational only.
    }
  }

  /// A tool call is in flight: both server-executed and client-executed calls
  /// render the same running row, completed later by `tool_call.completed`.
  void _startToolBubble(
    String id,
    String name,
    Map<String, dynamic> arguments,
  ) {
    final fold = _traceFold();
    _set(
      state.copyWith(
        bubbles: [
          ...state.bubbles,
          InsightBubble(
            kind: InsightBubbleKind.tool,
            text: name,
            toolCallId: id,
            toolArgs: arguments,
            toolRunning: true,
            collapsed: fold.collapsed,
            touched: fold.touched,
          ),
        ],
      ),
    );
  }

  /// The fold state a new trace row opens in: the state of the trace above it,
  /// the reader's pin included.
  ///
  /// A folded log therefore stays folded thought after thought, and a reader
  /// who opened one keeps getting them opened, instead of every new thought
  /// resetting to expanded — or to folded — under the cursor.
  ({bool collapsed, bool touched}) _traceFold() {
    for (final bubble in state.bubbles.reversed) {
      if (bubble.kind == InsightBubbleKind.thinking ||
          bubble.kind == InsightBubbleKind.tool) {
        return (collapsed: bubble.collapsed, touched: bubble.touched);
      }
    }
    // Nothing above it: the first trace of a turn streams open, so the work is
    // visible as it happens.
    return (collapsed: false, touched: false);
  }

  void _appendReasoningDelta(String delta) {
    final bubbles = List.of(state.bubbles);
    final last = bubbles.lastOrNull;
    if (last != null &&
        last.kind == InsightBubbleKind.thinking &&
        last.streaming) {
      bubbles[bubbles.length - 1] = last.copyWith(text: last.text + delta);
    } else {
      final fold = _traceFold();
      bubbles.add(
        InsightBubble(
          kind: InsightBubbleKind.thinking,
          text: delta,
          streaming: true,
          collapsed: fold.collapsed,
          touched: fold.touched,
        ),
      );
    }
    _set(state.copyWith(bubbles: bubbles));
  }

  /// Appends one reply delta to the turn's open text.
  ///
  /// A reply reaches the log as it is written: deltas join the row the turn is
  /// already filling, and a reply that resumes after a tool call opens a new
  /// one. Blank lines are just text inside a row — one chunk of reply, one
  /// bubble — so the model's own paragraphing never re-splits a message.
  void _appendAssistantDelta(String delta, int turnId) {
    // The reply has started; reasoning is over.
    _foldThinking();
    final bubbles = List.of(state.bubbles);
    final last = bubbles.lastOrNull;
    if (last != null &&
        last.kind == InsightBubbleKind.assistant &&
        last.turnId == turnId) {
      bubbles[bubbles.length - 1] = last.copyWith(text: last.text + delta);
    } else {
      bubbles.add(
        InsightBubble(
          kind: InsightBubbleKind.assistant,
          text: delta,
          streaming: true,
          turnId: turnId,
          time: DateTime.now(),
        ),
      );
    }
    _set(state.copyWith(bubbles: bubbles));
  }

  void _completeToolCall(
    String id,
    String name,
    Map<String, dynamic> arguments,
    String result,
  ) {
    final bubbles = List.of(state.bubbles);
    final index = bubbles.lastIndexWhere(
      (b) => b.toolCallId != null && b.toolCallId == id,
    );
    if (index >= 0) {
      final bubble = bubbles[index];
      bubbles[index] = bubble.copyWith(
        toolRunning: false,
        toolResult: result,
        toolArgs: arguments,
        collapsed: bubble.touched ? bubble.collapsed : true,
      );
    } else {
      final fold = _traceFold();
      bubbles.add(
        InsightBubble(
          kind: InsightBubbleKind.tool,
          text: name,
          toolCallId: id,
          toolArgs: arguments,
          toolResult: result,
          collapsed: fold.collapsed,
          touched: fold.touched,
        ),
      );
    }
    _set(state.copyWith(bubbles: bubbles));
  }

  /// Ends the turn with the authoritative text of its final reply.
  ///
  /// That text is only the last model call's: a turn that wrote, called a
  /// tool, then wrote again persisted the earlier text as its own assistant
  /// message, and the stream already rendered it. So the rows this replaces
  /// are the trailing assistant rows of [turnId] — the ones the final call
  /// streamed — and the chunks before them stand as they were written.
  void _completeTurn(String content, int turnId, {String messageId = ''}) {
    final bubbles = List.of(state.bubbles);
    var start = bubbles.length;
    while (start > 0 &&
        bubbles[start - 1].kind == InsightBubbleKind.assistant &&
        bubbles[start - 1].turnId == turnId) {
      start--;
    }
    final trimmed = content.trim();
    bubbles.replaceRange(start, bubbles.length, [
      if (trimmed.isNotEmpty)
        InsightBubble(
          kind: InsightBubbleKind.assistant,
          text: trimmed,
          turnId: turnId,
          messageId: messageId.trim().isEmpty ? null : messageId.trim(),
          time: start < bubbles.length ? bubbles[start].time : DateTime.now(),
        ),
    ]);
    _set(state.copyWith(bubbles: bubbles));
    _foldThinking();
  }

  /// The reply started or the turn ended; fold every open reasoning trace
  /// unless the reader pinned it.
  void _foldThinking() {
    final bubbles = List.of(state.bubbles);
    var changed = false;
    for (var i = 0; i < bubbles.length; i++) {
      final bubble = bubbles[i];
      if (bubble.kind != InsightBubbleKind.thinking || !bubble.streaming) {
        continue;
      }
      bubbles[i] = bubble.copyWith(
        streaming: false,
        collapsed: bubble.touched ? bubble.collapsed : true,
      );
      changed = true;
    }
    if (changed) _set(state.copyWith(bubbles: bubbles));
  }

  /// A turn ended while rows still showed as running (abort or error): log
  /// them as interrupted rather than leaving them spinning.
  void _finalizeTurn() {
    final bubbles = <InsightBubble>[];
    for (final bubble in state.bubbles) {
      var next = bubble;
      if (next.streaming) {
        next = next.copyWith(
          streaming: false,
          collapsed: next.kind == InsightBubbleKind.thinking && !next.touched
              ? true
              : next.collapsed,
        );
      }
      if (next.kind == InsightBubbleKind.tool && next.toolRunning) {
        next = next.copyWith(
          toolRunning: false,
          toolResult: next.toolResult ?? kPersonalityToolResultInterrupted,
          collapsed: next.touched ? next.collapsed : true,
        );
      }
      if (next.kind == InsightBubbleKind.assistant &&
          next.text.trim().isEmpty) {
        continue;
      }
      bubbles.add(next);
    }
    _set(state.copyWith(bubbles: bubbles));
  }
}

/// Replays a persisted message into rows, exactly like the live stream does.
List<InsightBubble> _bubblesFromMessage(SnPersonalityMessage message) {
  switch (message.role) {
    case 'assistant':
      final bubbles = <InsightBubble>[];
      final reasoning = message.reasoningContent;
      if (reasoning != null) {
        bubbles.add(
          InsightBubble(
            kind: InsightBubbleKind.thinking,
            text: reasoning,
            collapsed: true,
          ),
        );
      }
      for (final call in message.toolCalls) {
        bubbles.add(
          InsightBubble(
            kind: InsightBubbleKind.tool,
            text: call.name,
            toolCallId: call.id,
            toolArgs: parsePersonalityToolArguments(call.arguments),
            toolResult: kPersonalityToolResultEarlierTurn,
            collapsed: true,
          ),
        );
      }
      final content = message.content.trim();
      if (content.isNotEmpty) {
        bubbles.add(
          InsightBubble(
            kind: InsightBubbleKind.assistant,
            text: content,
            runId: message.runId,
            messageId: message.id,
            usage: message.usage,
            time: message.createdAt,
          ),
        );
      }
      return bubbles;
    case 'user':
      final content = message.content.trim();
      final attachments = _attachmentsFromMessage(message);
      if (content.isEmpty && attachments.isEmpty) return const [];
      return [
        InsightBubble(
          kind: InsightBubbleKind.user,
          text: content,
          messageId: message.id,
          attachments: attachments,
          time: message.createdAt,
        ),
      ];
    default:
      // Tool results belong to the call above them; skip orphaned rows.
      return const [];
  }
}

bool _isAbort(Object error) =>
    error is DioException && error.type == DioExceptionType.cancel;

/// The files a persisted user turn carried: the parts the model was handed, or
/// — for rows written before parts were stored — the drive ids alone.
List<InsightAttachment> _attachmentsFromMessage(SnPersonalityMessage message) {
  if (message.inputParts.isEmpty) {
    return [
      for (final id in message.attachmentIds) InsightAttachment(fileId: id),
    ];
  }
  return [
    for (final part in message.inputParts)
      if (part.type == 'text')
        InsightAttachment(
          text: part.text ?? '',
          name: part.name ?? '',
          isText: true,
        )
      else if ((part.attachmentId ?? '').isNotEmpty)
        InsightAttachment(fileId: part.attachmentId),
  ];
}

/// The name a pasted block is shown and labelled under: `Pasted text
/// 2026-10-02 143005.txt`. The stamp keeps two pastes in one message apart.
String _pastedTextFileName(DateTime now) {
  String two(int value) => value.toString().padLeft(2, '0');
  final date = '${now.year}-${two(now.month)}-${two(now.day)}';
  final time = '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  return 'Pasted text $date $time.txt';
}
