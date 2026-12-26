import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:super_context_menu/super_context_menu.dart';

import 'package:persynth/auth/solar_auth_controller.dart';
import 'package:persynth/personality/insight_chat_controller.dart';
import 'package:persynth/personality/interaction_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/screens/conversation_context_menus.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/agent_avatar.dart';
import 'package:persynth/widgets/app_sheet.dart';

/// Width at which the conversation shell switches from the single-pane mobile
/// hub-to-chat flow to the desktop two-pane split layout (matching Solian's
/// `kWideScreenWidth`).
const double kWideConversationWidth = 768.0;

/// Returns whether [context] is wide enough for the desktop split layout.
bool isWideConversationLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kWideConversationWidth;

/// Key of the collapsible tile holding archived conversation groups.
const String _archivedSectionKey = '__archived__';

/// Whether the list opens its context menus on a secondary click.
bool get _pointerContextMenus =>
    defaultTargetPlatform != TargetPlatform.android &&
    defaultTargetPlatform != TargetPlatform.iOS;

/// Desktop left sidebar: Grok Bot-inspired search, agents list, conversations
/// directory, and bottom Inbox / Account footer, inside a Solian-style
/// resizable pane.
class ConversationSidebar extends HookConsumerWidget {
  const ConversationSidebar({
    super.key,
    required this.agents,
    required this.activeAgentId,
    required this.activeConversationId,
    required this.busy,
    required this.onSelectAgent,
    required this.onSelectConversation,
    required this.onNewConversation,
    required this.onOpenInbox,
    required this.onOpenSettings,
  });

  final List<SnPersonalityAgent> agents;
  final String? activeAgentId;
  final String? activeConversationId;
  final bool busy;
  final ValueChanged<String> onSelectAgent;
  final ValueChanged<String> onSelectConversation;
  final VoidCallback onNewConversation;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final collapsed = useState(false);
    final sidebarWidth = useState(292.0);
    const compactWidth = 68.0;
    const minWidth = 240.0;
    const maxWidth = 440.0;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final searchController = useTextEditingController();
    final searchQuery = useState('');
    final user = ref.watch(solarAuthStateProvider.select((s) => s.user));
    final inbox = ref.watch(agentInboxProvider).value;
    final inboxCount = inbox?.counts.total ?? 0;

    final attentionAgentIds = <String>{
      if (inbox != null)
        for (final item in inbox.items)
          if (item.agentId.isNotEmpty) item.agentId,
    };

    Widget buildCompactRail() {
      return Column(
        key: const ValueKey('sidebar-compact'),
        children: [
          Padding(
            padding: const EdgeInsets.only(top: SolSpace.md, bottom: SolSpace.xs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'expandSidebar'.tr(),
                  onPressed: () => collapsed.value = false,
                  icon: const Icon(Symbols.left_panel_open_rounded, size: 20),
                ),
                const Gap(SolSpace.xs),
                IconButton(
                  tooltip: 'newChat'.tr(),
                  onPressed: busy ? null : onNewConversation,
                  icon: const Icon(Symbols.edit_square_rounded, size: 20),
                ),
              ],
            ),
          ),
          Expanded(
            child: ScrollEdgeFade(
              builder: (context, controller) => ListView.separated(
                controller: controller,
                padding: const EdgeInsets.symmetric(
                  horizontal: SolSpace.sm,
                  vertical: SolSpace.sm,
                ),
                itemCount: agents.length,
                separatorBuilder: (_, _) => const Gap(SolSpace.sm),
                itemBuilder: (context, index) {
                  final agent = agents[index];
                  final name = agent.name.trim().isEmpty
                      ? 'unnamedAgent'.tr()
                      : agent.name.trim();
                  final isSelected = agent.id == activeAgentId;
                  return Tooltip(
                    message: name,
                    child: Center(
                      child: Material(
                        color: isSelected
                            ? scheme.secondaryContainer.withValues(alpha: 0.7)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(SolRadius.md),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: busy ? null : () => onSelectAgent(agent.id),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: AgentAvatar(
                              size: 36,
                              agentId: agent.id,
                              busy: busy && isSelected,
                              showPresence: isSelected,
                              hasAttention: attentionAgentIds.contains(agent.id),
                              ringColor: scheme.surface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.xs,
              SolSpace.xs,
              SolSpace.xs,
              SolSpace.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'inbox'.tr(),
                  onPressed: onOpenInbox,
                  icon: Badge.count(
                    count: inboxCount,
                    isLabelVisible: inboxCount > 0,
                    child: const Icon(Symbols.inbox_rounded, size: 20),
                  ),
                ),
                const Gap(SolSpace.xs),
                Tooltip(
                  message: (user?.name.trim().isNotEmpty ?? false)
                      ? '${user!.name.trim()} · ${'settings'.tr()}'
                      : 'settings'.tr(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onOpenSettings,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: AccountAvatar(user: user, size: 28),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    Widget buildExpandedSidebar() {
      return Column(
        key: const ValueKey('sidebar-expanded'),
        children: [
          // Top search bar + compose + collapse buttons.
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.md,
              SolSpace.md,
              SolSpace.xs,
              SolSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SidebarSearchField(
                    controller: searchController,
                    query: searchQuery.value,
                    onChanged: (value) => searchQuery.value = value,
                    onClear: () {
                      searchController.clear();
                      searchQuery.value = '';
                    },
                  ),
                ),
                const Gap(SolSpace.xxs),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'newChat'.tr(),
                  onPressed: busy ? null : onNewConversation,
                  icon: const Icon(Symbols.edit_square_rounded, size: 20),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'collapseSidebar'.tr(),
                  onPressed: () => collapsed.value = true,
                  icon: const Icon(Symbols.left_panel_close_rounded, size: 20),
                ),
              ],
            ),
          ),
          Expanded(
            child: _DirectoryScrollBody(
              compact: true,
              agents: agents,
              activeAgentId: activeAgentId,
              activeConversationId: activeConversationId,
              busy: busy,
              searchQuery: searchQuery.value,
              inbox: inbox,
              onSelectAgent: onSelectAgent,
              onSelectConversation: onSelectConversation,
            ),
          ),
          // Bottom footer: Inbox + Account/Settings (Grok Bot style).
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.sm,
              SolSpace.xs,
              SolSpace.sm,
              SolSpace.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SidebarFooterItem(
                  leading: Badge.count(
                    count: inboxCount,
                    isLabelVisible: inboxCount > 0,
                    child: Icon(
                      Symbols.inbox_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  label: 'inbox'.tr(),
                  onTap: onOpenInbox,
                ),
                const Gap(SolSpace.xxs),
                _SidebarFooterItem(
                  leading: AccountAvatar(user: user, size: 26),
                  label: (user?.name.trim().isNotEmpty ?? false)
                      ? user!.name.trim()
                      : 'settings'.tr(),
                  trailing: Icon(
                    Symbols.tune_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: 'settings'.tr(),
                  onTap: onOpenSettings,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return AnimatedContainer(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: collapsed.value ? compactWidth : sidebarWidth.value,
      child: Stack(
        children: [
          AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 160),
            child: collapsed.value
                ? buildCompactRail()
                : ClipRect(
                    key: const ValueKey('sidebar-expanded-clip'),
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: sidebarWidth.value,
                      maxWidth: sidebarWidth.value,
                      child: buildExpandedSidebar(),
                    ),
                  ),
          ),
          // Resizable right-edge drag handle when expanded.
          if (!collapsed.value)
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragUpdate: (details) {
                    sidebarWidth.value = (sidebarWidth.value + details.delta.dx)
                        .clamp(minWidth, maxWidth);
                  },
                  child: const SizedBox(width: 8),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Mobile first page: Grok Bot iOS-inspired hub with the user avatar, quick
/// search / inbox / compose actions, top featured agents strip, and the full
/// conversations directory below.
class ConversationHubPage extends HookConsumerWidget {
  const ConversationHubPage({
    super.key,
    required this.agents,
    required this.activeAgentId,
    required this.activeConversationId,
    required this.busy,
    required this.onSelectAgent,
    required this.onSelectConversation,
    required this.onNewConversation,
    required this.onOpenInbox,
    required this.onOpenSettings,
  });

  final List<SnPersonalityAgent> agents;
  final String? activeAgentId;
  final String? activeConversationId;
  final bool busy;
  final ValueChanged<String> onSelectAgent;
  final ValueChanged<String> onSelectConversation;
  final VoidCallback onNewConversation;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final searching = useState(false);
    final searchController = useTextEditingController();
    final searchQuery = useState('');
    final user = ref.watch(solarAuthStateProvider.select((s) => s.user));
    final inbox = ref.watch(agentInboxProvider).value;
    final inboxCount = inbox?.counts.total ?? 0;

    void stopSearch() {
      searching.value = false;
      searchController.clear();
      searchQuery.value = '';
    }

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        leadingWidth: 56,
        leading: Center(
          child: Tooltip(
            message: 'settings'.tr(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onOpenSettings,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: AccountAvatar(user: user, size: 34),
              ),
            ),
          ),
        ),
        titleSpacing: SolSpace.xs,
        title: searching.value
            ? TextField(
                controller: searchController,
                autofocus: true,
                onChanged: (value) => searchQuery.value = value,
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: 'actionSearch'.tr(),
                  filled: false,
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  isDense: true,
                ),
              )
            : Text(
                'appNamePersynth'.tr(),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
        actions: [
          IconButton(
            tooltip: searching.value ? 'close'.tr() : 'actionSearch'.tr(),
            onPressed: () {
              if (searching.value) {
                stopSearch();
              } else {
                searching.value = true;
              }
            },
            icon: Icon(
              searching.value ? Symbols.close_rounded : Symbols.search_rounded,
            ),
          ),
          IconButton(
            tooltip: 'inbox'.tr(),
            onPressed: onOpenInbox,
            icon: Badge.count(
              count: inboxCount,
              isLabelVisible: inboxCount > 0,
              child: const Icon(Symbols.inbox_rounded),
            ),
          ),
          IconButton(
            tooltip: 'newChat'.tr(),
            onPressed: busy ? null : onNewConversation,
            icon: const Icon(Symbols.edit_square_rounded),
          ),
          const Gap(SolSpace.xs),
        ],
      ),
      body: _DirectoryScrollBody(
        compact: false,
        agents: agents,
        activeAgentId: activeAgentId,
        activeConversationId: activeConversationId,
        busy: busy,
        searchQuery: searchQuery.value,
        inbox: inbox,
        onSelectAgent: onSelectAgent,
        onSelectConversation: onSelectConversation,
      ),
    );
  }
}

class _SidebarSearchField extends StatelessWidget {
  const _SidebarSearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      height: 38,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: theme.textTheme.bodyMedium,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText: 'actionSearch'.tr(),
          isDense: true,
          filled: true,
          fillColor: scheme.surfaceContainerHigh,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: SolSpace.md,
            vertical: SolSpace.sm,
          ),
          prefixIcon: Icon(
            Symbols.search_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 34,
            minHeight: 34,
          ),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  onPressed: onClear,
                  icon: Icon(
                    Symbols.close_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
          border: const OutlineInputBorder(
            borderRadius: SolRadius.pillRadius,
            borderSide: BorderSide.none,
          ),
          focusedBorder: const OutlineInputBorder(
            borderRadius: SolRadius.pillRadius,
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

class _SidebarFooterItem extends StatelessWidget {
  const _SidebarFooterItem({
    required this.leading,
    required this.label,
    required this.onTap,
    this.trailing,
    this.tooltip,
  });

  final Widget leading;
  final String label;
  final VoidCallback onTap;
  final Widget? trailing;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget row = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(SolRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.md,
            vertical: SolSpace.sm + SolSpace.xxs,
          ),
          child: Row(
            children: [
              SizedBox(width: 28, child: Center(child: leading)),
              const Gap(SolSpace.md),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null) ...[const Gap(SolSpace.sm), trailing!],
            ],
          ),
        ),
      ),
    );
    if (tooltip != null) {
      row = Tooltip(message: tooltip!, child: row);
    }
    return row;
  }
}

/// Shared scrollable body for both the desktop sidebar (`compact: true`) and
/// the mobile first-page hub (`compact: false`).
///
/// Renders agents first (featured avatar strip on mobile, compact contact rows
/// on desktop) followed by the account's conversations, groups, and archived
/// groups.
class _DirectoryScrollBody extends HookConsumerWidget {
  const _DirectoryScrollBody({
    required this.compact,
    required this.agents,
    required this.activeAgentId,
    required this.activeConversationId,
    required this.busy,
    required this.searchQuery,
    required this.inbox,
    required this.onSelectAgent,
    required this.onSelectConversation,
  });

  final bool compact;
  final List<SnPersonalityAgent> agents;
  final String? activeAgentId;
  final String? activeConversationId;
  final bool busy;
  final String searchQuery;
  final SnAgentInbox? inbox;
  final ValueChanged<String> onSelectAgent;
  final ValueChanged<String> onSelectConversation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
      for (final agent in agents)
        agent.id: agent.name.trim().isEmpty
            ? 'unnamedAgent'.tr()
            : agent.name.trim(),
    };

    final attentionAgentIds = <String>{};
    final attentionThreadIds = <String>{};
    if (inbox != null) {
      for (final item in inbox!.items) {
        if (item.agentId.isNotEmpty) attentionAgentIds.add(item.agentId);
        if (item.threadId.isNotEmpty) attentionThreadIds.add(item.threadId);
      }
    }

    final normalizedQuery = searchQuery.trim().toLowerCase();
    final isSearching = normalizedQuery.isNotEmpty;

    bool matchesAgent(SnPersonalityAgent agent) {
      if (!isSearching) return true;
      final name = agent.name.toLowerCase();
      final desc = (agent.description ?? '').toLowerCase();
      return name.contains(normalizedQuery) || desc.contains(normalizedQuery);
    }

    bool matchesConversation(SnPersonalityConversation c) {
      if (!isSearching) return true;
      final title = c.title.toLowerCase();
      final agentName = (agentNames[c.agentId] ?? '').toLowerCase();
      return title.contains(normalizedQuery) ||
          agentName.contains(normalizedQuery);
    }

    final visibleAgents = [
      for (final agent in agents)
        if (matchesAgent(agent)) agent,
    ];
    // Each agent's persistent main conversation is already represented by the
    // agent entry itself, so the conversations list shows only separate threads.
    final visibleConversations = [
      for (final c in conversations)
        if (!c.isMain && matchesConversation(c)) c,
    ];

    final activeGroups = [
      for (final group in groups)
        if (!group.archived) group,
    ];
    final archivedGroups = [
      for (final group in groups)
        if (group.archived) group,
    ];

    final grouped = <String, List<SnPersonalityConversation>>{};
    final ungrouped = <SnPersonalityConversation>[];
    for (final conversation in visibleConversations) {
      final id = conversation.groupId;
      if (id != null && groupNames.containsKey(id)) {
        (grouped[id] ??= []).add(conversation);
      } else {
        ungrouped.add(conversation);
      }
    }

    final selected = useState<Set<String>>(const <String>{});
    final selecting = selected.value.isNotEmpty;
    final expanded = useState<Set<String>>(const <String>{});

    void toggleSection(String key) {
      final next = Set<String>.of(expanded.value);
      if (!next.add(key)) next.remove(key);
      expanded.value = next;
    }

    // Automatically expand the group holding the open conversation.
    useEffect(() {
      String? openGroupId;
      for (final conversation in conversations) {
        if (conversation.id == activeConversationId) {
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
    }, [activeConversationId, groups, conversations]);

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
      final confirmed = await showConfirmSheet(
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

    Future<void> forkConversationRow(
      SnPersonalityConversation conversation,
    ) async {
      try {
        final result = await ref
            .read(personalityApiProvider)
            .forkConversation(conversation.id);
        if (!context.mounted) return;
        refresh();
        if (result.id.isNotEmpty) {
          onSelectConversation(result.id);
        }
        showSnackBar(
          'conversationForked'.tr(
            namedArgs: {'count': '${result.copiedMessages}'},
          ),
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
        case ConversationRowAction.fork:
          await forkConversationRow(conversation);
        case ConversationRowAction.moveToGroup:
          await moveToGroup([conversation.id]);
        case ConversationRowAction.removeFromGroup:
          await assignGroup([conversation.id], null);
        case ConversationRowAction.delete:
          await deleteConversations([conversation.id]);
      }
    }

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
      final name = await _promptGroupName(
        context,
        title: 'renameGroup'.tr(),
        initial: group.name,
      );
      if (name == null) return;
      final api = ref.read(personalityApiProvider);
      await runGroupMutation(
        () => api.updateConversationGroup(group.id, name: name),
        'groupRenamed'.tr(),
      );
    }

    Future<void> deleteGroup(SnConversationGroup group) async {
      final confirmed = await showConfirmSheet(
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

    Widget conversationRow(
      SnPersonalityConversation conversation, {
      double indent = 0,
    }) {
      final inSelection = selected.value.contains(conversation.id);
      final active = compact && conversation.id == activeConversationId;
      final title = conversation.title.trim();
      final lastMessageAt = conversation.lastMessageAt;
      final agentName = agentNames[conversation.agentId] ?? 'conversation'.tr();
      final hasAttention = attentionThreadIds.contains(conversation.id);

      void toggle() {
        final next = Set<String>.of(selected.value);
        if (!next.add(conversation.id)) next.remove(conversation.id);
        selected.value = next;
      }

      final muted = scheme.onSurfaceVariant.withValues(alpha: 0.85);
      final avatarSize = compact ? 32.0 : 44.0;

      Widget tile = Material(
        color: inSelection
            ? scheme.primaryContainer.withValues(alpha: 0.5)
            : active
            ? scheme.secondaryContainer.withValues(alpha: 0.65)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: selecting
              ? toggle
              : () => onSelectConversation(conversation.id),
          onLongPress: selecting
              ? null
              : () => selected.value = {...selected.value, conversation.id},
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? SolSpace.sm + SolSpace.xs : SolSpace.md,
              vertical: compact ? SolSpace.sm : SolSpace.sm + SolSpace.xxs,
            ),
            child: Row(
              children: [
                AgentAvatar(
                  size: avatarSize,
                  agentId: conversation.agentId,
                  busy: busy && conversation.id == activeConversationId,
                  showPresence: false,
                  hasAttention: hasAttention,
                  ringColor: scheme.surface,
                ),
                Gap(compact ? SolSpace.sm + SolSpace.xxs : SolSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          if (conversation.isMain) ...[
                            Icon(
                              Icons.home_rounded,
                              size: 14,
                              color: scheme.primary,
                            ),
                            const Gap(4),
                          ],
                          Expanded(
                            child: Text(
                              title.isEmpty ? 'untitled'.tr() : title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  (compact
                                          ? theme.textTheme.bodyMedium
                                          : theme.textTheme.titleSmall)
                                      ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: -0.1,
                                      ),
                            ),
                          ),
                          if (lastMessageAt != null) ...[
                            const Gap(SolSpace.sm),
                            Text(
                              _formatRelativeTime(lastMessageAt),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: muted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const Gap(2),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              agentName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                          if (hasAttention) ...[
                            const Gap(SolSpace.xs),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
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

    Widget groupTile(SnConversationGroup group, {double indent = 0}) {
      final isExpanded = isSearching || expanded.value.contains(group.id);
      final description = group.description.trim();
      final tile = ContextMenuWidget(
        menuProvider: (_) => conversationGroupMenu(
          archived: group.archived,
          onSelected: (action) => runGroupAction(action, group),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: SolSpace.md),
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

    Widget archivedTile() {
      final isExpanded =
          isSearching || expanded.value.contains(_archivedSectionKey);
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: SolSpace.md),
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

    List<SnPersonalityConversation> inGroup(String id) =>
        grouped[id] ?? const <SnPersonalityConversation>[];

    final listChildren = <Widget>[];

    // 1. Agents section: featured top row on mobile, compact list on desktop.
    if (visibleAgents.isNotEmpty) {
      if (compact) {
        listChildren.add(
          _SectionLabel(label: 'agents'.tr()),
        );
        for (final agent in visibleAgents) {
          final isSelected =
              agent.id == activeAgentId &&
              (activeConversationId == null ||
                  conversations.any(
                    (c) =>
                        c.id == activeConversationId &&
                        c.agentId == agent.id &&
                        c.isMain,
                  ));
          listChildren.add(
            _DesktopAgentRow(
              agent: agent,
              selected: isSelected,
              busy: busy && agent.id == activeAgentId,
              hasAttention: attentionAgentIds.contains(agent.id),
              onTap: busy ? null : () => onSelectAgent(agent.id),
            ),
          );
        }
        listChildren.add(const Gap(SolSpace.md));
      } else {
        listChildren.add(
          _MobileFeaturedAgentsStrip(
            agents: visibleAgents,
            activeAgentId: activeAgentId,
            busy: busy,
            attentionAgentIds: attentionAgentIds,
            onSelectAgent: onSelectAgent,
          ),
        );
        listChildren.add(const Gap(SolSpace.md));
      }
    }

    // 2. Conversations section header + inline New group action.
    listChildren.add(
      Padding(
        padding: const EdgeInsets.fromLTRB(
          SolSpace.md,
          SolSpace.xs,
          SolSpace.xs,
          SolSpace.xs,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'conversations'.tr(),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            if (!selecting)
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(
                    horizontal: SolSpace.sm,
                    vertical: SolSpace.xs,
                  ),
                  textStyle: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: createGroup,
                icon: const Icon(Symbols.create_new_folder_rounded, size: 16),
                label: Text('newGroup'.tr()),
              ),
          ],
        ),
      ),
    );

    if (error != null) {
      listChildren.add(
        Padding(
          padding: const EdgeInsets.all(SolSpace.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
              const Gap(SolSpace.sm),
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
      listChildren.add(
        const Padding(
          padding: EdgeInsets.all(SolSpace.xxl),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (visibleConversations.isEmpty &&
        (isSearching || groups.isEmpty)) {
      listChildren.add(
        Padding(
          padding: const EdgeInsets.all(SolSpace.xxl),
          child: Text(
            'noConversationsYet'.tr(),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    } else {
      for (final group in activeGroups) {
        final groupThreads = inGroup(group.id);
        if (isSearching && groupThreads.isEmpty) continue;
        listChildren.add(groupTile(group));
        if (isSearching || expanded.value.contains(group.id)) {
          for (final conversation in groupThreads) {
            listChildren.add(conversationRow(conversation, indent: 14));
          }
        }
      }
      if (activeGroups.isEmpty) {
        for (final conversation in ungrouped) {
          listChildren.add(conversationRow(conversation));
        }
      } else if (ungrouped.isNotEmpty) {
        listChildren.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.md,
              SolSpace.sm,
              SolSpace.md,
              SolSpace.xs,
            ),
            child: Text(
              'ungrouped'.tr(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.9),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
          ),
        );
        for (final conversation in ungrouped) {
          listChildren.add(conversationRow(conversation));
        }
      }
      if (archivedGroups.isNotEmpty) {
        final hasArchivedMatch =
            !isSearching ||
            archivedGroups.any((g) => inGroup(g.id).isNotEmpty);
        if (hasArchivedMatch) {
          listChildren.add(archivedTile());
          if (isSearching || expanded.value.contains(_archivedSectionKey)) {
            for (final group in archivedGroups) {
              final groupThreads = inGroup(group.id);
              if (isSearching && groupThreads.isEmpty) continue;
              listChildren.add(groupTile(group, indent: 14));
              if (isSearching || expanded.value.contains(group.id)) {
                for (final conversation in groupThreads) {
                  listChildren.add(conversationRow(conversation, indent: 28));
                }
              }
            }
          }
        }
      }
    }

    return Column(
      children: [
        if (selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.md,
              SolSpace.xs,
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
                      visualDensity: VisualDensity.compact,
                      tooltip: 'exitSelection'.tr(),
                      onPressed: () => selected.value = const <String>{},
                      icon: const Icon(Symbols.close),
                    ),
                    Expanded(
                      child: Text(
                        'selectedCount'.tr(
                          namedArgs: {'count': '${selected.value.length}'},
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'moveToGroupAction'.tr(),
                      onPressed: () => moveToGroup(selected.value.toList()),
                      icon: const Icon(Symbols.playlist_add),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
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
        Expanded(
          child: ScrollEdgeFade(
            builder: (context, scrollController) => ListView(
              controller: scrollController,
              padding: EdgeInsets.fromLTRB(
                compact ? SolSpace.sm : SolSpace.md,
                SolSpace.xs,
                compact ? SolSpace.sm : SolSpace.md,
                SolSpace.xxl,
              ),
              children: listChildren,
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.md,
        SolSpace.xs,
        SolSpace.md,
        SolSpace.xs,
      ),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _DesktopAgentRow extends StatelessWidget {
  const _DesktopAgentRow({
    required this.agent,
    required this.selected,
    required this.busy,
    required this.hasAttention,
    required this.onTap,
  });

  final SnPersonalityAgent agent;
  final bool selected;
  final bool busy;
  final bool hasAttention;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = agent.name.trim().isEmpty
        ? 'unnamedAgent'.tr()
        : agent.name.trim();
    final description = agent.description?.trim() ?? '';

    return Material(
      color: selected
          ? scheme.secondaryContainer.withValues(alpha: 0.65)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(SolRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.sm + SolSpace.xs,
            vertical: SolSpace.sm,
          ),
          child: Row(
            children: [
              AgentAvatar(
                size: 36,
                agentId: agent.id,
                busy: busy,
                showPresence: selected || busy,
                hasAttention: hasAttention,
                ringColor: scheme.surface,
              ),
              const Gap(SolSpace.sm + SolSpace.xxs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (description.isNotEmpty)
                      Text(
                        description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (hasAttention) ...[
                const Gap(SolSpace.xs),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Mobile top row of large circular agent avatars (Grok Bot iOS style).
///
/// Up to three agents sit evenly across the width; four or more scroll
/// horizontally so the top band stays compact above the conversations list.
class _MobileFeaturedAgentsStrip extends StatelessWidget {
  const _MobileFeaturedAgentsStrip({
    required this.agents,
    required this.activeAgentId,
    required this.busy,
    required this.attentionAgentIds,
    required this.onSelectAgent,
  });

  final List<SnPersonalityAgent> agents;
  final String? activeAgentId;
  final bool busy;
  final Set<String> attentionAgentIds;
  final ValueChanged<String> onSelectAgent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget buildTile(SnPersonalityAgent agent) {
      final name = agent.name.trim().isEmpty
          ? 'unnamedAgent'.tr()
          : agent.name.trim();
      final isActive = agent.id == activeAgentId;
      return InkWell(
        borderRadius: BorderRadius.circular(SolRadius.lg),
        onTap: busy ? null : () => onSelectAgent(agent.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.sm,
            vertical: SolSpace.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AgentAvatar(
                size: 58,
                agentId: agent.id,
                busy: busy && isActive,
                showPresence: isActive,
                hasAttention: attentionAgentIds.contains(agent.id),
                ringColor: scheme.surface,
              ),
              const Gap(SolSpace.sm),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (agents.length <= 3) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: SolSpace.xs),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final agent in agents) Expanded(child: buildTile(agent)),
          ],
        ),
      );
    }

    return SizedBox(
      height: 108,
      child: ScrollEdgeFade(
        axis: Axis.horizontal,
        builder: (context, controller) => ListView.separated(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: SolSpace.xs),
          itemCount: agents.length,
          separatorBuilder: (_, _) => const Gap(SolSpace.sm),
          itemBuilder: (_, index) =>
              SizedBox(width: 88, child: buildTile(agents[index])),
        ),
      ),
    );
  }
}

class _GroupChoice {
  const _GroupChoice(this.groupId);

  final String? groupId;
}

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

String _formatRelativeTime(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  final diff = now.difference(local);
  if (diff.inSeconds < 60) return 'justNow'.tr();
  if (diff.inMinutes < 60) {
    return 'minutesAgo'.tr(namedArgs: {'count': '${diff.inMinutes}'});
  }
  if (diff.inHours < 24) {
    return 'hoursAgo'.tr(namedArgs: {'count': '${diff.inHours}'});
  }
  if (diff.inDays < 7) {
    return 'daysAgo'.tr(namedArgs: {'count': '${diff.inDays}'});
  }
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '${local.year}-$m-$d';
}
