import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';

/// One agent's durable user memories. The server injects them into later runs,
/// so the sheet lets the reader search, add, forget a single fact, or reset
/// everything the agent learned about them.
class AgentMemoriesSheet extends HookConsumerWidget {
  const AgentMemoriesSheet({
    super.key,
    required this.agentId,
    required this.agentName,
  });

  final String agentId;
  final String agentName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final searchText = useState('');
    final query = useState('');
    useEffect(() {
      final next = searchText.value.trim();
      if (next == query.value) return null;
      final timer = Timer(const Duration(milliseconds: 300), () {
        query.value = next;
      });
      return timer.cancel;
    }, [searchText.value]);

    final memoriesAsync = ref.watch(
      agentMemoriesProvider(
        SnMemoriesQuery(agentId: agentId, query: query.value),
      ),
    );

    Future<void> addMemory() async {
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => _AddMemoryDialog(agentId: agentId),
      );
      if (saved == true) ref.invalidate(agentMemoriesProvider);
    }

    Future<void> resetAll() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            'memoryResetConfirmation'.tr(
              namedArgs: {'name': agentName.isEmpty ? agentId : agentName},
            ),
          ),
          content: Text('memoryResetDescription'.tr()),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('cancel'.tr()),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('memoryResetAll'.tr()),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await ref.read(personalityApiProvider).resetAgentMemories(agentId);
        ref.invalidate(agentMemoriesProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('settingsSaved'.tr())));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      }
    }

    Future<void> forget(SnAgentMemory memory) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('memoryDeleteConfirmation'.tr()),
          content: Text('memoryDeleteDescription'.tr()),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('cancel'.tr()),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('delete'.tr()),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await ref
            .read(personalityApiProvider)
            .deleteAgentMemory(agentId: agentId, memoryId: memory.id);
        ref.invalidate(agentMemoriesProvider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      }
    }

    return SheetScaffold(
      titleText: 'memoriesOf'.tr(
        namedArgs: {'name': agentName.isEmpty ? agentId : agentName},
      ),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.66,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.page,
                SolSpace.sm,
                SolSpace.page,
                SolSpace.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      onChanged: (value) => searchText.value = value,
                      decoration: InputDecoration(
                        hintText: 'memorySearch'.tr(),
                        prefixIcon: const Icon(
                          Symbols.search_rounded,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                  const Gap(SolSpace.sm),
                  FilledButton.tonalIcon(
                    onPressed: addMemory,
                    icon: const Icon(Symbols.add_rounded, size: 18),
                    label: Text('memoryAdd'.tr()),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.page,
                0,
                SolSpace.page,
                SolSpace.xs,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'memoriesDescription'.tr(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: memoriesAsync.hasValue ? resetAll : null,
                      child: Text('memoryResetAll'.tr()),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: memoriesAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(SolSpace.xxl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          personalityErrorMessage(error),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.error,
                          ),
                        ),
                        const Gap(SolSpace.sm),
                        TextButton(
                          onPressed: () =>
                              ref.invalidate(agentMemoriesProvider),
                          child: Text('retry'.tr()),
                        ),
                      ],
                    ),
                  ),
                ),
                data: (list) {
                  if (list.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(SolSpace.xxl),
                        child: Text(
                          'memoryNone'.tr(),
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
                      SolSpace.xs,
                      SolSpace.page,
                      SolSpace.xxl,
                    ),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Gap(SolSpace.sm),
                    itemBuilder: (context, index) {
                      final memory = list[index];
                      return _MemoryCard(
                        memory: memory,
                        onDelete: () => forget(memory),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({required this.memory, required this.onDelete});

  final SnAgentMemory memory;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      padding: const EdgeInsets.fromLTRB(
        SolSpace.md,
        SolSpace.sm,
        SolSpace.xs,
        SolSpace.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SolSpace.xs,
              children: [
                Text(memory.content, style: theme.textTheme.bodyMedium),
                Wrap(
                  spacing: SolSpace.xs,
                  runSpacing: SolSpace.xs,
                  children: [
                    if (memory.category.isNotEmpty)
                      _MemoryBadge(label: memory.category),
                    if (memory.key.isNotEmpty) _MemoryBadge(label: memory.key),
                    if (memory.pinned)
                      _MemoryBadge(label: 'memoryPinned'.tr(), highlight: true),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'delete'.tr(),
            onPressed: onDelete,
            icon: const Icon(Symbols.delete_outline_rounded, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _MemoryBadge extends StatelessWidget {
  const _MemoryBadge({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: SolSpace.sm,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: highlight
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(SolRadius.sm),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: highlight
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _AddMemoryDialog extends HookConsumerWidget {
  const _AddMemoryDialog({required this.agentId});

  final String agentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final category = useTextEditingController();
    final key = useTextEditingController();
    final content = useTextEditingController();
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> save() async {
      if (busy.value) return;
      final categoryText = category.text.trim();
      final keyText = key.text.trim();
      final contentText = content.text.trim();
      if (categoryText.isEmpty || keyText.isEmpty || contentText.isEmpty) {
        error.value = 'memoryRequired'.tr();
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        await ref
            .read(personalityApiProvider)
            .saveAgentMemory(
              agentId: agentId,
              category: categoryText,
              key: keyText,
              content: contentText,
            );
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return AlertDialog(
      title: Text('memoryAdd'.tr()),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SolSpace.md,
            children: [
              TextField(
                controller: category,
                enabled: !busy.value,
                decoration: InputDecoration(labelText: 'memoryCategory'.tr()),
              ),
              TextField(
                controller: key,
                enabled: !busy.value,
                decoration: InputDecoration(labelText: 'memoryKey'.tr()),
              ),
              TextField(
                controller: content,
                enabled: !busy.value,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(labelText: 'memoryContent'.tr()),
              ),
              if (error.value != null)
                Text(
                  error.value!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value ? null : save,
          child: Text('save'.tr()),
        ),
      ],
    );
  }
}
