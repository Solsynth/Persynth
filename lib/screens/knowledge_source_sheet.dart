import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/knowledge_presentation.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/personality_service.dart';
import 'package:persynth/screens/knowledge_drive_picker.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/app_sheet.dart';
import 'package:persynth/widgets/knowledge_ui.dart';

/// The version history for one source, plus the action to add a new immutable
/// version from a different Solar Drive file. VitePress sources update through
/// Sync VitePress, not through individual replacements.
class KnowledgeSourceDetailSheet extends HookConsumerWidget {
  const KnowledgeSourceDetailSheet({
    super.key,
    required this.kbId,
    required this.source,
  });

  final String kbId;
  final SnKnowledgeSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detailAsync = ref.watch(
      knowledgeSourceDetailProvider((kbId, source.id)),
    );
    final busy = useState(false);
    final error = useState<String?>(null);
    final detail = detailAsync.value;
    final current = detail?.source ?? source;
    final versions = [...?detail?.versions]
      ..sort((a, b) => b.version.compareTo(a.version));

    Future<void> replace() async {
      if (busy.value) return;
      final file = await showAppSheet<PersonalityDriveFile>(
        context,
        title: 'replaceSourceFile'.tr(),
        heightFactor: 0.82,
        scrollable: false,
        builder: (_) => const KnowledgeDriveFilePickerSheet(),
      );
      if (file == null || !context.mounted) return;
      busy.value = true;
      error.value = null;
      try {
        await ref
            .read(personalityApiProvider)
            .createKnowledgeSourceVersion(
              kbId,
              source.id,
              driveFileId: file.id,
              title: file.displayName,
            );
        ref.invalidate(knowledgeSourceDetailProvider((kbId, source.id)));
        ref.invalidate(knowledgeSourcesProvider(kbId));
        if (context.mounted) showSnackBar('sourceVersionQueued'.tr());
      } catch (e) {
        if (context.mounted) error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return SheetScaffold(
      titleText: 'sourceDetails'.tr(),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.68,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.page,
                0,
                SolSpace.page,
                SolSpace.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: SolSpace.sm,
                children: [
                  Text(
                    current.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      KnowledgeIngestBadge(current.status),
                      KnowledgeMetaChip(
                        knowledgeSourceTypeLabel(current.sourceType),
                      ),
                      KnowledgeMetaChip(knowledgeOriginLabel(current.origin)),
                      KnowledgeMetaChip('v${current.version}', mono: true),
                    ],
                  ),
                  if (current.sourceUrl.isNotEmpty)
                    SelectableText(
                      current.sourceUrl,
                      maxLines: 2,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFamily: PersynthFonts.mono,
                        fontSize: 11,
                      ),
                    ),
                  if (current.error.trim().isNotEmpty)
                    KnowledgeFormError(current.error),
                  if (error.value != null) KnowledgeFormError(error.value!),
                ],
              ),
            ),
            Expanded(
              child: ScrollEdgeFade(
                builder: (context, controller) => ListView(
                  controller: controller,
                  padding: const EdgeInsets.fromLTRB(
                    SolSpace.page,
                    SolSpace.xs,
                    SolSpace.page,
                    SolSpace.page,
                  ),
                  children: [
                    KnowledgeSectionHeading('sourceVersions'.tr()),
                    if (detailAsync.isLoading && detail == null)
                      const KnowledgeLoading()
                    else if (detailAsync.hasError && detail == null)
                      KnowledgeErrorState(
                        error: detailAsync.error!,
                        onRetry: () => ref.invalidate(
                          knowledgeSourceDetailProvider((kbId, source.id)),
                        ),
                      )
                    else if (versions.isEmpty)
                      Text(
                        'sourceNoVersions'.tr(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      Column(
                        spacing: SolSpace.sm,
                        children: [
                          for (final version in versions)
                            _VersionCard(
                              version: version,
                              currentVersionId: current.currentVersionId,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.page,
                SolSpace.xs,
                SolSpace.page,
                SolSpace.page,
              ),
              child: current.isVitePress
                  ? Text(
                      'vitepressSourceUpdates'.tr(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton.icon(
                          onPressed: busy.value ? null : replace,
                          icon: const Icon(
                            Symbols.upload_file_rounded,
                            size: 18,
                          ),
                          label: Text('replaceSourceFile'.tr()),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.version, required this.currentVersionId});

  final SnKnowledgeSourceVersion version;
  final String? currentVersionId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isCurrent =
        currentVersionId != null && currentVersionId == version.id;
    final hash = version.contentHash;
    final shortHash = hash.length > 12 ? hash.substring(0, 12) : hash;
    final fileMeta = [
      version.fileName,
      if (version.size > 0) formatKnowledgeBytes(version.size),
    ].where((part) => part.trim().isNotEmpty).join(' · ');
    return Container(
      padding: const EdgeInsets.all(SolSpace.md),
      decoration: BoxDecoration(
        color: isCurrent ? scheme.surfaceContainer : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SolSpace.xs,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              KnowledgeMetaChip('v${version.version}', mono: true),
              KnowledgeIngestBadge(version.status),
              if (isCurrent) KnowledgeMetaChip('sourceCurrentVersion'.tr()),
            ],
          ),
          if (fileMeta.isNotEmpty)
            Text(fileMeta, style: theme.textTheme.bodySmall),
          if (version.error.trim().isNotEmpty)
            Text(
              version.error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.error,
                height: 1.35,
              ),
            ),
          if (shortHash.isNotEmpty)
            Text(
              'sha256 $shortHash',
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
