import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/personality/insight_chat_controller.dart';
import 'package:persynth/personality/interaction_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/ask_user_form.dart';

/// The account's attention surface: pending `ask_user` questions, node-tool
/// approvals, and unread agent notifications, all in one sheet.
///
/// Answering from here works for the open conversation and for background
/// agents alike: every action calls the same durable job endpoint and refreshes
/// the inbox when it returns.
class InboxSheet extends HookConsumerWidget {
  const InboxSheet({super.key, this.onOpenConversation});

  /// Called after the sheet is closed to navigate to a thread.
  final ValueChanged<String>? onOpenConversation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inboxAsync = ref.watch(agentInboxProvider);
    final agents =
        ref.watch(personalityAgentsProvider).value ??
        const <SnPersonalityAgent>[];
    final agentNames = {
      for (final agent in agents)
        agent.id: agent.name.trim().isEmpty
            ? 'unnamedAgent'.tr()
            : agent.name.trim(),
    };
    final busyItem = useState<String?>(null);

    Future<void> runAction(
      String itemId,
      Future<void> Function() action, {
      bool clearPendingJob = true,
    }) async {
      if (busyItem.value != null) return;
      busyItem.value = itemId;
      try {
        await action();
        ref.invalidate(agentInboxProvider);
        ref.invalidate(personalityConversationsProvider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) busyItem.value = null;
      }
    }

    Future<void> answerQuestion(SnInboxItem item) async {
      final questions = item.questions;
      if (questions.isEmpty || item.threadId.isEmpty || item.jobId.isEmpty) {
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('answerQuestions'.tr()),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: AskUserForm(
                questions: questions,
                onSubmit: (answers) async {
                  await ref
                      .read(personalityApiProvider)
                      .answerRunJob(
                        conversationId: item.threadId,
                        runId: item.runId,
                        jobId: item.jobId,
                        answers: answers,
                      );
                  ref.invalidate(agentInboxProvider);
                  ref.invalidate(personalityConversationsProvider);
                  ref
                      .read(insightChatControllerProvider.notifier)
                      .clearPendingInputForJob(item.jobId);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('cancel'.tr()),
            ),
          ],
        ),
      );
    }

    Future<void> decideApproval(SnInboxItem item, bool approved) async {
      if (item.threadId.isEmpty || item.jobId.isEmpty) return;
      await runAction(item.id, () async {
        await ref
            .read(personalityApiProvider)
            .decideRunJob(
              conversationId: item.threadId,
              runId: item.runId,
              jobId: item.jobId,
              approved: approved,
            );
        ref
            .read(insightChatControllerProvider.notifier)
            .clearPendingInputForJob(item.jobId);
      });
    }

    Future<void> continueRunItem(SnInboxItem item) async {
      if (item.threadId.isEmpty || item.runId.isEmpty) return;
      await runAction(item.id, () async {
        await ref
            .read(personalityApiProvider)
            .continueRun(item.threadId, item.runId);
        if (item.isNotification) {
          try {
            await ref
                .read(personalityApiProvider)
                .markNotificationRead(item.id);
          } catch (_) {
            // The run continues even if the notification stayed unread.
          }
        }
      });
    }

    Future<void> markRead(SnInboxItem item, {bool open = false}) async {
      if (item.isNotification) {
        await runAction(item.id, () async {
          try {
            await ref
                .read(personalityApiProvider)
                .markNotificationRead(item.id);
          } catch (_) {
            // Opening the thread is still useful if marking read raced.
          }
        });
      }
      if (!open) return;
      final threadId = _threadIdForItem(item);
      if (threadId.isEmpty || onOpenConversation == null) return;
      if (context.mounted) Navigator.of(context).maybePop();
      onOpenConversation?.call(threadId);
    }

    Future<void> notificationAction(
      SnInboxItem item,
      SnNotificationAction action,
    ) async {
      switch (action.intent) {
        case 'approve_job':
          await decideApproval(item, true);
        case 'deny_job':
          await decideApproval(item, false);
        case 'continue_run':
          await continueRunItem(item);
        case 'open_thread':
        case 'answer_job':
          await markRead(item, open: true);
      }
    }

    Widget body() {
      return inboxAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'failedToLoadInbox'.tr(
                    namedArgs: {'message': personalityErrorMessage(error)},
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
                const Gap(8),
                TextButton(
                  onPressed: () => ref.invalidate(agentInboxProvider),
                  child: Text('retry'.tr()),
                ),
              ],
            ),
          ),
        ),
        data: (inbox) {
          if (inbox.items.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'inboxEmpty'.tr(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.page,
              SolSpace.sm,
              SolSpace.page,
              SolSpace.xxl,
            ),
            itemCount: inbox.items.length,
            separatorBuilder: (_, _) => const Gap(SolSpace.md),
            itemBuilder: (context, index) {
              final item = inbox.items[index];
              final busy = busyItem.value == item.id;
              return _InboxItemCard(
                item: item,
                agentName: agentNames[item.agentId] ?? 'conversation'.tr(),
                busy: busy,
                onAnswer: () => answerQuestion(item),
                onApprove: () => decideApproval(item, true),
                onDeny: () => decideApproval(item, false),
                onRead: () => markRead(item),
                onOpen: _threadIdForItem(item).isEmpty
                    ? null
                    : () => markRead(item, open: true),
                onAction: (action) => notificationAction(item, action),
              );
            },
          );
        },
      );
    }

    final inbox = inboxAsync.value;
    final counts = inbox?.counts ?? const SnInboxCounts();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.78,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.page,
                SolSpace.md,
                SolSpace.md,
                SolSpace.sm,
              ),
              child: Row(
                children: [
                  Icon(Symbols.inbox_rounded, color: scheme.primary),
                  const Gap(8),
                  Text('inbox'.tr(), style: theme.textTheme.titleLarge),
                  const Gap(10),
                  if (counts.questions > 0)
                    _CountBadge(
                      label: 'questionsCount'.tr(
                        namedArgs: {'count': '${counts.questions}'},
                      ),
                    ),
                  if (counts.approvals > 0) ...[
                    const Gap(6),
                    _CountBadge(
                      label: 'approvalsCount'.tr(
                        namedArgs: {'count': '${counts.approvals}'},
                      ),
                    ),
                  ],
                  if (counts.notifications > 0) ...[
                    const Gap(6),
                    _CountBadge(
                      label: 'notificationsCount'.tr(
                        namedArgs: {'count': '${counts.notifications}'},
                      ),
                    ),
                  ],
                  const Spacer(),
                  IconButton(
                    tooltip: 'refresh'.tr(),
                    onPressed: () => ref.invalidate(agentInboxProvider),
                    icon: const Icon(Symbols.refresh_rounded),
                  ),
                ],
              ),
            ),
            Expanded(child: body()),
          ],
        ),
      ),
    );
  }
}

String _threadIdForItem(SnInboxItem item) {
  if (item.threadId.isNotEmpty) return item.threadId;
  final link = item.deepLink;
  if (link.isEmpty) return '';
  final uri = Uri.tryParse(link);
  if (uri == null) return '';
  final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  if (segments.length >= 2 &&
      segments[segments.length - 2] == 'conversations') {
    return segments.last;
  }
  return '';
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: SolSpace.sm + SolSpace.xxs,
        vertical: SolSpace.xxs + 1,
      ),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: SolRadius.pillRadius,
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _InboxItemCard extends StatelessWidget {
  const _InboxItemCard({
    required this.item,
    required this.agentName,
    required this.busy,
    required this.onAnswer,
    required this.onApprove,
    required this.onDeny,
    required this.onRead,
    required this.onOpen,
    required this.onAction,
  });

  final SnInboxItem item;
  final String agentName;
  final bool busy;
  final VoidCallback onAnswer;
  final VoidCallback onApprove;
  final VoidCallback onDeny;
  final VoidCallback onRead;
  final VoidCallback? onOpen;
  final ValueChanged<SnNotificationAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final icon = switch (item.kind) {
      'question' => Symbols.help_rounded,
      'approval' => Symbols.verified_user_rounded,
      _ => Symbols.notifications_rounded,
    };
    final Color tone = switch (item.priority) {
      'urgent' => scheme.error,
      'attention' => scheme.primary,
      _ => scheme.onSurfaceVariant,
    };

    final children = <Widget>[];
    if (item.isQuestion) {
      final questions = item.questions;
      children.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final question in questions.take(2))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  question.question.isEmpty ? question.id : question.question,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            if (questions.length > 2)
              Text(
                '+${questions.length - 2}',
                style: theme.textTheme.labelSmall,
              ),
          ],
        ),
      );
      children.add(
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            onPressed: busy ? null : onAnswer,
            icon: const Icon(Symbols.send_rounded, size: 18),
            label: Text('answer'.tr()),
          ),
        ),
      );
    } else if (item.isApproval) {
      final data = item.approvalData;
      final tool = (data['tool'] ?? data['tool_name'] ?? item.title)
          .toString()
          .trim();
      final cwd = (data['cwd'] ?? '').toString().trim();
      final args = data['arguments'];
      final argsText = args == null
          ? ''
          : (args is String ? args : jsonEncode(args));
      children.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tool.isNotEmpty)
              Text(
                'toolLabel'.tr(namedArgs: {'tool': tool}),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (cwd.isNotEmpty)
              Text(
                'directoryLabel'.tr(namedArgs: {'path': cwd}),
                style: theme.textTheme.labelSmall,
              ),
            if (argsText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  argsText.length > 400
                      ? '${argsText.substring(0, 400)}…'
                      : argsText,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
              ),
          ],
        ),
      );
      children.add(
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: busy ? null : onDeny,
              child: Text('deny'.tr()),
            ),
            const Gap(8),
            FilledButton(
              onPressed: busy ? null : onApprove,
              child: Text('approve'.tr()),
            ),
          ],
        ),
      );
    } else {
      children.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item.title.isNotEmpty)
              Text(
                item.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (item.body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(item.body, style: theme.textTheme.bodySmall),
              ),
          ],
        ),
      );
      if (item.actions.isNotEmpty) {
        children.add(
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final action in item.actions)
                OutlinedButton(
                  onPressed: busy ? null : () => onAction(action),
                  child: Text(action.label),
                ),
            ],
          ),
        );
      }
      children.add(
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (!item.read)
              TextButton(
                onPressed: busy ? null : onRead,
                child: Text('markRead'.tr()),
              ),
            if (onOpen != null) ...[
              const Gap(8),
              FilledButton.tonal(
                onPressed: busy ? null : onOpen,
                child: Text('openThread'.tr()),
              ),
            ],
          ],
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: tone),
                const Gap(8),
                Expanded(
                  child: Text(
                    agentName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (item.isNotification && item.priority.isNotEmpty)
                  Text(
                    item.priority,
                    style: theme.textTheme.labelSmall?.copyWith(color: tone),
                  ),
                if (item.createdAt != null) ...[
                  const Gap(8),
                  Text(
                    _inboxTime(item.createdAt!),
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ],
            ),
            const Gap(8),
            ...children,
            if (busy) ...[
              const Gap(8),
              const LinearProgressIndicator(minHeight: 2),
            ],
          ],
        ),
      ),
    );
  }
}

String _inboxTime(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}
