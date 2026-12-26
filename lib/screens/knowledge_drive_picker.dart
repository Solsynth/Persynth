import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/knowledge_presentation.dart';
import 'package:persynth/personality/personality_service.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/app_sheet.dart';
import 'package:persynth/widgets/knowledge_ui.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart'
    show ScrollEdgeFade;

/// A searchable slice of the account's Solar Drive files. The ingestion
/// server decides which file types it can parse, so this browser offers every
/// regular file and explains why a pick may still be rejected.
class KnowledgeDriveFileBrowser extends HookConsumerWidget {
  const KnowledgeDriveFileBrowser({
    super.key,
    required this.onPick,
    this.selectedId,
    this.enabled = true,
  });

  final ValueChanged<PersonalityDriveFile> onPick;
  final String? selectedId;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final query = useState('');
    final asked = useState('');
    useEffect(() {
      final next = query.value.trim();
      if (next == asked.value) return null;
      final timer = Timer(
        const Duration(milliseconds: 300),
        () => asked.value = next,
      );
      return timer.cancel;
    }, [query.value]);

    final filesAsync = ref.watch(knowledgeDriveFilesProvider(asked.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          enabled: enabled,
          onChanged: (value) => query.value = value,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'sourceDriveSearch'.tr(),
            prefixIcon: const Icon(Symbols.search_rounded, size: 18),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: SolSpace.lg,
              vertical: SolSpace.md,
            ),
          ),
        ),
        const Gap(SolSpace.sm),
        SizedBox(
          height: 252,
          child: _buildList(context, ref, filesAsync, asked.value),
        ),
        const Gap(SolSpace.xs),
        Text(
          'sourceDriveFilterHint'.tr(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<PersonalityDriveFile>> filesAsync,
    String query,
  ) {
    if (filesAsync.isLoading && !filesAsync.hasValue) {
      return const KnowledgeLoading();
    }
    if (filesAsync.hasError && !filesAsync.hasValue) {
      return KnowledgeErrorState(
        error: filesAsync.error!,
        onRetry: () => ref.invalidate(knowledgeDriveFilesProvider(query)),
      );
    }
    final files = filesAsync.value ?? const <PersonalityDriveFile>[];
    if (files.isEmpty) {
      final theme = Theme.of(context);
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(SolSpace.lg),
          child: Text(
            query.isEmpty
                ? 'sourceDriveEmpty'.tr()
                : 'nothingMatches'.tr(namedArgs: {'query': query}),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    return ScrollEdgeFade(
      builder: (context, controller) => ListView.separated(
        controller: controller,
        itemCount: files.length,
        separatorBuilder: (_, _) => const Gap(SolSpace.xs),
        itemBuilder: (context, index) {
          final file = files[index];
          return _DriveFileRow(
            file: file,
            selected: file.id == selectedId,
            onTap: enabled ? () => onPick(file) : null,
          );
        },
      ),
    );
  }
}

class _DriveFileRow extends StatelessWidget {
  const _DriveFileRow({
    required this.file,
    required this.selected,
    required this.onTap,
  });

  final PersonalityDriveFile file;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurface;
    final muted = selected
        ? scheme.onPrimaryContainer.withValues(alpha: 0.72)
        : scheme.onSurfaceVariant;
    final size = file.byteSize;
    final meta = [
      file.mimeType,
      if (size != null && size > 0) formatKnowledgeBytes(size),
    ].where((part) => part.trim().isNotEmpty).join(' · ');
    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(SolRadius.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.md,
            vertical: SolSpace.sm,
          ),
          child: Row(
            children: [
              Icon(
                knowledgeDriveFileIcon(file.mimeType),
                size: 18,
                color: muted,
              ),
              const Gap(SolSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (meta.isNotEmpty)
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected)
                Icon(
                  Symbols.check_circle_rounded,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The compact picker used to replace a source version. Selecting a file and
/// pressing Use this file hands the Drive id back to the caller.
class KnowledgeDriveFilePickerSheet extends HookConsumerWidget {
  const KnowledgeDriveFilePickerSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = useState<PersonalityDriveFile?>(null);
    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: selected.value == null
              ? null
              : () => Navigator.of(context).pop(selected.value),
          child: Text('sourceUseFile'.tr()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'replaceSourceFileHint'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Gap(SolSpace.md),
          KnowledgeDriveFileBrowser(
            selectedId: selected.value?.id,
            onPick: (file) => selected.value = file,
          ),
        ],
      ),
    );
  }
}
