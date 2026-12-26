import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/knowledge_presentation.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/screens/ai_console_tabs.dart'
    show SnPersonalityModel, personalityModelsProvider;
import 'package:persynth/screens/knowledge_sheets.dart';
import 'package:persynth/screens/knowledge_source_sheet.dart';
import 'package:persynth/screens/knowledge_sync_sheet.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/app_sheet.dart';
import 'package:persynth/widgets/knowledge_ui.dart';

/// Settings → Knowledge: the account's knowledge bases, the sources inside
/// them, and a live search desk for checking what the index actually answers.
class KnowledgeTab extends HookConsumerWidget {
  const KnowledgeTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedId = useState<String?>(null);
    final basesAsync = ref.watch(knowledgeBasesProvider);
    final bases = basesAsync.value ?? const <SnKnowledgeBase>[];
    SnKnowledgeBase? selected;
    final selectedKey = selectedId.value;
    if (selectedKey != null) {
      for (final base in bases) {
        if (base.id == selectedKey) {
          selected = base;
          break;
        }
      }
    }
    if (selected != null) {
      return _KnowledgeBaseDetail(
        key: ValueKey(selected.id),
        kb: selected,
        onBack: () => selectedId.value = null,
        onDeleted: () => selectedId.value = null,
      );
    }

    final embeddingModels = _embeddingModels(
      ref.watch(personalityModelsProvider).value ?? const [],
    );

    Future<void> createBase() async {
      final created = await showAppSheet<SnKnowledgeBase>(
        context,
        title: 'newKnowledgeBase'.tr(),
        heightFactor: 0.82,
        scrollable: false,
        builder: (_) =>
            KnowledgeBaseEditorSheet(embeddingModels: embeddingModels),
      );
      if (created == null || !context.mounted) return;
      ref.invalidate(knowledgeBasesProvider);
      selectedId.value = created.id;
    }

    Widget body;
    if (basesAsync.hasValue) {
      final list = basesAsync.value!;
      body = list.isEmpty
          ? KnowledgeEmptyState(
              icon: Symbols.auto_stories_rounded,
              title: 'knowledgeEmptyTitle'.tr(),
              description: 'knowledgeEmptyDescription'.tr(),
            )
          : Column(
              spacing: SolSpace.md,
              children: [
                for (final base in list)
                  _KnowledgeBaseCard(
                    kb: base,
                    onOpen: () => selectedId.value = base.id,
                  ),
              ],
            );
    } else if (basesAsync.hasError) {
      body = KnowledgeErrorState(
        error: basesAsync.error!,
        onRetry: () => ref.invalidate(knowledgeBasesProvider),
      );
    } else {
      body = const KnowledgeLoading();
    }

    if (selectedKey != null && basesAsync.isLoading && !basesAsync.hasValue) {
      return const KnowledgeLoading();
    }

    return ScrollEdgeFade(
      builder: (context, controller) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.all(SolSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: KnowledgeSectionHeading('knowledgeBases'.tr())),
                FilledButton.tonalIcon(
                  onPressed: createBase,
                  icon: const Icon(Symbols.add_rounded, size: 18),
                  label: Text('newKnowledgeBase'.tr()),
                ),
              ],
            ),
            Text(
              'knowledgeBasesDescription'.tr(),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const Gap(SolSpace.lg),
            body,
          ],
        ),
      ),
    );
  }
}

List<SnPersonalityModel> _embeddingModels(Iterable<SnPersonalityModel> models) {
  final seen = <String>{};
  final out = <SnPersonalityModel>[];
  for (final model in models) {
    if ((model.type ?? '').toLowerCase() != 'embedding') continue;
    if (model.id.trim().isEmpty || !seen.add(model.id)) continue;
    out.add(model);
  }
  out.sort((a, b) {
    final provider = a.provider.compareTo(b.provider);
    return provider != 0 ? provider : a.id.compareTo(b.id);
  });
  return out;
}

class _KnowledgeBaseCard extends StatelessWidget {
  const _KnowledgeBaseCard({required this.kb, required this.onOpen});

  final SnKnowledgeBase kb;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final modelLabel = kb.embeddingModel.trim().isEmpty
        ? 'embeddingModelServerDefault'.tr()
        : kb.embeddingModel.trim();
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(SolRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(SolSpace.card),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(SolRadius.md),
                ),
                child: Icon(
                  Symbols.auto_stories_rounded,
                  size: 22,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const Gap(SolSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kb.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (kb.description.trim().isNotEmpty) ...[
                      const Gap(2),
                      Text(
                        kb.description.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const Gap(SolSpace.sm),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'embeddingModel'.tr(),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        KnowledgeMetaChip(modelLabel, mono: true),
                        if (kb.isPublic)
                          KnowledgeMetaChip(
                            'publicKnowledgeBaseBadge'.tr(),
                            emphasis: true,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Gap(SolSpace.sm),
              Padding(
                padding: const EdgeInsets.only(top: SolSpace.sm),
                child: Icon(
                  Symbols.chevron_right_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KnowledgeBaseDetail extends HookConsumerWidget {
  const _KnowledgeBaseDetail({
    super.key,
    required this.kb,
    required this.onBack,
    required this.onDeleted,
  });

  final SnKnowledgeBase kb;
  final VoidCallback onBack;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sourcesAsync = ref.watch(knowledgeSourcesProvider(kb.id));
    // Search state lives above ScrollEdgeFade: when results make the page
    // scrollable, the shared fade wraps its child in a ShaderMask and would
    // remount state stored beneath it.
    final searchController = useTextEditingController();
    final searchBusy = useState(false);
    final searchError = useState<String?>(null);
    final searchResult = useState<SnKnowledgeSearchResponse?>(null);
    final submittedSearch = useState('');

    Future<void> runSearch() async {
      final query = searchController.text.trim();
      if (query.isEmpty || searchBusy.value) return;
      searchBusy.value = true;
      searchError.value = null;
      try {
        final response = await ref
            .read(personalityApiProvider)
            .searchKnowledgeBase(kb.id, query: query, limit: 8);
        if (!context.mounted) return;
        submittedSearch.value = query;
        searchResult.value = response;
      } catch (e) {
        if (context.mounted) {
          searchResult.value = null;
          searchError.value = personalityErrorMessage(e);
        }
      } finally {
        if (context.mounted) searchBusy.value = false;
      }
    }

    Future<void> editBase() async {
      final updated = await showAppSheet<SnKnowledgeBase>(
        context,
        title: 'editKnowledgeBase'.tr(),
        heightFactor: 0.76,
        scrollable: false,
        builder: (_) => KnowledgeBaseEditorSheet(existing: kb),
      );
      if (updated == null || !context.mounted) return;
      ref.invalidate(knowledgeBasesProvider);
    }

    Future<void> deleteBase() async {
      final confirmed = await showConfirmSheet(
        context,
        title: 'deleteKnowledgeBaseConfirmation'.tr(
          namedArgs: {'name': kb.name},
        ),
        message: 'deleteKnowledgeBaseDescription'.tr(),
        confirmLabel: 'delete'.tr(),
        isDanger: true,
      );
      if (!confirmed || !context.mounted) return;
      try {
        await ref.read(personalityApiProvider).deleteKnowledgeBase(kb.id);
        if (!context.mounted) return;
        onDeleted();
        ref.invalidate(knowledgeBasesProvider);
        showSnackBar('knowledgeBaseDeleted'.tr());
      } catch (e) {
        if (context.mounted) showSnackBar(personalityErrorMessage(e));
      }
    }

    Future<void> addSource() async {
      final added = await showAppSheet<bool>(
        context,
        title: 'addSource'.tr(),
        heightFactor: 0.88,
        scrollable: false,
        builder: (_) => AddKnowledgeSourceSheet(kbId: kb.id),
      );
      if (!context.mounted) return;
      ref.invalidate(knowledgeSourcesProvider(kb.id));
      if (added == true) showSnackBar('sourceQueued'.tr());
    }

    Future<void> syncVitepress() async {
      await showAppSheet<SnVitepressSyncReport>(
        context,
        title: 'syncVitepress'.tr(),
        heightFactor: 0.9,
        scrollable: false,
        builder: (_) => VitepressSyncSheet(kbId: kb.id),
      );
      if (context.mounted) ref.invalidate(knowledgeSourcesProvider(kb.id));
    }

    Future<void> openSource(SnKnowledgeSource source) async {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => KnowledgeSourceDetailSheet(kbId: kb.id, source: source),
      );
      if (context.mounted) ref.invalidate(knowledgeSourcesProvider(kb.id));
    }

    Future<void> deleteSource(SnKnowledgeSource source) async {
      final confirmed = await showConfirmSheet(
        context,
        title: 'deleteSourceConfirmation'.tr(
          namedArgs: {'title': source.title},
        ),
        message: 'deleteSourceDescription'.tr(),
        confirmLabel: 'delete'.tr(),
        isDanger: true,
      );
      if (!confirmed || !context.mounted) return;
      try {
        await ref
            .read(personalityApiProvider)
            .deleteKnowledgeSource(kb.id, source.id);
        if (!context.mounted) return;
        ref.invalidate(knowledgeSourcesProvider(kb.id));
        showSnackBar('sourceDeleted'.tr());
      } catch (e) {
        if (context.mounted) showSnackBar(personalityErrorMessage(e));
      }
    }

    Widget sourcesBody;
    if (sourcesAsync.hasValue) {
      final sources = sourcesAsync.value!;
      if (sources.isEmpty) {
        sourcesBody = KnowledgeEmptyState(
          icon: Symbols.description_rounded,
          title: 'knowledgeSourcesEmptyTitle'.tr(),
          description: 'knowledgeSourcesEmptyDescription'.tr(),
          compact: true,
        );
      } else {
        final indexing = sources.any((source) => source.isActiveIngest);
        sourcesBody = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (indexing)
              Padding(
                padding: const EdgeInsets.only(bottom: SolSpace.sm),
                child: Text(
                  'knowledgeSourcesIndexingHint'.tr(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            Column(
              spacing: SolSpace.sm,
              children: [
                for (final source in sources)
                  _SourceCard(
                    source: source,
                    onOpen: () => openSource(source),
                    onDelete: () => deleteSource(source),
                  ),
              ],
            ),
          ],
        );
      }
    } else if (sourcesAsync.hasError) {
      sourcesBody = KnowledgeErrorState(
        error: sourcesAsync.error!,
        onRetry: () => ref.invalidate(knowledgeSourcesProvider(kb.id)),
      );
    } else {
      sourcesBody = const KnowledgeLoading();
    }

    return ScrollEdgeFade(
      builder: (context, controller) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.all(SolSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  tooltip: 'back'.tr(),
                  onPressed: onBack,
                  icon: const Icon(Symbols.arrow_back_rounded),
                ),
                const Gap(4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        kb.name,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (kb.description.trim().isNotEmpty)
                        Text(
                          kb.description.trim(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'editKnowledgeBase'.tr(),
                  onPressed: editBase,
                  icon: const Icon(Symbols.edit_rounded, size: 20),
                ),
                IconButton(
                  tooltip: 'delete'.tr(),
                  onPressed: deleteBase,
                  icon: const Icon(Symbols.delete_outline_rounded, size: 20),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 52, top: SolSpace.xs),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    'embeddingModel'.tr(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  KnowledgeMetaChip(
                    kb.embeddingModel.trim().isEmpty
                        ? 'embeddingModelServerDefault'.tr()
                        : kb.embeddingModel.trim(),
                    mono: true,
                  ),
                  if (kb.isPublic)
                    KnowledgeMetaChip(
                      'publicKnowledgeBaseBadge'.tr(),
                      emphasis: true,
                    ),
                ],
              ),
            ),
            const Gap(SolSpace.lg),
            KnowledgeSearchCard(
              controller: searchController,
              busy: searchBusy.value,
              error: searchError.value,
              result: searchResult.value,
              submittedQuery: submittedSearch.value,
              onSearch: runSearch,
            ),
            const Gap(SolSpace.lg),
            _KnowledgeSyncCard(kb: kb),
            const Gap(SolSpace.xxl),
            Row(
              children: [
                Expanded(
                  child: KnowledgeSectionHeading('knowledgeSources'.tr()),
                ),
                IconButton(
                  tooltip: 'refresh'.tr(),
                  onPressed: () =>
                      ref.invalidate(knowledgeSourcesProvider(kb.id)),
                  icon: const Icon(Symbols.refresh_rounded, size: 20),
                ),
              ],
            ),
            const Gap(SolSpace.xs),
            Wrap(
              spacing: SolSpace.sm,
              runSpacing: SolSpace.xs,
              children: [
                FilledButton.tonalIcon(
                  onPressed: addSource,
                  icon: const Icon(Symbols.add_rounded, size: 18),
                  label: Text('addSource'.tr()),
                ),
                OutlinedButton.icon(
                  onPressed: syncVitepress,
                  icon: const Icon(Symbols.cloud_sync_rounded, size: 18),
                  label: Text('syncVitepress'.tr()),
                ),
              ],
            ),
            const Gap(SolSpace.md),
            sourcesBody,
          ],
        ),
      ),
    );
  }
}

/// The search desk: one query across the active source versions, with the
/// heading trail and source title kept in every hit so a result can be
/// checked without guessing where the model found it.
class _KnowledgeSyncCard extends ConsumerWidget {
  const _KnowledgeSyncCard({required this.kb});

  final SnKnowledgeBase kb;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final config = kb.syncConfig;

    Future<void> edit() async {
      await showAppSheet<SnKnowledgeBase>(
        context,
        title: 'scheduleSyncSheetTitle'.tr(),
        heightFactor: 0.9,
        scrollable: false,
        builder: (_) => KnowledgeSyncScheduleSheet(kbId: kb.id, existing: kb),
      );
      if (context.mounted) ref.invalidate(knowledgeBasesProvider);
    }

    Future<void> remove() async {
      final confirmed = await showConfirmSheet(
        context,
        title: 'deleteSyncScheduleConfirmation'.tr(),
        message: 'deleteSyncScheduleDescription'.tr(),
        confirmLabel: 'delete'.tr(),
        isDanger: true,
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await ref.read(personalityApiProvider).deleteKnowledgeSyncConfig(kb.id);
        ref.invalidate(knowledgeBasesProvider);
        if (context.mounted) showSnackBar('syncScheduleRemoved'.tr());
      } catch (e) {
        if (context.mounted) showSnackBar(personalityErrorMessage(e));
      }
    }

    Future<void> toggle(bool value) async {
      final current = config;
      if (current == null) return;
      try {
        await ref
            .read(personalityApiProvider)
            .saveKnowledgeSyncConfig(kb.id, current.copyWith(enabled: value));
        ref.invalidate(knowledgeBasesProvider);
      } catch (e) {
        if (context.mounted) showSnackBar(personalityErrorMessage(e));
      }
    }

    final minutes = ((config?.intervalSeconds ?? 3600) / 60).round();
    final frequency = minutes >= 60 && minutes % 60 == 0
        ? 'syncEveryHours'.tr(namedArgs: {'count': '${minutes ~/ 60}'})
        : 'syncEveryMinutes'.tr(namedArgs: {'count': '$minutes'});

    return Container(
      padding: const EdgeInsets.all(SolSpace.card),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(SolRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Symbols.cloud_sync_rounded, size: 18, color: scheme.primary),
              const Gap(SolSpace.sm),
              Expanded(
                child: Text(
                  'scheduledSync'.tr(),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (config != null)
                Switch(
                  value: config.enabled,
                  onChanged: (value) => toggle(value),
                ),
            ],
          ),
          if (config == null) ...[
            const Gap(SolSpace.xs),
            Text(
              'scheduledSyncEmpty'.tr(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const Gap(SolSpace.md),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: edit,
                icon: const Icon(Symbols.schedule_rounded, size: 18),
                label: Text('setSyncSchedule'.tr()),
              ),
            ),
          ] else ...[
            const Gap(SolSpace.sm),
            Text(
              config.sourceLabel,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFamily: PersynthFonts.mono,
                fontSize: 11,
              ),
            ),
            const Gap(SolSpace.sm),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                KnowledgeMetaChip(
                  config.enabled ? 'syncActive'.tr() : 'syncPaused'.tr(),
                  emphasis: config.enabled,
                ),
                KnowledgeMetaChip(
                  config.isLocal
                      ? 'vitepressLocal'.tr()
                      : 'vitepressRemote'.tr(),
                ),
                KnowledgeMetaChip(frequency),
              ],
            ),
            const Gap(SolSpace.md),
            Wrap(
              spacing: SolSpace.xl,
              runSpacing: SolSpace.sm,
              children: [
                _SyncStat(
                  label: 'syncNextRun'.tr(),
                  value: kb.nextSyncAt == null
                      ? 'syncNotScheduled'.tr()
                      : _formatSyncTime(kb.nextSyncAt!),
                ),
                _SyncStat(
                  label: 'syncLastRun'.tr(),
                  value: kb.lastSyncedAt == null
                      ? 'syncNever'.tr()
                      : _formatSyncTime(kb.lastSyncedAt!),
                ),
              ],
            ),
            if (kb.lastSyncError.trim().isNotEmpty) ...[
              const Gap(SolSpace.sm),
              KnowledgeFormError(kb.lastSyncError.trim()),
            ],
            const Gap(SolSpace.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: edit,
                  icon: const Icon(Symbols.edit_rounded, size: 16),
                  label: Text('editSyncSchedule'.tr()),
                ),
                TextButton.icon(
                  onPressed: remove,
                  icon: const Icon(Symbols.delete_outline_rounded, size: 16),
                  label: Text('removeSyncSchedule'.tr()),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _formatSyncTime(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}

class _SyncStat extends StatelessWidget {
  const _SyncStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const Gap(2),
        Text(
          value,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class KnowledgeSearchCard extends StatelessWidget {
  const KnowledgeSearchCard({
    super.key,
    required this.controller,
    required this.busy,
    required this.error,
    required this.result,
    required this.submittedQuery,
    required this.onSearch,
  });

  final TextEditingController controller;
  final bool busy;
  final String? error;
  final SnKnowledgeSearchResponse? result;
  final String submittedQuery;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final response = result;
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Symbols.search_rounded, size: 20, color: scheme.primary),
                const Gap(SolSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        'knowledgeSearch'.tr(),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.primary,
                        ),
                      ),
                      Text(
                        'knowledgeSearchHint'.tr(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Gap(SolSpace.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    enabled: !busy,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => onSearch(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'knowledgeSearchPlaceholder'.tr(),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: SolSpace.lg,
                        vertical: SolSpace.md,
                      ),
                    ),
                  ),
                ),
                const Gap(SolSpace.sm),
                FilledButton(
                  onPressed: busy ? null : onSearch,
                  child: busy
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text('knowledgeSearchAction'.tr()),
                ),
              ],
            ),
            if (error != null) ...[
              const Gap(SolSpace.md),
              KnowledgeFormError(error!),
            ],
            if (response != null) ...[
              const Gap(SolSpace.md),
              if (response.results.isEmpty)
                Text(
                  'knowledgeSearchNoResults'.tr(
                    namedArgs: {'query': submittedQuery},
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else ...[
                Text(
                  'knowledgeSearchHits'.tr(
                    namedArgs: {'count': '${response.results.length}'},
                  ),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (!response.vectorSearch ||
                    response.warning.trim().isNotEmpty) ...[
                  const Gap(SolSpace.sm),
                  Container(
                    padding: const EdgeInsets.all(SolSpace.md),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(SolRadius.sm),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          'knowledgeSearchVectorDegraded'.tr(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSecondaryContainer,
                            height: 1.35,
                          ),
                        ),
                        if (response.warning.trim().isNotEmpty)
                          Text(
                            response.warning.trim(),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSecondaryContainer,
                              fontFamily: PersynthFonts.mono,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const Gap(SolSpace.sm),
                Column(
                  spacing: SolSpace.sm,
                  children: [
                    for (final hit in response.results)
                      _SearchHitCard(hit: hit),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _SearchHitCard extends StatelessWidget {
  const _SearchHitCard({required this.hit});

  final SnKnowledgeSearchResult hit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final displayUrl = knowledgeDisplayUrl(hit.sourceUrl);
    return Container(
      padding: const EdgeInsets.all(SolSpace.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SolSpace.xs,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  hit.sourceTitle.isEmpty ? hit.sourceId : hit.sourceTitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (hit.modality.isNotEmpty ||
                  hit.hasImage ||
                  hit.pageOrTimestamp.isNotEmpty) ...[
                const Gap(SolSpace.sm),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (hit.modality.isNotEmpty)
                      KnowledgeMetaChip(hit.modality),
                    if (hit.hasImage) KnowledgeMetaChip('sourceTypeImage'.tr()),
                    if (hit.pageOrTimestamp.isNotEmpty)
                      KnowledgeMetaChip(hit.pageOrTimestamp, mono: true),
                  ],
                ),
              ],
            ],
          ),
          if (hit.headingPath.trim().isNotEmpty)
            Text(
              hit.headingPath.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFamily: PersynthFonts.mono,
                fontSize: 11,
              ),
            ),
          Text(
            hit.excerpt,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
          ),
          if (displayUrl.isNotEmpty)
            Text(
              displayUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFamily: PersynthFonts.mono,
                fontSize: 11,
              ),
            ),
        ],
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.source,
    required this.onOpen,
    required this.onDelete,
  });

  final SnKnowledgeSource source;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final displayUrl = knowledgeDisplayUrl(source.sourceUrl);
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(SolRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            SolSpace.md,
            SolSpace.md,
            SolSpace.xs,
            SolSpace.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(
                      source.title.isEmpty ? source.id : source.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        KnowledgeIngestBadge(source.status),
                        KnowledgeMetaChip(
                          knowledgeSourceTypeLabel(source.sourceType),
                        ),
                        KnowledgeMetaChip(knowledgeOriginLabel(source.origin)),
                        KnowledgeMetaChip('v${source.version}', mono: true),
                      ],
                    ),
                    if (source.error.trim().isNotEmpty)
                      Text(
                        source.error.trim(),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.error,
                          height: 1.35,
                        ),
                      ),
                    if (displayUrl.isNotEmpty)
                      Text(
                        displayUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFamily: PersynthFonts.mono,
                          fontSize: 11,
                        ),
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
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Icon(
                  Symbols.chevron_right_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
