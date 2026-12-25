import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:persynth/auth/solar_auth_controller.dart';
import 'package:persynth/auth/solar_sign_in_panel.dart';
import 'package:persynth/personality/insight_chat_controller.dart';
import 'package:persynth/personality/interaction_providers.dart';
import 'package:persynth/personality/model_settings.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/personality_service.dart';
import 'package:persynth/personality/reasoning_settings.dart';
import 'package:persynth/router.dart';
import 'package:persynth/screens/ai_console_tabs.dart';
import 'package:persynth/screens/conversation_context_menus.dart';
import 'package:persynth/screens/inbox_sheet.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/app_sheet.dart';
import 'package:persynth/widgets/ask_user_form.dart';
import 'package:persynth/widgets/scroll_edge_fade.dart';
import 'package:persynth/widgets/drive_image.dart';
import 'package:persynth/widgets/media_lightbox.dart';
import 'package:persynth/widgets/message_markdown.dart';
import 'package:super_context_menu/super_context_menu.dart';

/// Insight: a live conversation with a personality agent, with the account's
/// other threads in a responsive sidebar.
///
/// Port of FloatLand's `pages/pet/index.vue` thread log (user bubbles, streamed
/// replies, reasoning traces, tool traces) rendered with this app's chat
/// chrome.
@RoutePage()
class ConversationPage extends HookConsumerWidget {
  const ConversationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chat = ref.watch(insightChatControllerProvider);
    final controller = ref.read(insightChatControllerProvider.notifier);
    final authStatus = ref.watch(
      solarAuthStateProvider.select((state) => state.status),
    );
    // A session the server no longer honours — or none at all — is a status of
    // this screen, not a banner over it: nothing here can send until the
    // account is signed in again, so the chat surface is replaced by the
    // sign-in that fixes it. A sign-in under way is one of those states: the
    // panel holding its code stays where the reader is, which is the point.
    final unauthorized =
        authStatus != SolarAuthStatus.signedIn || chat.unauthorized;
    final agents =
        ref.watch(personalityAgentsProvider).value ??
        const <SnPersonalityAgent>[];
    // The desktop chat sends on Enter.
    const enterToSend = true;

    final inputController = useTextEditingController();
    final focusNode = useFocusNode();
    // The paste detector needs the text as it was before the field last
    // changed; the guard swallows the change it makes while taking a pasted
    // block back out of the field.
    final lastInput = useRef('');
    final restoringInput = useRef(false);

    final agentId = chat.agentId ?? (agents.isEmpty ? null : agents.first.id);
    final agentName = _agentLabel(agents, agentId);
    final agentDescription = _agentDescription(agents, agentId);
    final conversationUsage = chat.conversationUsage;

    // The chat opens on the agent's persistent main conversation, so the bot
    // itself is the surface — not a directory of every thread the account has
    // ever opened. A draft started with New chat keeps the same agent, so this
    // hook does not re-fire for it; a fresh sign-in or an agent switch lands
    // on that agent's main thread again.
    useEffect(() {
      if (unauthorized || agentId == null) return null;
      final current = ref.read(insightChatControllerProvider);
      if (current.busy || current.conversationId != null) return null;
      // A hook body runs inside build, where riverpod forbids raising state;
      // the open starts on the next microtask, once the frame is done.
      unawaited(
        Future<void>.microtask(
          () => controller.ensureMainConversation(agentId),
        ),
      );
      return null;
    }, [agentId, unauthorized]);

    void handleSend() {
      if (chat.busy) return;
      // The send button is disabled while a queued file is still going up, or
      // after one failed; Enter has to hold the same line, or a turn could leave
      // without the attachment it was written for.
      if (chat.attachmentsUploading || chat.attachmentsFailed) return;
      final text = inputController.text;
      if (text.trim().isEmpty && chat.pendingAttachments.isEmpty) return;
      inputController.clear();
      focusNode.requestFocus();
      controller.send(text);
    }

    /// A block pasted whole into the field becomes an attachment instead: the
    /// composer keeps the message, the document keeps the document — and stays
    /// editable, since the text has not left this device yet.
    void handleInputChanged(String value) {
      final previous = lastInput.value;
      lastInput.value = value;
      if (restoringInput.value) {
        restoringInput.value = false;
        return;
      }
      final inserted = _insertedBlock(previous, value);
      if (inserted == null ||
          inserted.text.length < kPasteTextAttachmentChars) {
        return;
      }
      restoringInput.value = true;
      inputController.value = TextEditingValue(
        text: previous,
        selection: TextSelection.collapsed(offset: inserted.start),
      );
      controller.attachText(inserted.text);
    }

    Future<void> editTextAttachment(int index) async {
      if (index < 0 || index >= chat.pendingAttachments.length) return;
      final attachment = chat.pendingAttachments[index];
      if (!attachment.isText) return;
      final edited = await showAppSheet<String>(
        context,
        title: attachment.name.trim().isEmpty
            ? 'textAttachment'.tr()
            : attachment.name,
        heightFactor: 0.75,
        scrollable: false,
        builder: (_) => _TextAttachmentSheet(text: attachment.text ?? ''),
      );
      if (edited == null || !context.mounted) return;
      controller.updatePendingText(index, edited);
    }

    /// Picks images and hands them to the queue, which uploads them and reports
    /// on each tile as it goes. Nothing here waits for the network: the reader
    /// sees the files they chose, and a second pick joins the first.
    Future<void> pickAttachments() async {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      if (picked.isEmpty || !context.mounted) return;
      controller.queueImages([
        for (final file in picked)
          if (file.path case final path?)
            InsightPickedImage(
              name: file.name,
              path: path,
              byteSize: file.lengthSync(),
              contentType: _imageContentType(file.extension),
            ),
      ]);
    }

    /// Opens the attach sheet and carries out what it hands back: a file the
    /// drive already holds is linked by id, and nothing leaves this device; the
    /// reader's own device is a pick, which uploads as it always has.
    Future<void> attach() async {
      final selection = await showModalBottomSheet<_AttachSelection>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) =>
            _AttachmentSheet(onClose: () => Navigator.of(sheetContext).pop()),
      );
      if (selection == null || !context.mounted) return;
      final file = selection.file;
      if (file == null) {
        await pickAttachments();
        return;
      }
      controller.linkCloudFile(fileId: file.id, name: file.displayName);
    }

    /// Opens the agent switcher: the header is the bot's contact card.
    Future<void> openAgentSheet() async {
      if (agents.isEmpty) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) {
          final sheetScheme = Theme.of(sheetContext).colorScheme;
          return SheetScaffold(
            titleText: 'agents'.tr(),
            onClose: () => Navigator.of(sheetContext).pop(),
            child: ScrollEdgeFade(
              builder: (context, scrollController) => ListView(
                controller: scrollController,
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  SolSpace.sm,
                  0,
                  SolSpace.sm,
                  SolSpace.sm,
                ),
                children: [
                  for (final agent in agents)
                    ListTile(
                      enabled: !chat.busy,
                      selected: agent.id == agentId,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: SolSpace.md,
                        vertical: SolSpace.xs,
                      ),
                      leading: _BotAvatar(
                        size: 36,
                        busy: chat.busy && agent.id == agentId,
                        ringColor: sheetScheme.surfaceContainerLow,
                      ),
                      title: Text(
                        agent.name.trim().isEmpty
                            ? 'unnamedAgent'.tr()
                            : agent.name.trim(),
                        style: theme.textTheme.titleSmall,
                      ),
                      subtitle: (agent.description?.trim() ?? '').isEmpty
                          ? null
                          : Text(
                              agent.description!.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: agent.id == agentId
                          ? Icon(
                              Symbols.check_circle_rounded,
                              color: sheetScheme.primary,
                            )
                          : null,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        if (agent.id != agentId)
                          controller.selectAgent(agent.id);
                      },
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    // Threads live in a second-level menu: the app opens on the main
    // conversation, and the account's other threads, groups and archives stay
    // one tap away in a sheet rather than occupying a permanent sidebar.
    void openConversationsSheet() {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => SheetScaffold(
          titleText: 'conversations'.tr(),
          onClose: () => Navigator.of(sheetContext).pop(),
          child: _ConversationList(
            activeId: chat.conversationId,
            activeAgentId: agentId,
            onOpenMain: agentId == null
                ? null
                : () {
                    Navigator.pop(sheetContext);
                    controller.openMainConversation(agentId);
                  },
            onSelect: (id) {
              Navigator.pop(sheetContext);
              controller.openConversation(id);
            },
          ),
        ),
      );
    }

    Future<void> openInboxSheet() async {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => InboxSheet(
          onOpenConversation: (id) {
            Navigator.of(sheetContext).maybePop();
            controller.openConversation(id);
          },
        ),
      );
    }

    final mainContent = Column(
      children: [
        if (!unauthorized && chat.error != null)
          _ErrorBanner(
            message: chat.error!,
            onDismiss: controller.dismissError,
          ),
        Expanded(
          child: unauthorized
              ? _UnauthorizedState(
                  // Without a session, what ended is the session; the refusal
                  // copy belongs to one that is still there and was turned away.
                  signedOut: authStatus != SolarAuthStatus.signedIn,
                  agentName: agentName,
                  // A refusal that does not hold is the reader's to dismiss;
                  // without a session there is nothing here to retry.
                  onRetry: chat.unauthorized
                      ? controller.clearUnauthorized
                      : null,
                )
              : _InsightThread(
                  bubbles: chat.bubbles,
                  agentName: agentName,
                  agentDescription: agentDescription,
                  loading: chat.loadingConversation,
                  busy: chat.busy,
                  onToggleTrace: controller.toggleTrace,
                ),
        ),
        if (!unauthorized &&
            (chat.pendingQuestion != null ||
                chat.pendingApproval != null ||
                chat.pendingContinue != null))
          _RunInputPrompt(
            question: chat.pendingQuestion,
            approval: chat.pendingApproval,
            pendingContinue: chat.pendingContinue,
            onAnswer: controller.answerPendingQuestion,
            onDecision: controller.decidePendingApproval,
            onContinue: controller.continuePendingRun,
          ),
        if (!unauthorized)
          _Composer(
            controller: inputController,
            focusNode: focusNode,
            attachments: chat.pendingAttachments,
            busy: chat.busy,
            enterToSend: enterToSend,
            usage: conversationUsage,
            conversationId: chat.conversationId,
            onSend: handleSend,
            onStop: controller.stop,
            onInputChanged: handleInputChanged,
            onAttach: attach,
            onEditAttachment: chat.busy ? null : editTextAttachment,
            onRemoveAttachment: chat.busy
                ? null
                : controller.removePendingAttachment,
            onRetryAttachment: chat.busy ? null : controller.retryAttachment,
          ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: InkWell(
          borderRadius: BorderRadius.circular(SolRadius.md),
          onTap: agents.isEmpty ? null : openAgentSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _BotAvatar(
                  size: 34,
                  busy: chat.busy,
                  ringColor: scheme.surfaceContainer,
                ),
                const Gap(10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              agentName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (agents.length > 1) ...[
                            const Gap(2),
                            Icon(
                              Symbols.expand_more_rounded,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                      Text(
                        chat.busy ? 'thinkingStatus'.tr() : 'onlineStatus'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: chat.busy
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          _InboxButton(onPressed: openInboxSheet),
          IconButton(
            tooltip: 'conversations'.tr(),
            onPressed: openConversationsSheet,
            icon: const Icon(Symbols.forum_rounded),
          ),
          IconButton(
            tooltip: 'newChat'.tr(),
            onPressed: chat.busy ? null : controller.newConversation,
            icon: const Icon(Symbols.edit_square_rounded),
          ),
          IconButton(
            tooltip: 'settings'.tr(),
            onPressed: () => context.router.push(const SettingsRoute()),
            icon: const Icon(Symbols.tune_rounded),
          ),
          const Gap(4),
        ],
      ),
      // One conversation surface, edge to edge: the main chat is the app, and
      // every other thread is behind the header's conversations sheet.
      body: mainContent,
    );
  }
}

String _agentLabel(List<SnPersonalityAgent> agents, String? agentId) {
  if (agentId == null) return 'conversation'.tr();
  for (final agent in agents) {
    if (agent.id != agentId) continue;
    final name = agent.name.trim();
    return name.isEmpty ? 'unnamedAgent'.tr() : name;
  }
  return 'conversation'.tr();
}

String? _agentDescription(List<SnPersonalityAgent> agents, String? agentId) {
  if (agentId == null) return null;
  for (final agent in agents) {
    if (agent.id != agentId) continue;
    final description = agent.description?.trim() ?? '';
    return description.isEmpty ? null : description;
  }
  return null;
}

/// The inbox action with the account's open-item count, quietly absent while
/// there is nothing waiting.
class _InboxButton extends ConsumerWidget {
  const _InboxButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = ref.watch(agentInboxProvider).value?.counts;
    final count = counts?.total ?? 0;
    return IconButton(
      tooltip: 'inbox'.tr(),
      onPressed: onPressed,
      icon: Badge.count(
        count: count,
        isLabelVisible: count > 0,
        child: const Icon(Symbols.inbox_rounded),
      ),
    );
  }
}

/// Sits above the composer while the open run waits for this caller: either an
/// `ask_user` form or a node-tool approval card. Answered inline so the turn
/// stays where the reader started it; the inbox sheet reaches the same jobs
/// when the conversation is closed.
class _RunInputPrompt extends StatelessWidget {
  const _RunInputPrompt({
    required this.question,
    required this.approval,
    required this.pendingContinue,
    required this.onAnswer,
    required this.onDecision,
    required this.onContinue,
  });

  final InsightPendingQuestion? question;
  final InsightPendingApproval? approval;
  final InsightPendingContinue? pendingContinue;
  final Future<void> Function(List<SnAskUserAnswer> answers) onAnswer;
  final Future<void> Function(bool approved) onDecision;
  final Future<void> Function() onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pendingQuestion = question;
    final pendingApproval = approval;
    final pausedRun = pendingContinue;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.lg,
        SolSpace.sm,
        SolSpace.lg,
        SolSpace.xs,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(SolRadius.card),
            child: Padding(
              padding: const EdgeInsets.all(SolSpace.lg),
              child: pendingQuestion != null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Symbols.help_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                            const Gap(8),
                            Expanded(
                              child: Text(
                                'agentAsking'.tr(),
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const Gap(10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 280),
                          child: ScrollEdgeFade(
                            builder: (context, scrollController) =>
                                SingleChildScrollView(
                                  controller: scrollController,
                                  child: AskUserForm(
                                    questions: pendingQuestion.questions,
                                    onSubmit: onAnswer,
                                  ),
                                ),
                          ),
                        ),
                      ],
                    )
                  : pendingApproval != null
                  ? _ApprovalCard(
                      approval: pendingApproval,
                      onDecision: onDecision,
                    )
                  : pausedRun != null
                  ? _ContinueRunCard(pending: pausedRun, onContinue: onContinue)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovalCard extends StatelessWidget {
  const _ApprovalCard({required this.approval, required this.onDecision});

  final InsightPendingApproval approval;
  final Future<void> Function(bool approved) onDecision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    String args = '';
    if (approval.arguments.isNotEmpty) {
      try {
        args = const JsonEncoder.withIndent('  ').convert(approval.arguments);
      } catch (_) {
        args = approval.arguments.toString();
      }
      if (args.length > 1200) args = '${args.substring(0, 1200)}…';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Symbols.verified_user_rounded,
              size: 18,
              color: scheme.primary,
            ),
            const Gap(8),
            Expanded(
              child: Text(
                'toolApprovalRequired'.tr(),
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
        const Gap(6),
        if (approval.name.isNotEmpty)
          Text(
            'toolLabel'.tr(namedArgs: {'tool': approval.name}),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        if (approval.reason.isNotEmpty)
          Text(approval.reason, style: theme.textTheme.bodySmall),
        if (args.isNotEmpty) ...[
          const Gap(6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120),
            child: ScrollEdgeFade(
              builder: (context, scrollController) => SingleChildScrollView(
                controller: scrollController,
                child: Text(
                  args,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: PersynthFonts.mono,
                  ),
                ),
              ),
            ),
          ),
        ],
        const Gap(10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => onDecision(false),
              child: Text('deny'.tr()),
            ),
            const Gap(8),
            FilledButton(
              onPressed: () => onDecision(true),
              child: Text('approve'.tr()),
            ),
          ],
        ),
      ],
    );
  }
}

class _ContinueRunCard extends StatefulWidget {
  const _ContinueRunCard({required this.pending, required this.onContinue});

  final InsightPendingContinue pending;
  final Future<void> Function() onContinue;

  @override
  State<_ContinueRunCard> createState() => _ContinueRunCardState();
}

class _ContinueRunCardState extends State<_ContinueRunCard> {
  bool _submitting = false;

  Future<void> _continue() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onContinue();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = widget.pending.message.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Symbols.stop_circle_rounded, size: 18, color: scheme.primary),
            const Gap(8),
            Expanded(
              child: Text('runPaused'.tr(), style: theme.textTheme.titleSmall),
            ),
          ],
        ),
        const Gap(6),
        Text(
          message.isNotEmpty ? message : 'runPausedDescription'.tr(),
          style: theme.textTheme.bodySmall,
        ),
        const Gap(10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: _submitting ? null : _continue,
            icon: const Icon(Symbols.play_arrow_rounded, size: 18),
            label: Text('continueRun'.tr()),
          ),
        ),
      ],
    );
  }
}

/// The live status of the companion: idle (green) or answering (pulsing).
class _StatusDot extends StatefulWidget {
  const _StatusDot({required this.busy, this.size = 10});

  final bool busy;
  final double size;

  @override
  State<_StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<_StatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.busy) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.busy && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final unit = widget.size / 10;
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.busy)
            AnimatedBuilder(
              animation: _controller,
              builder: (context, child) => Container(
                width: 10 * (0.4 + _controller.value * 0.6) * unit,
                height: 10 * (0.4 + _controller.value * 0.6) * unit,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary.withValues(
                    alpha: 0.6 - _controller.value * 0.6,
                  ),
                ),
              ),
            ),
          Container(
            width: 8 * unit,
            height: 8 * unit,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.busy ? scheme.primary : Colors.green,
            ),
          ),
        ],
      ),
    );
  }
}

/// The companion's face in a round chip, with its live presence dot — the
/// contact avatar of the IM header and every assistant bubble group. The glyph
/// is the pet's own ASCII face, so the bot is typography rather than stock art.
const double _kBotAvatarSize = 30;
const double _kBotAvatarGap = 8;

class _BotAvatar extends StatelessWidget {
  const _BotAvatar({
    required this.size,
    required this.busy,
    this.ringColor,
    this.showPresence = true,
  });

  final double size;
  final bool busy;
  final Color? ringColor;
  final bool showPresence;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dotSize = size >= 60 ? 14.0 : (size <= 32 ? 9.0 : 10.0);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.surfaceContainerHigh,
            ),
            child: Text(
              busy ? '0.o' : '0.0',
              maxLines: 1,
              style: TextStyle(
                fontFamily: PersynthFonts.mono,
                fontSize: size * 0.34,
                fontWeight: FontWeight.w600,
                height: 1,
                letterSpacing: -size * 0.02,
                color: scheme.onSurface,
              ),
            ),
          ),
          if (showPresence)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ringColor ?? scheme.surface,
                ),
                child: _StatusDot(busy: busy, size: dotSize),
              ),
            ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.lg,
        SolSpace.sm,
        SolSpace.lg,
        SolSpace.xs,
      ),
      child: Material(
        color: scheme.errorContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SolRadius.md),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: SolSpace.lg, right: SolSpace.xs),
          child: Row(
            children: [
              Icon(
                Symbols.error_rounded,
                size: 18,
                color: scheme.onErrorContainer,
              ),
              const Gap(8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'close'.tr(),
                iconSize: 16,
                onPressed: onDismiss,
                icon: Icon(
                  Symbols.close_rounded,
                  color: scheme.onErrorContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The chat's unauthorized status: what stands in the thread's place when
/// Solar Network will not answer for this session.
///
/// It takes the composer with it — there is nothing to send until the account
/// is signed in again — and carries the sign-in itself, so an expired session
/// costs the reader the turn they were on rather than the whole screen.
class _UnauthorizedState extends StatelessWidget {
  const _UnauthorizedState({
    required this.signedOut,
    required this.agentName,
    this.onRetry,
  });

  /// Whether there is no session at all, as opposed to one the server refused.
  final bool signedOut;

  /// The companion the conversation was with, for the copy.
  final String agentName;

  /// Dismisses the status when the refusal did not hold. Null when there is no
  /// session to retry with.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: ScrollEdgeFade(
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  Symbols.lock_rounded,
                  size: 44,
                  color: scheme.onSurfaceVariant,
                ),
                const Gap(12),
                Text(
                  'unauthorized'.tr(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                const Gap(6),
                Text(
                  signedOut
                      ? 'sessionEndedSignInToTalk'.tr(
                          namedArgs: {'name': agentName},
                        )
                      : 'solarNetworkRefusedSignInAgain'.tr(
                          namedArgs: {'name': agentName},
                        ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SolarSignInPanel(),
                if (onRetry != null) ...[
                  const Gap(8),
                  TextButton(onPressed: onRetry, child: Text('tryAgain'.tr())),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InsightThread extends StatelessWidget {
  const _InsightThread({
    required this.bubbles,
    required this.agentName,
    required this.agentDescription,
    required this.loading,
    required this.busy,
    required this.onToggleTrace,
  });

  final List<InsightBubble> bubbles;
  final String agentName;
  final String? agentDescription;

  /// The main thread is being resolved and replayed; the welcome card waits.
  final bool loading;

  /// A turn is in flight: its rows are already streaming in, and the
  /// indicator below them holds the assistant's slot until the turn ends.
  final bool busy;

  final void Function(int index) onToggleTrace;

  static bool _isChatBubble(InsightBubble bubble) =>
      bubble.kind == InsightBubbleKind.user ||
      bubble.kind == InsightBubbleKind.assistant;

  static bool _needsDivider(DateTime previous, DateTime next) =>
      previous.year != next.year ||
      previous.month != next.month ||
      previous.day != next.day ||
      next.difference(previous).abs() >= const Duration(minutes: 5);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (bubbles.isEmpty) {
      if (loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return _WelcomeState(
        agentName: agentName,
        agentDescription: agentDescription,
      );
    }

    // Consecutive bubbles of one sender connect into a unit, and a quiet clock
    // chip divides runs of conversation separated in time — the geometry
    // Solian's chat page gives its bubbles.
    final entries = <_ChatEntry>[];
    final startsGroup = List<bool>.filled(bubbles.length, true);
    final endsGroup = List<bool>.filled(bubbles.length, true);
    DateTime? lastStamp;
    for (var i = 0; i < bubbles.length; i++) {
      final bubble = bubbles[i];
      final chat = _isChatBubble(bubble);
      var divider = false;
      final stamp = bubble.time;
      if (chat && stamp != null) {
        final previous = lastStamp;
        if (previous == null || _needsDivider(previous, stamp)) {
          entries.add(_ChatEntry.time(stamp));
          divider = true;
        }
        lastStamp = stamp;
      }
      final sameAsAbove =
          chat && !divider && i > 0 && bubbles[i - 1].kind == bubble.kind;
      startsGroup[i] = !sameAsAbove;
      if (sameAsAbove) endsGroup[i - 1] = false;
      entries.add(_ChatEntry.bubble(i));
    }

    // Reversed: the newest row sits at the bottom edge, so a growing streamed
    // reply stays in view without fighting the reader's scroll position. The
    // turn indicator is that newest row while a turn runs — one for the whole
    // turn, not one trailing each message.
    return ScrollEdgeFade(
      builder: (context, scrollController) => ListView.builder(
        controller: scrollController,
        reverse: true,
        padding: const EdgeInsets.fromLTRB(
          SolSpace.lg,
          SolSpace.lg,
          SolSpace.lg,
          SolSpace.sm,
        ),
        itemCount: entries.length + (busy ? 1 : 0),
        itemBuilder: (context, index) {
          final Widget row;
          if (busy && index == 0) {
            row = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _BotAvatar(
                  size: _kBotAvatarSize,
                  busy: true,
                  ringColor: scheme.surface,
                ),
                const Gap(_kBotAvatarGap),
                const Flexible(child: _TurnIndicator()),
              ],
            );
          } else {
            final entry =
                entries[entries.length - 1 - (busy ? index - 1 : index)];
            if (entry.index < 0) {
              row = _TimeDivider(time: entry.time!);
            } else {
              final bubbleIndex = entry.index;
              row = _BubbleRow(
                bubble: bubbles[bubbleIndex],
                startsGroup: startsGroup[bubbleIndex],
                endsGroup: endsGroup[bubbleIndex],
                onToggleTrace: () => onToggleTrace(bubbleIndex),
              );
            }
          }
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: row,
            ),
          );
        },
      ),
    );
  }
}

class _ChatEntry {
  const _ChatEntry.time(this.time) : index = -1;
  const _ChatEntry.bubble(this.index) : time = null;

  final int index;
  final DateTime? time;
}

class _TimeDivider extends StatelessWidget {
  const _TimeDivider({required this.time});

  final DateTime time;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SolSpace.sm),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.md,
            vertical: SolSpace.xs + 2,
          ),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: SolRadius.pillRadius,
          ),
          child: Text(
            _formatClock(time),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    );
  }
}

String _formatClock(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  final hm = '${_two(local.hour)}:${_two(local.minute)}';
  if (local.year == now.year &&
      local.month == now.month &&
      local.day == now.day) {
    return hm;
  }
  return '${local.month}/${local.day} $hm';
}

/// Corner geometry of a messenger bubble: free corners keep the radius, the
/// corners where consecutive bubbles of one sender meet square off so the run
/// reads as one connected unit. The user's side mirrors the assistant's.
class _ChatBubbleShape {
  const _ChatBubbleShape({
    required this.alignRight,
    this.connectsAbove = false,
    this.connectsBelow = false,
  });

  static const double _radius = SolRadius.md;

  final bool alignRight;
  final bool connectsAbove;
  final bool connectsBelow;

  BorderRadius get borderRadius {
    final free = Radius.circular(_radius);
    final above = Radius.circular(connectsAbove ? 0 : _radius);
    final below = Radius.circular(connectsBelow ? 0 : _radius);
    return alignRight
        ? BorderRadius.only(
            topLeft: free,
            bottomLeft: free,
            topRight: above,
            bottomRight: below,
          )
        : BorderRadius.only(
            topLeft: above,
            bottomLeft: below,
            topRight: free,
            bottomRight: free,
          );
  }
}

/// The chat's welcome card: the bot's own face is the hero, with who it is and
/// where to begin. Shown while the main conversation has no messages yet.
class _WelcomeState extends StatelessWidget {
  const _WelcomeState({required this.agentName, this.agentDescription});

  final String agentName;
  final String? agentDescription;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final description = agentDescription?.trim();
    return Center(
      child: ScrollEdgeFade(
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.all(SolSpace.xxxl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _BotAvatar(
                  size: 76,
                  busy: false,
                  ringColor: scheme.surface,
                  showPresence: false,
                ),
                const Gap(SolSpace.lg),
                Text(
                  agentName,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const Gap(SolSpace.sm),
                Text(
                  description != null && description.isNotEmpty
                      ? description
                      : 'sendMessageToStart'.tr(namedArgs: {'name': agentName}),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BubbleRow extends StatelessWidget {
  const _BubbleRow({
    required this.bubble,
    required this.startsGroup,
    required this.endsGroup,
    required this.onToggleTrace,
  });

  final InsightBubble bubble;
  final bool startsGroup;
  final bool endsGroup;
  final VoidCallback onToggleTrace;

  @override
  Widget build(BuildContext context) {
    switch (bubble.kind) {
      case InsightBubbleKind.user:
        return _UserBubble(
          bubble: bubble,
          startsGroup: startsGroup,
          endsGroup: endsGroup,
        );
      case InsightBubbleKind.assistant:
        return _AssistantBubble(
          bubble: bubble,
          startsGroup: startsGroup,
          endsGroup: endsGroup,
        );
      case InsightBubbleKind.thinking:
        return Padding(
          padding: const EdgeInsets.only(
            left: _kBotAvatarSize + _kBotAvatarGap,
          ),
          child: _TraceRow(bubble: bubble, onToggle: onToggleTrace),
        );
      case InsightBubbleKind.tool:
        return Padding(
          padding: const EdgeInsets.only(
            left: _kBotAvatarSize + _kBotAvatarGap,
          ),
          child: _ToolTraceRow(bubble: bubble, onToggle: onToggleTrace),
        );
    }
  }
}

/// The [Hero] tags pictures travel under, split by the surface they were
/// tapped on: the same attachment can sit on the composer's strip and in the
/// sent bubble within one frame, and tags have to stay unique per route.
const String _kStripSurface = 'strip';
const String _kBubbleSurface = 'sent';

/// The pictures of [attachments] a lightbox can show, in the order they ride
/// the turn, each pinned to the tag its thumbnail carries.
///
/// A picture is read from the file on this device while the device still has
/// it, and from the drive otherwise — the same choice the tile makes, made
/// again here so the viewer opens on the bytes the reader was looking at. An
/// attachment with neither is left out: an upload that has not come back has
/// nothing to show yet.
List<MediaLightboxItem> _lightboxImages(
  List<InsightAttachment> attachments, {
  required String surface,
  required String? token,
  required String driveBaseUrl,
}) {
  final bearer = token?.trim() ?? '';
  final items = <MediaLightboxItem>[];
  for (final attachment in attachments) {
    if (attachment.isText) continue;
    final path = attachment.localPath?.trim() ?? '';
    final fileId = attachment.fileId?.trim() ?? '';
    final ImageProvider? provider;
    if (path.isNotEmpty && !kIsWeb && File(path).existsSync()) {
      provider = FileImage(File(path));
    } else if (fileId.isNotEmpty && bearer.isNotEmpty) {
      provider = NetworkImage(
        PersonalityCoreService.driveFileUrl(driveBaseUrl, fileId),
        headers: {'Authorization': 'Bearer $bearer'},
      );
    } else {
      provider = null;
    }
    if (provider == null) continue;
    items.add(
      MediaLightboxItem(
        provider: provider,
        name: attachment.name,
        heroTag: '$surface:${attachment.id}',
      ),
    );
  }
  return items;
}

/// Opens [attachments] in the lightbox at the picture [attachmentId] names,
/// growing out of the thumbnail carrying that surface's tag.
void _openAttachmentLightbox(
  BuildContext context,
  WidgetRef ref, {
  required List<InsightAttachment> attachments,
  required String surface,
  required int attachmentId,
}) {
  final items = _lightboxImages(
    attachments,
    surface: surface,
    token: ref.read(solarAccessTokenProvider).value,
    driveBaseUrl: ref.read(personalityDriveBaseUrlProvider),
  );
  final index = items.indexWhere(
    (item) => item.heroTag == '$surface:$attachmentId',
  );
  if (index < 0) return;
  showMediaLightbox(context, items: items, initialIndex: index);
}

/// User turn, styled like the chat room's own bubbles.
class _UserBubble extends ConsumerWidget {
  const _UserBubble({
    required this.bubble,
    required this.startsGroup,
    required this.endsGroup,
  });

  /// The square a sent image is shown in — the same one the composer's strip
  /// uses, so a picture looks the same before and after it is sent.
  static const double _sentImageSize = 96;

  final InsightBubble bubble;
  final bool startsGroup;
  final bool endsGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final shape = _ChatBubbleShape(
      alignRight: true,
      connectsAbove: !startsGroup,
      connectsBelow: !endsGroup,
    );
    return Padding(
      padding: EdgeInsets.only(
        top: startsGroup ? SolSpace.sm : 2,
        bottom: endsGroup ? SolSpace.sm : 2,
      ),
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            color: scheme.primaryContainer.withValues(alpha: 0.72),
            shape: RoundedRectangleBorder(borderRadius: shape.borderRadius),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SolSpace.lg,
                vertical: SolSpace.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (bubble.attachments.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final attachment in bubble.attachments)
                          if (attachment.isText)
                            _TextAttachmentChip(attachment: attachment)
                          else
                            Tooltip(
                              message: attachment.name,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _openAttachmentLightbox(
                                  context,
                                  ref,
                                  attachments: bubble.attachments,
                                  surface: _kBubbleSurface,
                                  attachmentId: attachment.id,
                                ),
                                child: SizedBox.square(
                                  dimension: _sentImageSize,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      SolRadius.sm,
                                    ),
                                    child: Hero(
                                      tag: '$_kBubbleSurface:${attachment.id}',
                                      child: _AttachmentPicture(
                                        attachment: attachment,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ],
                    ),
                  if (bubble.text.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(
                        top: bubble.attachments.isEmpty ? 0 : SolSpace.sm,
                      ),
                      child: Text(
                        bubble.text,
                        style: TextStyle(
                          color: scheme.onPrimaryContainer,
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Assistant reply, on the chat room's remote-message surface.
///
/// The bubble is a reading measure, not a container: at 600 the prose inside it
/// runs to about seventy characters a line, which is as wide as a reply can be
/// read without losing the line you were on. Code and tables have the sideways
/// scroll the markdown gives them, so nothing here needs to be wider.
class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({
    required this.bubble,
    required this.startsGroup,
    required this.endsGroup,
  });

  final InsightBubble bubble;
  final bool startsGroup;
  final bool endsGroup;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = _ChatBubbleShape(
      alignRight: false,
      connectsAbove: !startsGroup,
      connectsBelow: !endsGroup,
    );
    return Padding(
      padding: EdgeInsets.only(
        top: startsGroup ? SolSpace.sm : 2,
        bottom: endsGroup ? SolSpace.sm : 2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (startsGroup)
            _BotAvatar(
              size: _kBotAvatarSize,
              busy: bubble.streaming,
              ringColor: scheme.surface,
            )
          else
            const SizedBox(width: _kBotAvatarSize),
          const Gap(_kBotAvatarGap),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Material(
                color: scheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(borderRadius: shape.borderRadius),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  // A reply is a document: a wider inset than the one a sent
                  // message gets, so its first and last lines have room off the
                  // bubble's edge.
                  padding: const EdgeInsets.symmetric(
                    horizontal: SolSpace.lg,
                    vertical: SolSpace.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [MessageMarkdown(text: bubble.text)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A token count short enough for a one-line footer: `512`, `12.4k`, `57.5k`,
/// `128k`, `1.2M`. A tenth is kept while it still says something.
String _formatTokens(int value) {
  if (value < 1000) return '$value';
  final thousands = value / 1000;
  if (thousands < 1000) return _scaled(thousands, 'k');
  return _scaled(value / 1000000, 'M');
}

/// A share of the context window: precise while it is small, coarse once it is
/// not.
String _formatPercent(double ratio) {
  final percent = ratio * 100;
  if (percent < 1) return '${percent.toStringAsFixed(2)}%';
  if (percent < 10) return '${percent.toStringAsFixed(1)}%';
  return '${percent.toStringAsFixed(0)}%';
}

/// `12.43` with `k` is `12.4k`; `1.0` is just `1k`.
String _scaled(double value, String suffix) {
  final text = value.toStringAsFixed(value < 100 ? 1 : 0);
  final trimmed = text.endsWith('.0')
      ? text.substring(0, text.length - 2)
      : text;
  return '$trimmed$suffix';
}

/// The numbers beside the context meter: the fullest prompt the conversation
/// has sent against the model's window, then its running total. The window is
/// only stated when the server knows it; without one the prompt size still
/// says something.
String _contextSummary(SnConversationUsage usage) {
  final parts = <String>[];
  final used = usage.peakContextUsedTokens;
  final window = usage.contextWindowTokens;
  if (used != null && window != null && window > 0) {
    parts.add('${_formatTokens(used)} / ${_formatTokens(window)}');
  } else if (used != null) {
    parts.add('context'.tr(namedArgs: {'count': _formatTokens(used)}));
  }
  if (usage.totalTokens > 0) {
    parts.add(
      'totalTokens'.tr(namedArgs: {'count': _formatTokens(usage.totalTokens)}),
    );
  }
  if (usage.runs > 0) {
    parts.add('runsCount'.plural(usage.runs));
  }
  return parts.join(' · ');
}

/// The MIME type a picked image is stored as, from the extension the picker
/// reported. The drive records it, and the server hands it to the model with
/// the image part, so it is worth stating exactly; an extension this does not
/// know sends nothing and leaves the file server to sniff it.
String? _imageContentType(String? extension) =>
    switch (extension?.toLowerCase()) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'avif' => 'image/avif',
      'heic' => 'image/heic',
      'heif' => 'image/heif',
      'bmp' => 'image/bmp',
      'tif' || 'tiff' => 'image/tiff',
      _ => null,
    };

/// The full sentence behind the meter, for the pointer that hovers it and the
/// reader a screen reader announces it to.
String _contextTooltip(SnConversationUsage usage) {
  final parts = <String>[];
  final used = usage.peakContextUsedTokens;
  final window = usage.contextWindowTokens;
  if (used != null && window != null && window > 0) {
    final percent = _formatPercent(used / window);
    parts.add(
      'contextTooltipFull'.tr(
        namedArgs: {
          'used': _formatTokens(used),
          'window': _formatTokens(window),
          'percent': percent,
        },
      ),
    );
  } else if (used != null) {
    parts.add(
      'contextTooltipUsed'.tr(namedArgs: {'used': _formatTokens(used)}),
    );
  }
  if (usage.totalTokens > 0) {
    parts.add(
      'tokensSpentTotal'.tr(
        namedArgs: {'count': _formatTokens(usage.totalTokens)},
      ),
    );
  }
  if (usage.runs > 0) {
    parts.add('runsCount'.plural(usage.runs));
  }
  return parts.isEmpty ? 'noUsageRecordedYet'.tr() : parts.join('\n');
}

/// The turn in flight: the assistant's slot in the log, holding the typing
/// dots until the turn ends — one indicator per turn, not one trailing each
/// row, so a turn that reasons, calls tools and then answers reads as one
/// continuous piece of work.
///
/// The dots are Solian's: a 1.2s cycle where each dot grows, darkens and lifts
/// just ahead of the next, so the row ripples instead of blinking as one.
class _TurnIndicator extends StatefulWidget {
  const _TurnIndicator();

  @override
  State<_TurnIndicator> createState() => _TurnIndicatorState();
}

class _TurnIndicatorState extends State<_TurnIndicator>
    with SingleTickerProviderStateMixin {
  static const _dotCount = 3;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Where dot [index] sits in its own cycle: starts later than the dot before
  /// it, so the phase is what moves along the row.
  double _phase(int index, double offset) =>
      (_controller.value - index * offset) % 1.0;

  /// Size and darkness: up over the first 55% of the cycle, down over the rest.
  double _progress(int index) {
    final phase = _phase(index, 0.14);
    return phase < 0.55
        ? Curves.easeOutCubic.transform(phase / 0.55)
        : 1 - Curves.easeInCubic.transform((phase - 0.55) / 0.45);
  }

  /// The bounce: a single pixel, offset from [index]'s size cycle.
  double _lift(int index) {
    final phase = _phase(index, 0.16);
    return phase < 0.5
        ? Curves.easeOut.transform(phase / 0.5)
        : 1 - Curves.easeIn.transform((phase - 0.5) / 0.5);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dot = scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Semantics(
          label: 'waitingForReply'.tr(),
          child: Material(
            color: scheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(SolRadius.md),
            ),
            // The padding lands on a one-line reply's height, so the slot the
            // dots hold is the slot the reply will fill.
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SolSpace.xl,
                vertical: SolSpace.lg,
              ),
              child: SizedBox(
                width: 28,
                height: 12,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) => Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_dotCount, (index) {
                      final progress = _progress(index);
                      final size = 3.4 + progress * 1.8;
                      return Transform.translate(
                        offset: Offset(0, -_lift(index)),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 1.5),
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            color: Color.lerp(
                              dot.withValues(alpha: 0.32),
                              dot,
                              progress,
                            ),
                            shape: BoxShape.circle,
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Assistant reasoning, folded into one log line until opened.
class _TraceRow extends StatelessWidget {
  const _TraceRow({required this.bubble, required this.onToggle});

  final InsightBubble bubble;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detailStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 11.5,
      height: 1.5,
      color: scheme.onSurfaceVariant,
      fontFamily: PersynthFonts.mono,
    );
    final snippet = bubble.text.trim().split('\n').first;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SolSpace.xs),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(SolRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: SolSpace.sm + SolSpace.xxs,
              vertical: SolSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _TraceChevron(collapsed: bubble.collapsed),
                    const Gap(6),
                    Icon(
                      Symbols.psychology_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const Gap(4),
                    Text(
                      bubble.streaming ? 'thinking'.tr() : 'thought'.tr(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (bubble.collapsed && snippet.isNotEmpty) ...[
                      const Gap(6),
                      Expanded(
                        child: Text(
                          snippet,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: detailStyle,
                        ),
                      ),
                    ],
                  ],
                ),
                _TraceDetail(
                  collapsed: bubble.collapsed,
                  child: SelectableText(bubble.text, style: detailStyle),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolTraceRow extends StatelessWidget {
  const _ToolTraceRow({required this.bubble, required this.onToggle});

  final InsightBubble bubble;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detailStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 11.5,
      height: 1.5,
      color: scheme.onSurfaceVariant,
      fontFamily: PersynthFonts.mono,
    );
    // `outline` is the hairline tone here — a control outline, which on the
    // light canvas is all but invisible as text. The labels are secondary
    // text, so they take the secondary text tone.
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      letterSpacing: 0.5,
    );
    final args = bubble.toolArgs;
    final result = bubble.toolResult;
    final failed = result == kPersonalityToolResultUnknownTool;
    final resultLabel = result == null ? '' : _toolResultLabel(result);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SolSpace.xs),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(SolRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: SolSpace.sm + SolSpace.xxs,
              vertical: SolSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _TraceChevron(collapsed: bubble.collapsed),
                    const Gap(6),
                    if (bubble.toolRunning)
                      const SizedBox.square(
                        dimension: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else if (failed)
                      Icon(Symbols.error_rounded, size: 14, color: scheme.error)
                    else
                      Icon(
                        Symbols.build_rounded,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    const Gap(6),
                    Text(
                      bubble.text,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (bubble.collapsed && resultLabel.isNotEmpty) ...[
                      const Gap(6),
                      Expanded(
                        child: Text(
                          resultLabel.replaceAll(RegExp(r'\s+'), ' ').trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: detailStyle,
                        ),
                      ),
                    ],
                  ],
                ),
                _TraceDetail(
                  collapsed: bubble.collapsed,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (args != null && args.isNotEmpty) ...[
                        Text('arguments'.tr(), style: labelStyle),
                        const Gap(2),
                        SelectableText(
                          _formatToolArgs(args),
                          style: detailStyle,
                        ),
                      ],
                      if (resultLabel.isNotEmpty) ...[
                        const Gap(8),
                        Text('result'.tr(), style: labelStyle),
                        const Gap(2),
                        SelectableText(resultLabel, style: detailStyle),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TraceChevron extends StatelessWidget {
  const _TraceChevron({required this.collapsed});

  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      turns: collapsed ? 0 : 0.25,
      duration: const Duration(milliseconds: 180),
      child: Icon(
        Symbols.chevron_right_rounded,
        size: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// The folded-away half of a trace row.
class _TraceDetail extends StatelessWidget {
  const _TraceDetail({required this.collapsed, required this.child});

  final bool collapsed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedCrossFade(
      duration: const Duration(milliseconds: 180),
      firstChild: const SizedBox(width: double.infinity, height: 0),
      secondChild: Padding(
        padding: const EdgeInsets.only(left: 22, top: 6, right: 8),
        child: child,
      ),
      crossFadeState: collapsed
          ? CrossFadeState.showFirst
          : CrossFadeState.showSecond,
    );
  }
}

String _toolResultLabel(String result) {
  switch (result) {
    case kPersonalityToolResultInterrupted:
      return 'interrupted'.tr();
    case kPersonalityToolResultEarlierTurn:
      return 'earlierTurn'.tr();
    case kPersonalityToolResultUnknownTool:
      return 'unknownTool'.tr();
    default:
      return result;
  }
}

String _formatToolArgs(Map<String, dynamic> args) {
  try {
    return const JsonEncoder.withIndent('  ').convert(args);
  } catch (_) {
    return args.toString();
  }
}

/// The composer, wearing the chat room's rounded elevated surface.
///
/// Under the input sits the instrument strip — the reasoning-effort pill on the
/// left and the conversation's context ring on the right. They are the two
/// dials for how the companion is about to think, set where the message is
/// written rather than buried in settings.
class _Composer extends ConsumerWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.attachments,
    required this.busy,
    required this.enterToSend,
    required this.usage,
    required this.conversationId,
    required this.onSend,
    required this.onStop,
    required this.onInputChanged,
    required this.onAttach,
    required this.onEditAttachment,
    required this.onRemoveAttachment,
    required this.onRetryAttachment,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final List<InsightAttachment> attachments;
  final bool busy;
  final bool enterToSend;

  /// The conversation's running tokens and context, or null before one exists.
  final SnConversationUsage? usage;

  /// Open thread, when one exists, for the context diagnostics dialog.
  final String? conversationId;

  final VoidCallback onSend;
  final VoidCallback onStop;
  final ValueChanged<String> onInputChanged;

  /// Opens the attach sheet: a file on this device to upload, or one the drive
  /// already holds to link.
  final VoidCallback? onAttach;

  /// Opens one queued text attachment for editing.
  final void Function(int index)? onEditAttachment;

  /// Drops one queued attachment, aborting its upload if it is still going up.
  /// Null while the turn that owns the queue is in flight.
  final void Function(int index)? onRemoveAttachment;

  /// Sends a failed attachment up again. Null while a turn is in flight.
  final void Function(int index)? onRetryAttachment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SolSpace.lg,
        SolSpace.sm,
        SolSpace.lg,
        SolSpace.lg + MediaQuery.paddingOf(context).bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Material(
            elevation: 0,
            color: scheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(SolRadius.xxl),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SolSpace.sm,
                vertical: SolSpace.xs,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (attachments.isNotEmpty) ...[
                    const Gap(4),
                    SizedBox(
                      height: 64,
                      child: ScrollEdgeFade(
                        axis: Axis.horizontal,
                        builder: (context, scrollController) =>
                            ListView.separated(
                              controller: scrollController,
                              scrollDirection: Axis.horizontal,
                              itemCount: attachments.length,
                              separatorBuilder: (_, _) => const Gap(8),
                              itemBuilder: (context, index) =>
                                  _PendingAttachment(
                                    attachment: attachments[index],
                                    onOpen: () => _openAttachmentLightbox(
                                      context,
                                      ref,
                                      attachments: attachments,
                                      surface: _kStripSurface,
                                      attachmentId: attachments[index].id,
                                    ),
                                    onRemove: onRemoveAttachment == null
                                        ? null
                                        : () => onRemoveAttachment!(index),
                                    onEdit: onEditAttachment == null
                                        ? null
                                        : () => onEditAttachment!(index),
                                    onRetry: onRetryAttachment == null
                                        ? null
                                        : () => onRetryAttachment!(index),
                                  ),
                            ),
                      ),
                    ),
                  ],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: IconButton(
                          tooltip: 'attach'.tr(),
                          onPressed: busy || onAttach == null ? null : onAttach,
                          icon: const Icon(Symbols.attach_file_rounded),
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: controller,
                          focusNode: focusNode,
                          maxLines: 5,
                          minLines: 1,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: enterToSend
                              ? TextInputAction.send
                              : TextInputAction.newline,
                          onChanged: onInputChanged,
                          onSubmitted: enterToSend ? (_) => onSend() : null,
                          onTapOutside: (_) =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                          decoration: InputDecoration(
                            hintText: 'messageCompanion'.tr(),
                            border: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            // The composer is the field's surface; a second
                            // fill would paint a box inside it.
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: controller,
                        builder: (context, value, _) {
                          // A file still going up, or one that failed, keeps the
                          // turn here: what was written and what would be sent
                          // have to be the same thing.
                          final uploading = attachments
                              .where((attachment) => attachment.isUploading)
                              .length;
                          final failed = attachments.any(
                            (attachment) => attachment.hasFailed,
                          );
                          final canSend =
                              !failed &&
                              uploading == 0 &&
                              (value.text.trim().isNotEmpty ||
                                  attachments.any(
                                    (attachment) => attachment.isSendable,
                                  ));
                          return IconButton.filled(
                            tooltip: busy
                                ? 'stop'.tr()
                                : uploading > 0
                                ? 'waitingForAttachments'.plural(uploading)
                                : failed
                                ? 'attachmentFailedToUpload'.tr()
                                : 'send'.tr(),
                            onPressed: busy
                                ? onStop
                                : (canSend ? onSend : null),
                            icon: Icon(
                              busy
                                  ? Symbols.stop_circle_rounded
                                  : Symbols.send_rounded,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const Gap(SolSpace.xs),
                  _ComposerFooter(usage: usage, conversationId: conversationId),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The strip under the input: how hard the companion thinks, and how full its
/// context is. The reasoning pill is the one thing here that is a control; the
/// context readout is a report.
class _ComposerFooter extends ConsumerWidget {
  const _ComposerFooter({required this.usage, this.conversationId});

  final SnConversationUsage? usage;
  final String? conversationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = this.usage;
    // A total the server reported but never filled is not a status worth
    // showing, so an empty reading leaves the right side blank.
    final hasUsage =
        usage != null &&
        (usage.totalTokens > 0 ||
            usage.runs > 0 ||
            usage.peakContextUsedTokens != null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.sm,
        0,
        SolSpace.sm,
        SolSpace.xs,
      ),
      child: Row(
        children: [
          const Flexible(child: _ModelControl()),
          const SizedBox(width: 6),
          const _ReasoningControl(),
          const SizedBox(width: 10),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: hasUsage
                  ? _ContextStatus(
                      usage: usage,
                      onTap: conversationId == null
                          ? null
                          : () => _showContextDialog(
                              context,
                              ref,
                              conversationId!,
                            ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

/// The model override pill: empty means the agent/deployment default. Picking
/// a model persists locally and is sent with each run, where the server also
/// stores it on the thread.
class _ModelControl extends ConsumerWidget {
  const _ModelControl();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final selected = ref.watch(modelSettingProvider);
    final label = selected.trim().isEmpty
        ? 'agentDefaultModel'.tr()
        : selected.trim();
    return Tooltip(
      message: 'modelLabel'.tr(),
      child: InkWell(
        borderRadius: SolRadius.pillRadius,
        onTap: () => showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          builder: (_) => const _ModelPickerSheet(),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: SolRadius.pillRadius,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: SolSpace.sm + SolSpace.xxs,
              vertical: SolSpace.xs + 2,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.memory_rounded,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
                const Gap(5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: selected.isEmpty
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModelPickerSheet extends ConsumerWidget {
  const _ModelPickerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final modelsAsync = ref.watch(personalityModelsProvider);
    final selected = ref.watch(modelSettingProvider);
    final models = modelsAsync.value ?? const <SnPersonalityModel>[];

    void choose(String value) {
      ref.read(modelSettingProvider.notifier).set(value);
      Navigator.of(context).pop();
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.55,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.xl,
              SolSpace.md,
              SolSpace.sm,
              SolSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'chooseModel'.tr(),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'close'.tr(),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Symbols.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ScrollEdgeFade(
              builder: (context, scrollController) => ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(
                  SolSpace.sm,
                  SolSpace.xs,
                  SolSpace.sm,
                  SolSpace.xxl,
                ),
                children: [
                  ListTile(
                    selected: selected.isEmpty,
                    leading: Icon(
                      selected.isEmpty
                          ? Symbols.radio_button_checked_rounded
                          : Symbols.radio_button_unchecked_rounded,
                      color: selected.isEmpty
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    title: Text('agentDefaultModel'.tr()),
                    subtitle: Text('agentDefaultModelDescription'.tr()),
                    onTap: () => choose(''),
                  ),
                  if (modelsAsync.isLoading && models.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  if (modelsAsync.hasError && models.isEmpty)
                    ListTile(
                      leading: Icon(
                        Symbols.error_rounded,
                        color: theme.colorScheme.error,
                      ),
                      title: Text(
                        personalityErrorMessage(modelsAsync.error!),
                        style: theme.textTheme.bodySmall,
                      ),
                      trailing: TextButton(
                        onPressed: () =>
                            ref.invalidate(personalityModelsProvider),
                        child: Text('retry'.tr()),
                      ),
                    ),
                  for (final model in models)
                    ListTile(
                      selected: selected == model.id,
                      leading: Icon(
                        selected == model.id
                            ? Symbols.radio_button_checked_rounded
                            : Symbols.radio_button_unchecked_rounded,
                        color: selected == model.id
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      title: Text(model.name),
                      subtitle: Text('${model.provider} · ${model.id}'),
                      onTap: () => choose(model.id),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _showContextDialog(
  BuildContext context,
  WidgetRef ref,
  String conversationId,
) {
  return showAppSheet<void>(
    context,
    title: 'contextDiagnostics'.tr(),
    heightFactor: 0.78,
    scrollable: false,
    builder: (_) => _ContextDiagnosticsSheet(conversationId: conversationId),
  );
}

class _ContextDiagnosticsSheet extends HookConsumerWidget {
  const _ContextDiagnosticsSheet({required this.conversationId});

  final String conversationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final contextAsync = ref.watch(conversationContextProvider(conversationId));
    final compacting = useState(false);

    Future<void> compact() async {
      if (compacting.value) return;
      compacting.value = true;
      try {
        await ref
            .read(personalityApiProvider)
            .compactConversation(conversationId);
        ref.invalidate(conversationContextProvider(conversationId));
        if (context.mounted) {
          final messenger = ScaffoldMessenger.of(context);
          Navigator.of(context).maybePop();
          messenger.showSnackBar(
            SnackBar(content: Text('contextCompacted'.tr())),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) compacting.value = false;
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: () =>
              ref.invalidate(conversationContextProvider(conversationId)),
          child: Text('refresh'.tr()),
        ),
        TextButton(
          onPressed: compacting.value ? null : compact,
          child: Text('compactNow'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('close'.tr()),
        ),
      ],
      child: contextAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (error, _) => Text(
          personalityErrorMessage(error),
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
        ),
        data: (view) {
          Widget row(String label, String value) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 132,
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
              ],
            ),
          );
          final breakdown = view.breakdown;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (view.model.isNotEmpty) row('modelLabel'.tr(), view.model),
              row(
                'contextWindowLabel'.tr(),
                view.contextWindowTokens > 0
                    ? '${view.contextWindowTokens}'
                    : 'unknown'.tr(),
              ),
              row(
                'historyBudgetLabel'.tr(),
                '${view.historyTokenBudget} tokens · '
                '${view.maxHistoryMessages} messages',
              ),
              row('pendingJobsLabel'.tr(), '${view.pendingJobs}'),
              row(
                'estimatedTokensLabel'.tr(),
                '${breakdown.totalEstimated} '
                '(prompt ${breakdown.systemPrompt}, '
                'summary ${breakdown.summary}, '
                'messages ${breakdown.messages}, '
                'tools ${breakdown.toolResults})',
              ),
              if (view.summary.isNotEmpty) ...[
                const Gap(8),
                Text(
                  'summaryCheckpoint'.tr(
                    namedArgs: {'seq': '${view.summarySeq}'},
                  ),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const Gap(4),
                Container(
                  constraints: const BoxConstraints(maxHeight: 140),
                  padding: const EdgeInsets.all(SolSpace.md),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(SolRadius.md),
                  ),
                  child: ScrollEdgeFade(
                    builder: (context, scrollController) =>
                        SingleChildScrollView(
                          controller: scrollController,
                          child: Text(
                            view.summary,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The reasoning-effort pill, living where the message is written rather than
/// in settings: the level is a property of the turn about to be sent.
///
/// Three levels, because this strip has room for a dial, not a menu: `Low`,
/// `Medium` and `High` are the choices a reader can hold in mind, and the
/// wider set the backend documents is still stored under its own token for
/// anything that wrote one. No level lit is the model's own default — which is
/// also where tapping the lit level again returns, so the untouched state is
/// never lost once the pill has been touched.
class _ReasoningControl extends ConsumerWidget {
  const _ReasoningControl();

  /// The levels the pill offers, in the order it shows them.
  static const _levels = [
    ReasoningSetting.low,
    ReasoningSetting.medium,
    ReasoningSetting.high,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final setting = ref.watch(reasoningSettingProvider);
    // A level the pill does not offer — the model's default, or an `off` a
    // previous build stored — leaves the pill unlit and says so in the tooltip
    // rather than lighting a level the run would not be sent.
    final active = _levels.contains(setting) ? setting : null;

    void choose(ReasoningSetting level) => ref
        .read(reasoningSettingProvider.notifier)
        .set(level == active ? ReasoningSetting.modelDefault : level);

    return Tooltip(
      message: active == null
          ? 'reasoningEffort'.tr(namedArgs: {'level': setting.label})
          : 'reasoningEffortTapDefault'.tr(namedArgs: {'level': setting.label}),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: SolRadius.pillRadius,
        ),
        child: Padding(
          padding: const EdgeInsets.all(SolSpace.xxs + 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 5, right: 4),
                child: Icon(
                  Symbols.psychology_rounded,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              for (final level in _levels)
                _ReasoningSegment(
                  label: level.label,
                  selected: level == active,
                  onTap: () => choose(level),
                ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// One level in the [ReasoningControl] pill: the lit one wears the accent's
/// tint, the rest stay at rest so the pill's colour keeps meaning the reader
/// made a choice.
class _ReasoningSegment extends StatelessWidget {
  const _ReasoningSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: SolRadius.pillRadius,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.sm + SolSpace.xxs,
            vertical: SolSpace.xs + 1,
          ),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: SolRadius.pillRadius,
          ),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// The conversation's memory gauge: a ring for the fullest context the model
/// has seen, then the numbers behind it. Quiet at rest; the ring warms to the
/// accent as the window fills, and to the error tone at its end.
class _ContextStatus extends StatelessWidget {
  const _ContextStatus({required this.usage, this.onTap});

  final SnConversationUsage usage;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final used = usage.peakContextUsedTokens;
    final window = usage.contextWindowTokens;
    final hasWindow = used != null && window != null && window > 0;

    final content = Tooltip(
      message: _contextTooltip(usage),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasWindow) ...[_ContextRing(ratio: used / window), const Gap(8)],
          Flexible(
            child: Text(
              _contextSummary(usage),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(SolRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: SolSpace.xs,
          vertical: SolSpace.xs,
        ),
        child: content,
      ),
    );
  }
}

/// The conversation's memory gauge: a ring for the fullest context the model
/// has seen, filled clockwise from the top. It carries no numbers of its own;
/// the label beside it does. Quiet at rest; the arc warms to the accent as the
/// window fills, and to the error tone at its end.
class _ContextRing extends StatelessWidget {
  const _ContextRing({required this.ratio});

  final double ratio;

  /// Big enough to read a share off, small enough to sit on a one-line footer.
  static const _diameter = 20.0;
  static const _stroke = 2.4;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = switch (ratio.clamp(0.0, 1.0)) {
      >= 0.95 => scheme.error,
      >= 0.8 => scheme.primary,
      _ => scheme.onSurfaceVariant,
    };
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SizedBox.square(
      dimension: _diameter,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: ratio.clamp(0.0, 1.0)),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => CustomPaint(
          painter: _ContextRingPainter(
            value: value,
            // The composer's own surface is a hairline tone away from
            // `outlineVariant`, so the track is the fill's colour thinned until
            // it reads as a ring rather than a hole.
            track: scheme.onSurfaceVariant.withValues(alpha: 0.28),
            fill: fill,
            stroke: _stroke,
          ),
        ),
      ),
    );
  }
}

/// The ring itself: a full track with the filled share of it drawn from the
/// top clockwise, so a nearly empty window still reads as a ring rather than a
/// dot.
class _ContextRingPainter extends CustomPainter {
  const _ContextRingPainter({
    required this.value,
    required this.track,
    required this.fill,
    required this.stroke,
  });

  /// The share of the window to sweep, 0…1.
  final double value;
  final Color track;
  final Color fill;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - stroke) / 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (value <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * value,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = fill,
    );
  }

  @override
  bool shouldRepaint(_ContextRingPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.track != track ||
      oldDelegate.fill != fill ||
      oldDelegate.stroke != stroke;
}

/// One queued attachment on the composer's strip: a text card, or an image with
/// whatever its upload has to say drawn over it.
class _PendingAttachment extends StatelessWidget {
  const _PendingAttachment({
    required this.attachment,
    required this.onRemove,
    this.onEdit,
    this.onRetry,
    this.onOpen,
  });

  /// The tile's height, and the width of an image in it.
  static const double _size = 60;

  final InsightAttachment attachment;
  final VoidCallback? onRemove;

  /// Opens the text for editing. Null for a picked image, which has nothing to
  /// edit here.
  final VoidCallback? onEdit;

  /// Sends a failed attachment up again, from the tile itself: the file is
  /// still queued, so the way out is next to the problem.
  final VoidCallback? onRetry;

  /// Opens the picture in the lightbox. Null for a text attachment, which has
  /// no picture to open.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: attachment.isText ? 190 : _size,
      height: _size,
      child: Stack(
        children: [
          Positioned.fill(
            child: attachment.isText
                ? _TextAttachmentCard(attachment: attachment, onTap: onEdit)
                : _ImageAttachmentTile(
                    attachment: attachment,
                    onRetry: onRetry,
                    onOpen: onOpen,
                  ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'delete'.tr(),
              iconSize: 12,
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerLowest,
                minimumSize: const Size(22, 22),
                padding: EdgeInsets.zero,
                // Without this the button keeps a 48-pixel tap target, which on
                // a 60-pixel tile covers the tile it sits on.
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onRemove,
              icon: const Icon(Symbols.close_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

/// A picked or linked image on the composer's strip. The picture is the file
/// on this device while there is one — what was picked is what is shown, with
/// no request standing between the reader and their own file — and the drive's
/// copy once the file is only an id, which is all a linked file ever is. The
/// upload draws on top: how far it has got while it goes, and a retry once it
/// has failed.
class _ImageAttachmentTile extends StatelessWidget {
  const _ImageAttachmentTile({
    required this.attachment,
    this.onRetry,
    this.onOpen,
  });

  final InsightAttachment attachment;
  final VoidCallback? onRetry;

  /// Opens the picture in the lightbox, which is what a tap on a tile that is
  /// not asking to be retried does.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed = attachment.hasFailed;
    return Tooltip(
      message: failed
          ? 'attachmentFailed'.tr(
              namedArgs: {
                'name': attachment.name,
                'error': attachment.error ?? 'unknownError'.tr(),
              },
            )
          : attachment.isUploading
          ? 'uploadingAttachment'.tr(namedArgs: {'name': attachment.name})
          : attachment.name,
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: failed ? onRetry : onOpen,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Hero(
                tag: '$_kStripSurface:${attachment.id}',
                child: _AttachmentPicture(attachment: attachment),
              ),
              if (attachment.isUploading)
                _UploadProgressOverlay(progress: attachment.progress),
              if (failed)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(SolRadius.md),
                    ),
                    child: Center(
                      child: Icon(
                        Symbols.refresh_rounded,
                        size: 20,
                        color: scheme.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What an upload in flight shows on its tile: how much of the file has gone,
/// or a moving bar while the count is still unknown.
class _UploadProgressOverlay extends StatelessWidget {
  const _UploadProgressOverlay({required this.progress});

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Positioned.fill(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(SolRadius.md),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (progress != null)
              Text(
                '${(progress * 100).round()}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                borderRadius: BorderRadius.circular(2),
                backgroundColor: Colors.white24,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A queued text attachment, on the composer's attachment strip: the document's
/// name, its size, and a tap that opens it for editing.
class _TextAttachmentCard extends StatelessWidget {
  const _TextAttachmentCard({required this.attachment, this.onTap});

  final InsightAttachment attachment;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Tooltip(
      message: onTap == null
          ? attachment.name
          : 'editAttachment'.tr(namedArgs: {'name': attachment.name}),
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.md,
              SolSpace.sm,
              SolSpace.xxl,
              SolSpace.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Symbols.description_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const Gap(8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attachment.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                      Text(
                        '${_formatCharacters(attachment.characterCount)}'
                        '${onTap == null ? '' : ' · Edit'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A text attachment on a sent turn: the same file the model read, shown by
/// the name it was stored under.
class _TextAttachmentChip extends StatelessWidget {
  const _TextAttachmentChip({required this.attachment});

  final InsightAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final characters = attachment.characterCount;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.md,
        SolSpace.sm,
        SolSpace.md + SolSpace.xs,
        SolSpace.sm,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(SolRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.description_rounded,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          const Gap(8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attachment.name.isEmpty
                      ? 'textAttachment'.tr()
                      : attachment.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                if (characters > 0)
                  Text(
                    _formatCharacters(characters),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onPrimaryContainer.withValues(alpha: 0.75),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The editor behind a queued text attachment: the pasted block, whole, and a
/// way back to the message field.
class _TextAttachmentSheet extends HookWidget {
  const _TextAttachmentSheet({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: text);
    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: Text('save'.tr()),
        ),
      ],
      child: TextField(
        controller: controller,
        autofocus: true,
        minLines: 8,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        decoration: const InputDecoration(),
      ),
    );
  }
}

/// An image attachment's picture wherever it is shown — the composer's strip
/// and a sent turn both wear it, so a picture looks the same on either side of
/// the send.
///
/// The file on this device wins while there is one: it is the picture the
/// reader picked, it costs nothing to draw, and a preview that had to come back
/// over the network would be a slower, blurrier copy of it. What is left when
/// there is no such file — a linked cloud file, or a turn replayed from the
/// server — is the drive's own copy, drawn from the id.
class _AttachmentPicture extends StatelessWidget {
  const _AttachmentPicture({required this.attachment});

  final InsightAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final path = attachment.localPath;
    if (path == null || path.isEmpty) {
      return DriveImage(fileId: attachment.fileId ?? '');
    }
    if (kIsWeb) {
      // A picked file on the web is a blob, not a path.
      return Image.network(path, fit: BoxFit.cover);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        final ratio = MediaQuery.devicePixelRatioOf(context);
        return Image.file(
          File(path),
          fit: BoxFit.cover,
          // The picture is drawn at the size of its box: painting it from a
          // full-resolution file would decode megabytes for a thumbnail.
          cacheWidth: side.isFinite ? (side * ratio).round() : null,
          errorBuilder: (context, _, _) =>
              DriveImage(fileId: attachment.fileId ?? ''),
        );
      },
    );
  }
}

/// What the attach sheet handed back: a file the drive already holds, or the
/// reader's own device to pick one from.
@immutable
class _AttachSelection {
  const _AttachSelection.device() : file = null;

  const _AttachSelection.cloud(PersonalityDriveFile this.file);

  /// The file to link, or null when the pick is the reader's own device.
  final PersonalityDriveFile? file;
}

/// The attach sheet: a file on this device to upload, or one the drive already
/// holds to link.
///
/// Linking is the point of the second half. A file uploaded for an earlier
/// message is already in the drive; attaching it again would push the same
/// bytes over the same link for a second time, so the turn references the id
/// the file already has instead. The list is the account's own drive, newest
/// first and searchable by name — which is how a file from months ago is found
/// by what it was called, rather than by paging back to it — and a file the
/// list does not show can be linked by its id.
class _AttachmentSheet extends HookConsumerWidget {
  const _AttachmentSheet({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final query = useState('');
    // Typing is not a question: the drive is asked again once the reader has
    // stopped, so a name typed out is one request rather than one per letter.
    final asked = useState('');
    useEffect(() {
      final timer = Timer(
        const Duration(milliseconds: 300),
        () => asked.value = query.value,
      );
      return timer.cancel;
    }, [query.value]);

    final files = ref.watch(driveImageFilesProvider(asked.value));
    final images = files.value ?? const <PersonalityDriveFile>[];

    return SheetScaffold(
      heightFactor: 0.7,
      titleText: 'attach'.tr(),
      onClose: onClose,
      actions: [
        IconButton(
          tooltip: 'linkFileById'.tr(),
          onPressed: () => _linkById(context, ref),
          icon: const Icon(Symbols.tag_rounded),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Symbols.photo_library_rounded),
            title: Text('photoFromDevice'.tr()),
            subtitle: Text('uploadToDriveAndSend'.tr()),
            onTap: () =>
                Navigator.of(context).pop(const _AttachSelection.device()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.page,
              SolSpace.xs,
              SolSpace.page,
              SolSpace.md,
            ),
            child: TextField(
              onChanged: (value) => query.value = value,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'searchDrive'.tr(),
                prefixIcon: const Icon(Symbols.search_rounded, size: 18),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: SolSpace.lg,
                  vertical: SolSpace.md,
                ),
              ),
            ),
          ),
          Expanded(
            child: files.hasError
                ? _SheetFailure(
                    message: personalityErrorMessage(files.error!),
                    onRetry: () =>
                        ref.invalidate(driveImageFilesProvider(asked.value)),
                  )
                : files.isLoading && !files.hasValue
                ? const Center(child: CircularProgressIndicator())
                : images.isEmpty
                ? _EmptyState(
                    icon: Symbols.image_search_rounded,
                    title: asked.value.isEmpty
                        ? 'noImagesInDrive'.tr()
                        : 'nothingMatches'.tr(
                            namedArgs: {'query': asked.value},
                          ),
                    description: 'messageCanCarryImage'.tr(),
                  )
                : ScrollEdgeFade(
                    builder: (context, scrollController) => GridView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(
                        SolSpace.page,
                        0,
                        SolSpace.page,
                        SolSpace.xxl,
                      ),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 160,
                            mainAxisSpacing: SolSpace.md,
                            crossAxisSpacing: SolSpace.md,
                            childAspectRatio: 0.88,
                          ),
                      itemCount: images.length,
                      itemBuilder: (context, index) {
                        final file = images[index];
                        return _CloudFileTile(
                          file: file,
                          onTap: () => Navigator.of(
                            context,
                          ).pop(_AttachSelection.cloud(file)),
                        );
                      },
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.page,
              0,
              SolSpace.page,
              SolSpace.lg,
            ),
            child: Text(
              'linkedFilesSentById'.tr(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Asks the drive for the file behind an id and links it: the id the reader
  /// pasted is resolved before it becomes an attachment, so the tile wears the
  /// name the drive keeps rather than the paste.
  Future<void> _linkById(BuildContext context, WidgetRef ref) async {
    final file = await showAppSheet<PersonalityDriveFile>(
      context,
      title: 'linkFileByIdTitle'.tr(),
      heightFactor: 0.58,
      scrollable: false,
      builder: (_) => const _LinkByIdSheet(),
    );
    if (file == null || !context.mounted) return;
    Navigator.of(context).pop(_AttachSelection.cloud(file));
  }
}

/// One file in the attach sheet's grid: its picture, its name, and what the
/// drive says it weighs. Tapping it links the file and closes the sheet.
class _CloudFileTile extends StatelessWidget {
  const _CloudFileTile({required this.file, required this.onTap});

  final PersonalityDriveFile file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = file.byteSize;
    return Tooltip(
      message: 'linkCloudFile'.tr(namedArgs: {'name': file.displayName}),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: DriveImage(fileId: file.id)),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  SolSpace.md,
                  SolSpace.sm,
                  SolSpace.md,
                  SolSpace.md,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                    if (size != null && size > 0)
                      Text(
                        _formatBytes(size),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to a file the listing does not show: the reader pastes a drive file
/// id, the drive answers with the file it names, and that file is what gets
/// linked.
class _LinkByIdSheet extends HookConsumerWidget {
  const _LinkByIdSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> link() async {
      final id = controller.text.trim();
      if (id.isEmpty) {
        error.value = 'pasteFileIdFirst'.tr();
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        final file = await ref
            .read(personalityCoreServiceProvider)
            .driveFile(
              id,
              driveBaseUrl: ref.read(personalityDriveBaseUrlProvider),
            );
        if (!context.mounted) return;
        Navigator.of(context).pop(file);
      } catch (e) {
        busy.value = false;
        error.value = personalityErrorMessage(e);
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value ? null : link,
          child: busy.value
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('link'.tr()),
        ),
      ],
      child: TextField(
        controller: controller,
        autofocus: true,
        onSubmitted: (_) => link(),
        decoration: InputDecoration(
          labelText: 'fileId'.tr(),
          helperText: 'fileIdHelper'.tr(),
          errorText: error.value,
          errorMaxLines: 3,
        ),
      ),
    );
  }
}

/// What a failed drive listing leaves in the sheet: why, and the retry.
class _SheetFailure extends StatelessWidget {
  const _SheetFailure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'couldNotReadDrive'.tr(namedArgs: {'message': message}),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const Gap(8),
            TextButton(onPressed: onRetry, child: Text('retry'.tr())),
          ],
        ),
      ),
    );
  }
}

/// The move-to-group picker's answer: the group to move into, or null for
/// "ungrouped". Distinct from a dismissed picker, which is a null result.
class _GroupChoice {
  const _GroupChoice(this.groupId);

  final String? groupId;
}

/// The key of the collapsible tile that holds the archived groups.
const String _archivedSectionKey = '__archived__';

/// Whether the list opens its context menus on a secondary click, which is
/// what a pointer platform offers.
///
/// The touch platforms keep long-press for the selection gesture, so their
/// rows carry no menu at all — the selection strip holds the same actions — and
/// only their group tiles, which never take part in a selection, keep one.
bool get _pointerContextMenus =>
    defaultTargetPlatform != TargetPlatform.android &&
    defaultTargetPlatform != TargetPlatform.iOS;

/// The account's threads, with collapsible group tiles entwined in the list.
///
/// Selection is local to this widget: the wide-screen panel and the sheet each
/// hold their own, and both feed the same controller when a thread is opened.
class _ConversationList extends HookConsumerWidget {
  const _ConversationList({
    required this.activeId,
    required this.onSelect,
    this.activeAgentId,
    this.onOpenMain,
  });

  final String? activeId;
  final ValueChanged<String> onSelect;
  final String? activeAgentId;
  final VoidCallback? onOpenMain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Watched here rather than captured by the host, so the wide-screen panel
    // and the sheet always render current data.
    final conversationsAsync = ref.watch(personalityConversationsProvider);
    final conversations =
        conversationsAsync.value ?? const <SnPersonalityConversation>[];
    final loading = conversationsAsync.isLoading;
    final error = conversationsAsync.hasError
        ? 'failedToLoadConversations'.tr(
            namedArgs: {
              'message': personalityErrorMessage(conversationsAsync.error!),
            },
          )
        : null;
    final groups =
        ref.watch(personalityConversationGroupsProvider).value ??
        const <SnConversationGroup>[];
    final groupNames = {for (final group in groups) group.id: group.name};
    final agentNames = {
      for (final agent
          in ref.watch(personalityAgentsProvider).value ??
              const <SnPersonalityAgent>[])
        agent.id: agent.name.trim().isEmpty
            ? 'unnamedAgent'.tr()
            : agent.name.trim(),
    };

    final activeGroups = [
      for (final group in groups)
        if (!group.archived) group,
    ];
    final archivedGroups = [
      for (final group in groups)
        if (group.archived) group,
    ];

    // The loaded page is split here rather than on the server: each group's
    // threads, and the ones no (known) group holds.
    final grouped = <String, List<SnPersonalityConversation>>{};
    final ungrouped = <SnPersonalityConversation>[];
    for (final conversation in conversations) {
      final id = conversation.groupId;
      if (id != null && groupNames.containsKey(id)) {
        (grouped[id] ??= []).add(conversation);
      } else {
        ungrouped.add(conversation);
      }
    }

    final selected = useState<Set<String>>(const <String>{});
    final selecting = selected.value.isNotEmpty;

    // Expanded sections, keyed by group id; `_archivedSectionKey` is the tile
    // that holds the archived groups. Every section starts collapsed.
    final expanded = useState<Set<String>>(const <String>{});

    void toggleSection(String key) {
      final next = Set<String>.of(expanded.value);
      if (!next.add(key)) next.remove(key);
      expanded.value = next;
    }

    // The group holding the open thread opens itself, and so does the archived
    // tile when that thread lives in an archived group.
    useEffect(() {
      String? openGroupId;
      for (final conversation in conversations) {
        if (conversation.id == activeId) {
          openGroupId = conversation.groupId;
          break;
        }
      }
      if (openGroupId == null) return null;
      SnConversationGroup? openGroup;
      for (final group in groups) {
        if (group.id == openGroupId) {
          openGroup = group;
          break;
        }
      }
      if (openGroup == null) return null;
      final next = Set<String>.of(expanded.value);
      var changed = next.add(openGroup.id);
      if (openGroup.archived) {
        changed = next.add(_archivedSectionKey) || changed;
      }
      if (changed) expanded.value = next;
      return null;
    }, [activeId, groups, conversations]);

    // Both providers feed this list, so every mutation refetches both, and the
    // selection never survives one.
    void refresh() {
      ref.invalidate(personalityConversationsProvider);
      ref.invalidate(personalityConversationGroupsProvider);
      selected.value = const <String>{};
    }

    Future<void> assignGroup(List<String> ids, String? groupId) async {
      final api = ref.read(personalityApiProvider);
      try {
        await api.setConversationGroup(ids, groupId);
        if (!context.mounted) return;
        refresh();
        showSnackBar(
          groupId == null ? 'removedFromGroup'.tr() : 'movedToGroup'.tr(),
        );
      } catch (e) {
        showSnackBar(personalityErrorMessage(e));
      }
    }

    Future<void> moveToGroup(List<String> ids) async {
      final choice = await _pickConversationGroup(context, activeGroups);
      if (choice == null) return;
      await assignGroup(ids, choice.groupId);
    }

    Future<void> deleteConversations(List<String> ids) async {
      final many = ids.length > 1;
      final confirmed = await _confirmDialog(
        context,
        title: many
            ? 'deleteConversationsConfirmation'.tr(
                namedArgs: {'count': '${ids.length}'},
              )
            : 'deleteConversationConfirmation'.tr(),
        message: 'deleteConversationsDescription'.tr(),
        confirmLabel: 'delete'.tr(),
      );
      if (!confirmed || !context.mounted) return;
      final api = ref.read(personalityApiProvider);
      final controller = ref.read(insightChatControllerProvider.notifier);
      try {
        if (many) {
          await api.deleteConversations(ids);
        } else {
          await api.deleteConversation(ids.single);
        }
        for (final id in ids) {
          controller.conversationRemoved(id);
        }
        if (!context.mounted) return;
        refresh();
        showSnackBar(
          many
              ? 'conversationsDeleted'.plural(ids.length)
              : 'conversationDeleted'.tr(),
        );
      } catch (e) {
        showSnackBar(personalityErrorMessage(e));
      }
    }

    Future<void> runRowAction(
      ConversationRowAction action,
      SnPersonalityConversation conversation,
    ) async {
      switch (action) {
        case ConversationRowAction.moveToGroup:
          await moveToGroup([conversation.id]);
        case ConversationRowAction.removeFromGroup:
          await assignGroup([conversation.id], null);
        case ConversationRowAction.delete:
          await deleteConversations([conversation.id]);
      }
    }

    // Group mutations refetch both providers and drop the selection, exactly as
    // the row mutations do; only the success line differs.
    Future<void> runGroupMutation(
      Future<void> Function() action,
      String success,
    ) async {
      try {
        await action();
        if (!context.mounted) return;
        refresh();
        showSnackBar(success);
      } catch (e) {
        showSnackBar(personalityErrorMessage(e));
      }
    }

    void setGroupArchived(SnConversationGroup group, bool archived) {
      final api = ref.read(personalityApiProvider);
      runGroupMutation(
        () => api.updateConversationGroup(group.id, archived: archived),
        archived ? 'archivedMemoriesStayPinned'.tr() : 'groupRestored'.tr(),
      );
    }

    Future<void> renameGroup(SnConversationGroup group) async {
      final name = await _promptGroupName(context, title: 'renameGroup'.tr());
      if (name == null) return;
      final api = ref.read(personalityApiProvider);
      await runGroupMutation(
        () => api.updateConversationGroup(group.id, name: name),
        'groupRenamed'.tr(),
      );
    }

    Future<void> deleteGroup(SnConversationGroup group) async {
      final confirmed = await _confirmDialog(
        context,
        title: 'deleteGroupConfirmation'.tr(namedArgs: {'name': group.name}),
        message: 'deleteGroupDescription'.tr(),
        confirmLabel: 'delete'.tr(),
      );
      if (!confirmed) return;
      final api = ref.read(personalityApiProvider);
      await runGroupMutation(
        () => api.deleteConversationGroup(group.id),
        'groupDeleted'.tr(),
      );
    }

    Future<void> createGroup() async {
      final name = await _promptGroupName(context, title: 'newGroup'.tr());
      if (name == null) return;
      final api = ref.read(personalityApiProvider);
      await runGroupMutation(
        () => api.createConversationGroup(name: name),
        'groupCreated'.tr(),
      );
    }

    Future<void> runGroupAction(
      ConversationGroupAction action,
      SnConversationGroup group,
    ) async {
      switch (action) {
        case ConversationGroupAction.rename:
          await renameGroup(group);
        case ConversationGroupAction.archive:
          setGroupArchived(group, true);
        case ConversationGroupAction.unarchive:
          setGroupArchived(group, false);
        case ConversationGroupAction.delete:
          await deleteGroup(group);
      }
    }

    final Widget body;
    if (error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
              const Gap(8),
              TextButton(
                onPressed: () =>
                    ref.invalidate(personalityConversationsProvider),
                child: Text('retry'.tr()),
              ),
            ],
          ),
        ),
      );
    } else if (loading && conversations.isEmpty && groups.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: const CircularProgressIndicator(),
        ),
      );
    } else {
      // One compact line: the title leads, the agent and the time trail it,
      // and the row's own actions live in its context menu rather than behind
      // a button that would cost every row a second line. Selecting tints the
      // whole line; tapping an already-selected row drops it again.
      Widget row(SnPersonalityConversation conversation, {double indent = 0}) {
        final inSelection = selected.value.contains(conversation.id);
        final active = conversation.id == activeId;
        final title = conversation.title.trim();
        final lastMessageAt = conversation.lastMessageAt;

        void toggle() {
          final next = Set<String>.of(selected.value);
          if (!next.add(conversation.id)) next.remove(conversation.id);
          selected.value = next;
        }

        final muted = scheme.onSurfaceVariant.withValues(alpha: 0.8);
        Widget tile = Material(
          color: inSelection
              ? scheme.primaryContainer.withValues(alpha: 0.5)
              : active
              ? scheme.secondaryContainer.withValues(alpha: 0.55)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(SolRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: selecting ? toggle : () => onSelect(conversation.id),
            onLongPress: selecting
                ? null
                : () => selected.value = {...selected.value, conversation.id},
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.md,
                SolSpace.sm + SolSpace.xxs,
                SolSpace.md,
                SolSpace.sm + SolSpace.xxs,
              ),
              child: Row(
                children: [
                  if (conversation.isMain) ...[
                    Tooltip(
                      message: 'mainConversation'.tr(),
                      child: Icon(
                        Icons.home_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                    ),
                    const Gap(6),
                  ],
                  Expanded(
                    child: Text(
                      title.isEmpty ? 'untitled'.tr() : title,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                  const Gap(8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 108),
                    child: Text(
                      agentNames[conversation.agentId] ?? 'conversation'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    ),
                  ),
                  if (lastMessageAt != null) ...[
                    const Gap(8),
                    Text(
                      _formatRelative(lastMessageAt),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: muted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        if (_pointerContextMenus) {
          tile = ContextMenuWidget(
            contextMenuIsAllowed: (_) => !selecting,
            menuProvider: (_) => conversationRowMenu(
              grouped: conversation.groupId != null,
              onSelected: (action) => runRowAction(action, conversation),
            ),
            child: tile,
          );
        }
        return indent == 0
            ? tile
            : Padding(
                padding: EdgeInsets.only(left: indent),
                child: tile,
              );
      }

      // A group tile: tapping it folds its conversations in and out, and its
      // context menu renames, archives and deletes it. It keeps the menu on the
      // touch platforms too: a tile never joins a selection, so long-press is
      // free here, while a row's is not.
      Widget groupTile(SnConversationGroup group, {double indent = 0}) {
        final isExpanded = expanded.value.contains(group.id);
        final description = group.description.trim();
        final tile = ContextMenuWidget(
          menuProvider: (_) => conversationGroupMenu(
            archived: group.archived,
            onSelected: (action) => runGroupAction(action, group),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            visualDensity: VisualDensity.compact,
            leading: Icon(
              isExpanded ? Symbols.folder_open_rounded : Symbols.folder_rounded,
              color: scheme.onSurfaceVariant,
            ),
            title: Text(
              group.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              description.isNotEmpty
                  ? description
                  : 'conversationCount'.plural(group.conversationCount),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            onTap: () => toggleSection(group.id),
          ),
        );
        return indent == 0
            ? tile
            : Padding(
                padding: EdgeInsets.only(left: indent),
                child: tile,
              );
      }

      // The muted tile that gathers every archived group, itself collapsible.
      Widget archivedTile() {
        final isExpanded = expanded.value.contains(_archivedSectionKey);
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          visualDensity: VisualDensity.compact,
          leading: Icon(
            isExpanded ? Symbols.folder_open_rounded : Symbols.folder_rounded,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(
            'archived'.tr(),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          subtitle: Text(
            'archivedGroupCount'.plural(archivedGroups.length),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          onTap: () => toggleSection(_archivedSectionKey),
        );
      }

      Widget newGroupTile() => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        leading: Icon(Symbols.create_new_folder_rounded, color: scheme.primary),
        title: Text(
          'newGroup'.tr(),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: scheme.primary,
          ),
        ),
        onTap: () => createGroup(),
      );

      List<SnPersonalityConversation> inGroup(String id) =>
          grouped[id] ?? const <SnPersonalityConversation>[];

      body = ScrollEdgeFade(
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(
            SolSpace.md,
            SolSpace.sm,
            SolSpace.md,
            SolSpace.lg,
          ),
          children: [
            if (activeAgentId != null && onOpenMain != null)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                visualDensity: VisualDensity.compact,
                leading: Icon(
                  Icons.home_rounded,
                  color: scheme.primary,
                  size: 20,
                ),
                title: Text(
                  'mainConversation'.tr(),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'mainConversationHint'.tr(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                onTap: onOpenMain,
              ),
            if (!selecting) newGroupTile(),
            if (conversations.isEmpty && groups.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'noConversationsYet'.tr(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final group in activeGroups) ...[
              groupTile(group),
              if (expanded.value.contains(group.id))
                for (final conversation in inGroup(group.id))
                  row(conversation, indent: 16),
            ],
            if (activeGroups.isEmpty)
              for (final conversation in ungrouped) row(conversation)
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Text(
                  'ungrouped'.tr(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.9),
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              for (final conversation in ungrouped) row(conversation),
            ],
            if (archivedGroups.isNotEmpty) ...[
              archivedTile(),
              if (expanded.value.contains(_archivedSectionKey))
                for (final group in archivedGroups) ...[
                  groupTile(group, indent: 16),
                  if (expanded.value.contains(group.id))
                    for (final conversation in inGroup(group.id))
                      row(conversation, indent: 32),
                ],
            ],
          ],
        ),
      );
    }

    return Column(
      children: [
        if (selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.md,
              SolSpace.sm,
              SolSpace.md,
              SolSpace.xs,
            ),
            child: Material(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(SolRadius.md),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: SolSpace.xs,
                  vertical: SolSpace.xxs,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'exitSelection'.tr(),
                      onPressed: () => selected.value = const <String>{},
                      icon: const Icon(Symbols.close),
                    ),
                    Text(
                      'selectedCount'.tr(
                        namedArgs: {'count': '${selected.value.length}'},
                      ),
                      style: theme.textTheme.labelLarge,
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'moveToGroupAction'.tr(),
                      onPressed: () => moveToGroup(selected.value.toList()),
                      icon: const Icon(Symbols.playlist_add),
                    ),
                    IconButton(
                      tooltip: 'delete'.tr(),
                      onPressed: () =>
                          deleteConversations(selected.value.toList()),
                      icon: const Icon(Symbols.delete_outline),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(child: body),
      ],
    );
  }
}

/// The move-to-group picker: each group, plus the choice to ungroup. A null
/// result means the reader dismissed it without choosing.
Future<_GroupChoice?> _pickConversationGroup(
  BuildContext context,
  List<SnConversationGroup> groups,
) {
  return showAppSheet<_GroupChoice>(
    context,
    title: 'moveToGroup'.tr(),
    heightFactor: 0.55,
    builder: (sheetContext) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: SolSpace.md),
            leading: const Icon(Symbols.folder_rounded),
            title: Text(group.name),
            onTap: () => Navigator.of(sheetContext).pop(_GroupChoice(group.id)),
          ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: SolSpace.md),
          leading: const Icon(Symbols.folder_open_rounded),
          title: Text('ungrouped'.tr()),
          onTap: () => Navigator.of(sheetContext).pop(const _GroupChoice(null)),
        ),
      ],
    ),
  );
}

/// Asks for a group name, returning the trimmed text or null when cancelled.
Future<String?> _promptGroupName(
  BuildContext context, {
  required String title,
  String initial = '',
}) {
  return showAppSheet<String>(
    context,
    title: title,
    heightFactor: 0.48,
    scrollable: false,
    builder: (_) => _GroupNameSheet(initial: initial),
  );
}

class _GroupNameSheet extends HookWidget {
  const _GroupNameSheet({required this.initial});

  final String initial;

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: initial);

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text.trim()),
          child: Text('save'.tr()),
        ),
      ],
      child: TextField(
        autofocus: true,
        controller: controller,
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        decoration: const InputDecoration(),
      ),
    );
  }
}

/// A yes/no confirmation as a bottom sheet.
Future<bool> _confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) {
  return showConfirmSheet(
    context,
    title: title,
    message: message,
    confirmLabel: confirmLabel,
  );
}

/// A quiet centered placeholder: icon over a title and a one-line hint.
class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    this.description,
  });

  final IconData icon;
  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: scheme.onSurfaceVariant),
            const Gap(10),
            Text(title, style: theme.textTheme.titleSmall),
            if (description != null) ...[
              const Gap(4),
              Text(
                description!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

/// A block pasted into the composer at least this long is hard to read in the
/// message field, so it becomes a text attachment instead. Shorter pastes stay
/// inline, where they read as part of the message.
const int kPasteTextAttachmentChars = 1000;

/// The one contiguous block [after] gained over [before], with where it starts,
/// or null when the change was not a single insertion (a deletion, a typing
/// burst of separate edits, an IME composition).
({int start, String text})? _insertedBlock(String before, String after) {
  if (after.length <= before.length) return null;
  var start = 0;
  while (start < before.length && before[start] == after[start]) {
    start++;
  }
  var suffix = 0;
  while (suffix < before.length - start &&
      suffix < after.length - start &&
      before[before.length - 1 - suffix] == after[after.length - 1 - suffix]) {
    suffix++;
  }
  final text = after.substring(start, after.length - suffix);
  if (after.replaceRange(start, start + text.length, '') != before) return null;
  return (start: start, text: text);
}

/// A file's size as a tile can hold it: `812 B`, `12.3 kB`, `4.5 MB`.
String _formatBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000000) return _scaled(bytes / 1000, 'kB');
  return _scaled(bytes / 1000000, 'MB');
}

/// meter uses, for the same reason: a glance, not a ledger.
String _formatCharacters(int value) {
  if (value <= 0) return 'empty'.tr();
  if (value < 1000) return 'charactersCount'.tr(namedArgs: {'count': '$value'});
  final thousands = value / 1000;
  final text = thousands.toStringAsFixed(thousands < 100 ? 1 : 0);
  final trimmed = text.endsWith('.0')
      ? text.substring(0, text.length - 2)
      : text;
  return 'charactersCountK'.tr(namedArgs: {'count': trimmed});
}

/// A tiny relative-time label for conversation timestamps.
String _formatRelative(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  final diff = now.difference(local);
  if (diff.inSeconds < 60) return 'justNow'.tr();
  if (diff.inMinutes < 60)
    return 'minutesAgo'.tr(namedArgs: {'count': '${diff.inMinutes}'});
  if (diff.inHours < 24 && now.day == local.day) {
    return 'hoursAgo'.tr(namedArgs: {'count': '${diff.inHours}'});
  }
  if (diff.inDays < 7)
    return 'daysAgo'.tr(namedArgs: {'count': '${diff.inDays}'});
  return '${local.year}-${_two(local.month)}-${_two(local.day)}';
}
