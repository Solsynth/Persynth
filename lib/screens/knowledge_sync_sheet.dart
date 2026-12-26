import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/app_sheet.dart';
import 'package:persynth/widgets/knowledge_ui.dart';

/// Saves the stored VitePress sync binding on a knowledge base. The background
/// worker picks up enabled bindings; the form only edits the schedule.
class KnowledgeSyncScheduleSheet extends HookConsumerWidget {
  const KnowledgeSyncScheduleSheet({
    super.key,
    required this.kbId,
    this.existing,
  });

  final String kbId;
  final SnKnowledgeBase? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final initial = existing?.syncConfig;
    final mode = useState(initial?.isLocal == true ? 'path' : 'url');
    final url = useTextEditingController(text: initial?.url ?? '');
    final path = useTextEditingController(text: initial?.path ?? '');
    final siteUrl = useTextEditingController(text: initial?.siteUrl ?? '');
    final prefix = useTextEditingController(text: initial?.pathPrefix ?? '');
    final limit = useTextEditingController(
      text: '${(initial?.limit ?? 0) > 0 ? initial!.limit : 200}',
    );
    final intervalMinutes = useTextEditingController(
      text:
          '${(((initial?.intervalSeconds ?? 0) > 0 ? initial!.intervalSeconds : 3600) / 60).round().clamp(1, 10080)}',
    );
    final enabled = useState(initial?.enabled ?? true);
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> submit() async {
      if (busy.value) return;
      final isLocal = mode.value == 'path';
      if (!isLocal && url.text.trim().isEmpty) {
        error.value = 'vitepressUrlRequired'.tr();
        return;
      }
      if (isLocal && path.text.trim().isEmpty) {
        error.value = 'vitepressPathRequired'.tr();
        return;
      }
      final minutes = int.tryParse(intervalMinutes.text.trim());
      if (minutes == null || minutes < 1) {
        error.value = 'syncIntervalInvalid'.tr();
        return;
      }
      int parsedLimit = 200;
      final limitText = limit.text.trim();
      if (limitText.isNotEmpty) {
        final value = int.tryParse(limitText);
        if (value == null || value < 1) {
          error.value = 'vitepressLimitInvalid'.tr();
          return;
        }
        parsedLimit = value;
      }
      busy.value = true;
      error.value = null;
      try {
        final saved = await ref
            .read(personalityApiProvider)
            .saveKnowledgeSyncConfig(
              kbId,
              SnKnowledgeSyncConfig(
                kind: 'vitepress',
                url: isLocal ? '' : url.text.trim(),
                path: isLocal ? path.text.trim() : '',
                siteUrl: isLocal ? siteUrl.text.trim() : '',
                pathPrefix: prefix.text.trim(),
                limit: parsedLimit,
                intervalSeconds: minutes * 60,
                enabled: enabled.value,
              ),
            );
        ref.invalidate(knowledgeBasesProvider);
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
          child: busy.value
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('save'.tr()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.md,
        children: [
          Text(
            'scheduleSyncDescription'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          Wrap(
            spacing: SolSpace.sm,
            children: [
              ChoiceChip(
                label: Text('vitepressRemote'.tr()),
                selected: mode.value == 'url',
                onSelected: busy.value
                    ? null
                    : (value) {
                        if (value) mode.value = 'url';
                      },
              ),
              ChoiceChip(
                label: Text('vitepressLocal'.tr()),
                selected: mode.value == 'path',
                onSelected: busy.value
                    ? null
                    : (value) {
                        if (value) mode.value = 'path';
                      },
              ),
            ],
          ),
          if (mode.value == 'url')
            TextField(
              controller: url,
              enabled: !busy.value,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'vitepressUrlLabel'.tr(),
                hintText: 'vitepressUrlHint'.tr(),
                helperText: 'vitepressUrlDescription'.tr(),
                helperMaxLines: 3,
              ),
            )
          else ...[
            TextField(
              controller: path,
              enabled: !busy.value,
              decoration: InputDecoration(
                labelText: 'vitepressPathLabel'.tr(),
                hintText: 'vitepressPathHint'.tr(),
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
                hintText: 'vitepressUrlHint'.tr(),
                helperText: 'vitepressPublicUrlDescription'.tr(),
                helperMaxLines: 2,
              ),
            ),
          ],
          TextField(
            controller: prefix,
            enabled: !busy.value,
            decoration: InputDecoration(
              labelText: 'vitepressPrefix'.tr(),
              hintText: 'vitepressPrefixHint'.tr(),
              helperText: 'vitepressPrefixDescription'.tr(),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: limit,
                  enabled: !busy.value,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'vitepressLimit'.tr(),
                    helperText: 'vitepressLimitDescription'.tr(),
                  ),
                ),
              ),
              const Gap(SolSpace.md),
              Expanded(
                child: TextField(
                  controller: intervalMinutes,
                  enabled: !busy.value,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'syncIntervalMinutes'.tr(),
                    helperText: 'syncIntervalMinutesHelper'.tr(),
                    helperMaxLines: 2,
                  ),
                ),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: enabled.value,
            onChanged: busy.value ? null : (value) => enabled.value = value,
            title: Text('syncEnabled'.tr()),
            subtitle: Text('syncEnabledDescription'.tr()),
          ),
          if (error.value != null) KnowledgeFormError(error.value!),
        ],
      ),
    );
  }
}
