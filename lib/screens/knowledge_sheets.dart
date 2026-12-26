import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/knowledge_presentation.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/personality_service.dart';
import 'package:persynth/screens/ai_console_tabs.dart' show SnPersonalityModel;
import 'package:persynth/screens/knowledge_drive_picker.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/app_sheet.dart';
import 'package:persynth/widgets/knowledge_ui.dart';

/// Create a knowledge base or rename one. The embedding model is chosen once
/// at creation: every chunk in the base shares a single 1536-dimensional
/// vector space, so an edit shows the model as a locked field instead of
/// inviting a change the server would reject semantically.
class KnowledgeBaseEditorSheet extends HookConsumerWidget {
  const KnowledgeBaseEditorSheet({
    super.key,
    this.existing,
    this.embeddingModels = const [],
  });

  final SnKnowledgeBase? existing;
  final List<SnPersonalityModel> embeddingModels;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final name = useTextEditingController(text: existing?.name ?? '');
    final description = useTextEditingController(
      text: existing?.description ?? '',
    );
    final embedding = useState('');
    final isPublic = useState(existing?.isPublic ?? false);
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> submit() async {
      if (busy.value) return;
      final trimmed = name.text.trim();
      if (trimmed.isEmpty) {
        error.value = 'knowledgeNameRequired'.tr();
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        final api = ref.read(personalityApiProvider);
        final SnKnowledgeBase saved;
        if (existing == null) {
          saved = await api.createKnowledgeBase(
            name: trimmed,
            description: description.text,
            embeddingModel: embedding.value,
            isPublic: isPublic.value,
          );
        } else {
          saved = await api.updateKnowledgeBase(
            existing!.id,
            name: trimmed,
            description: description.text,
            isPublic: isPublic.value,
          );
        }
        if (context.mounted) Navigator.of(context).pop(saved);
      } catch (e) {
        if (context.mounted) {
          busy.value = false;
          error.value = personalityErrorMessage(e);
        }
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value ? null : submit,
          child: Text(
            existing == null ? 'knowledgeCreateAction'.tr() : 'save'.tr(),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.md,
        children: [
          TextField(
            controller: name,
            enabled: !busy.value,
            autofocus: existing == null,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: 'knowledgeBaseName'.tr()),
          ),
          TextField(
            controller: description,
            enabled: !busy.value,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(labelText: 'description'.tr()),
          ),
          if (existing == null) ...[
            DropdownButtonFormField<String>(
              initialValue: embedding.value,
              decoration: InputDecoration(labelText: 'embeddingModel'.tr()),
              items: [
                DropdownMenuItem(
                  value: '',
                  child: Text('embeddingModelServerDefault'.tr()),
                ),
                for (final model in embeddingModels)
                  DropdownMenuItem(
                    value: model.id,
                    child: Text(model.id, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: busy.value
                  ? null
                  : (value) => embedding.value = value ?? '',
            ),
            Text(
              embedding.value.isEmpty
                  ? 'embeddingModelServerDefaultHint'.tr()
                  : 'embeddingModelChosenHint'.tr(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ] else ...[
            InputDecorator(
              decoration: InputDecoration(
                labelText: 'embeddingModel'.tr(),
                helperText: 'embeddingModelFixed'.tr(),
                helperMaxLines: 2,
                enabled: false,
              ),
              child: Text(
                existing!.embeddingModel.isEmpty
                    ? 'embeddingModelServerDefault'.tr()
                    : existing!.embeddingModel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamily: PersynthFonts.mono,
                  fontSize: 12,
                ),
              ),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: isPublic.value,
            onChanged: busy.value ? null : (value) => isPublic.value = value,
            title: Text('publicKnowledgeBase'.tr()),
            subtitle: Text('publicKnowledgeBaseDescription'.tr()),
          ),
          if (error.value != null) KnowledgeFormError(error.value!),
        ],
      ),
    );
  }
}

/// Attach a file to a knowledge base: upload a local Markdown/text/image file
/// to Solar Drive first, or pick a file already there. Ingestion always runs
/// in the server worker after this sheet closes.
class AddKnowledgeSourceSheet extends HookConsumerWidget {
  const AddKnowledgeSourceSheet({super.key, required this.kbId});

  final String kbId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final title = useTextEditingController();
    final selected = useState<PersonalityDriveFile?>(null);
    final busy = useState(false);
    final progress = useState<double?>(null);
    final error = useState<String?>(null);

    Future<void> addSelected() async {
      final file = selected.value;
      if (file == null || busy.value) return;
      busy.value = true;
      progress.value = null;
      error.value = null;
      try {
        await ref
            .read(personalityApiProvider)
            .createKnowledgeSource(
              kbId,
              driveFileId: file.id,
              title: title.text.trim(),
            );
        ref.invalidate(knowledgeSourcesProvider(kbId));
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (context.mounted) {
          busy.value = false;
          error.value = personalityErrorMessage(e);
        }
      }
    }

    Future<void> pickAndUpload() async {
      if (busy.value) return;
      final picked = await FilePicker.pickFiles();
      if (picked.isEmpty) return;
      final file = picked.first;
      final path = file.path;
      if (path == null) {
        error.value = 'sourceFilePathUnavailable'.tr();
        return;
      }
      busy.value = true;
      progress.value = 0;
      error.value = null;
      try {
        final fileId = await ref
            .read(personalityCoreServiceProvider)
            .uploadAttachment(
              filePath: path,
              driveBaseUrl: ref.read(personalityDriveBaseUrlProvider),
              contentType: knowledgeContentTypeForExtension(file.extension),
              onProgress: (sent, total) {
                if (total > 0 && context.mounted) {
                  progress.value = sent / total;
                }
              },
            );
        await ref
            .read(personalityApiProvider)
            .createKnowledgeSource(
              kbId,
              driveFileId: fileId,
              title: title.text.trim().isEmpty ? file.name : title.text.trim(),
            );
        ref.invalidate(knowledgeSourcesProvider(kbId));
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (context.mounted) {
          error.value = personalityErrorMessage(e);
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
          progress.value = null;
        }
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value || selected.value == null ? null : addSelected,
          child: Text('addSource'.tr()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.md,
        children: [
          Text(
            'sourceAddDescription'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          if (busy.value) ...[
            LinearProgressIndicator(value: progress.value),
            if (progress.value != null)
              Text(
                'sourceUploading'.tr(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
          OutlinedButton.icon(
            onPressed: busy.value ? null : pickAndUpload,
            icon: const Icon(Symbols.cloud_upload_rounded, size: 18),
            label: Text('sourceFromDevice'.tr()),
          ),
          Text(
            'sourceFromDeviceDescription'.tr(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Gap(SolSpace.xs),
          Text('sourceFromDrive'.tr(), style: theme.textTheme.titleSmall),
          KnowledgeDriveFileBrowser(
            enabled: !busy.value,
            selectedId: selected.value?.id,
            onPick: (file) => selected.value = file,
          ),
          TextField(
            controller: title,
            enabled: !busy.value,
            decoration: InputDecoration(
              labelText: 'nameOptional'.tr(),
              helperText: 'sourceTitleHelper'.tr(),
            ),
          ),
          if (error.value != null) KnowledgeFormError(error.value!),
        ],
      ),
    );
  }
}

/// Sync a deployed VitePress site or a server-allowed local docs folder. The
/// server fetches/converts pages and queues changed sources; the sheet then
/// shows how many pages were discovered and staged.
class VitepressSyncSheet extends HookConsumerWidget {
  const VitepressSyncSheet({super.key, required this.kbId});

  final String kbId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final mode = useState('url');
    final url = useTextEditingController();
    final path = useTextEditingController();
    final siteUrl = useTextEditingController();
    final prefix = useTextEditingController();
    final limit = useTextEditingController(text: '200');
    final busy = useState(false);
    final error = useState<String?>(null);
    final report = useState<SnVitepressSyncReport?>(null);

    Future<void> sync() async {
      if (busy.value) return;
      error.value = null;
      final remote = mode.value == 'url';
      if (remote && url.text.trim().isEmpty) {
        error.value = 'vitepressUrlRequired'.tr();
        return;
      }
      if (!remote && path.text.trim().isEmpty) {
        error.value = 'vitepressPathRequired'.tr();
        return;
      }
      int? pageLimit;
      final limitText = limit.text.trim();
      if (limitText.isNotEmpty) {
        final parsed = int.tryParse(limitText);
        if (parsed == null || parsed <= 0) {
          error.value = 'vitepressLimitInvalid'.tr();
          return;
        }
        pageLimit = parsed;
      }
      busy.value = true;
      try {
        final result = await ref
            .read(personalityApiProvider)
            .syncKnowledgeBaseFromVitePress(
              kbId,
              url: remote ? url.text.trim() : '',
              path: remote ? '' : path.text.trim(),
              siteUrl: remote ? '' : siteUrl.text.trim(),
              pathPrefix: prefix.text.trim(),
              limit: pageLimit,
            );
        if (!context.mounted) return;
        report.value = result;
        ref.invalidate(knowledgeSourcesProvider(kbId));
      } catch (e) {
        if (context.mounted) {
          error.value = personalityErrorMessage(e);
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    if (report.value != null) {
      return SheetFormBody(
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(report.value),
            child: Text('done'.tr()),
          ),
        ],
        child: _VitepressReportView(report: report.value!),
      );
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value ? null : sync,
          child: Text('vitepressSyncAction'.tr()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.md,
        children: [
          Text(
            'vitepressDescription'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          Wrap(
            spacing: SolSpace.sm,
            runSpacing: SolSpace.xs,
            children: [
              ChoiceChip(
                label: Text('vitepressRemote'.tr()),
                selected: mode.value == 'url',
                onSelected: busy.value
                    ? null
                    : (selected) {
                        if (selected) mode.value = 'url';
                      },
              ),
              ChoiceChip(
                label: Text('vitepressLocal'.tr()),
                selected: mode.value == 'path',
                onSelected: busy.value
                    ? null
                    : (selected) {
                        if (selected) mode.value = 'path';
                      },
              ),
            ],
          ),
          if (mode.value == 'url') ...[
            TextField(
              controller: url,
              enabled: !busy.value,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'vitepressUrlLabel'.tr(),
                hintText: 'https://kb.solsynth.dev',
                helperText: 'vitepressUrlDescription'.tr(),
                helperMaxLines: 3,
              ),
            ),
          ] else ...[
            TextField(
              controller: path,
              enabled: !busy.value,
              decoration: InputDecoration(
                labelText: 'vitepressPathLabel'.tr(),
                hintText: '../Suki/docs',
                helperText: 'vitepressPathDescription'.tr(),
                helperMaxLines: 3,
              ),
            ),
            TextField(
              controller: siteUrl,
              enabled: !busy.value,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'vitepressPublicUrl'.tr(),
                hintText: 'https://kb.solsynth.dev',
                helperText: 'vitepressPublicUrlDescription'.tr(),
                helperMaxLines: 2,
              ),
            ),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: prefix,
                  enabled: !busy.value,
                  decoration: InputDecoration(
                    labelText: 'vitepressPrefix'.tr(),
                    hintText: '/en/',
                    helperText: 'vitepressPrefixDescription'.tr(),
                    helperMaxLines: 2,
                  ),
                ),
              ),
              const Gap(SolSpace.md),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: limit,
                  enabled: !busy.value,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'vitepressLimit'.tr(),
                    helperText: 'vitepressLimitDescription'.tr(),
                    helperMaxLines: 2,
                  ),
                ),
              ),
            ],
          ),
          if (busy.value)
            Row(
              children: [
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const Gap(SolSpace.sm),
                Expanded(
                  child: Text(
                    'vitepressSyncing'.tr(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          if (error.value != null) KnowledgeFormError(error.value!),
        ],
      ),
    );
  }
}

class _VitepressReportView extends StatelessWidget {
  const _VitepressReportView({required this.report});

  final SnVitepressSyncReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SolSpace.lg,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Symbols.check_circle_rounded, size: 22, color: scheme.primary),
            const Gap(SolSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    'vitepressReportTitle'.tr(),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'vitepressReportDescription'.tr(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        Wrap(
          spacing: SolSpace.xl,
          runSpacing: SolSpace.md,
          children: [
            _ReportMetric(
              label: 'vitepressDiscovered'.tr(),
              value: '${report.discovered}',
            ),
            _ReportMetric(
              label: 'vitepressCreated'.tr(),
              value: '${report.created}',
              accent: report.created > 0,
            ),
            _ReportMetric(
              label: 'vitepressUpdated'.tr(),
              value: '${report.updated}',
              accent: report.updated > 0,
            ),
            _ReportMetric(
              label: 'vitepressUnchanged'.tr(),
              value: '${report.unchanged}',
            ),
            _ReportMetric(
              label: 'vitepressFailedCount'.tr(),
              value: '${report.failed.length}',
              danger: report.failed.isNotEmpty,
            ),
          ],
        ),
        if (report.limitReached)
          KnowledgeFormError('vitepressLimitReached'.tr()),
        if (report.failed.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SolSpace.sm,
            children: [
              Text(
                'vitepressFailedPages'.tr(),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
              for (final failure in report.failed)
                Container(
                  padding: const EdgeInsets.all(SolSpace.md),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(SolRadius.sm),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        failure.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFamily: PersynthFonts.mono,
                          fontSize: 11,
                        ),
                      ),
                      Text(
                        failure.error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.error,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _ReportMetric extends StatelessWidget {
  const _ReportMetric({
    required this.label,
    required this.value,
    this.accent = false,
    this.danger = false,
  });

  final String label;
  final String value;
  final bool accent;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = danger
        ? scheme.error
        : accent
        ? scheme.primary
        : scheme.onSurface;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: theme.textTheme.titleLarge?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontFamily: PersynthFonts.mono,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
