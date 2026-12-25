import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/screens/ai_console_tabs.dart';
import 'package:persynth/theme/app_theme.dart';

/// Settings → Providers: bring-your-own-key credentials for the built-in model
/// providers, and the account's custom OpenAI-compatible providers.
class AiConsoleProvidersTab extends ConsumerWidget {
  const AiConsoleProvidersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(SolSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.xl,
        children: [
          const _SectionLabel('byokSection'),
          const _ByokCard(),
          Row(
            children: [
              const Expanded(child: _SectionLabel('customProviders')),
              FilledButton.tonalIcon(
                onPressed: () async {
                  final saved = await showDialog<bool>(
                    context: context,
                    builder: (_) => const _ProviderEditorDialog(),
                  );
                  if (saved == true) {
                    ref.invalidate(aiProvidersProvider);
                    ref.invalidate(personalityModelsProvider);
                  }
                },
                icon: const Icon(Symbols.add_rounded, size: 18),
                label: Text('addProvider'.tr()),
              ),
            ],
          ),
          Text(
            'customProvidersDescription'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const _ProvidersList(),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.keyName);

  final String keyName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: SolSpace.xs, bottom: SolSpace.sm),
      child: Text(
        keyName.tr(),
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bring-your-own-key credentials
// ---------------------------------------------------------------------------

class _ByokCard extends ConsumerWidget {
  const _ByokCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final presetsAsync = ref.watch(byokPresetsProvider);
    final credentialsAsync = ref.watch(byokCredentialsProvider);

    Widget body() {
      if (presetsAsync.isLoading || credentialsAsync.isLoading) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(SolSpace.xxl),
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      final error = presetsAsync.error ?? credentialsAsync.error;
      if (error != null) {
        return _InlineError(
          error: error,
          onRetry: () {
            ref.invalidate(byokPresetsProvider);
            ref.invalidate(byokCredentialsProvider);
          },
        );
      }
      final presets = presetsAsync.value ?? const <SnByokPreset>[];
      final credentials = {
        for (final credential
            in credentialsAsync.value ?? const <SnByokCredential>[])
          credential.provider: credential,
      };
      if (presets.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: SolSpace.lg),
          child: Text(
            'nothingHere'.tr(),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        );
      }
      return Column(
        spacing: SolSpace.xs,
        children: [
          for (final preset in presets)
            _ByokRow(preset: preset, credential: credentials[preset.id]),
        ],
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SolSpace.sm,
          children: [
            Text('byokTitle'.tr(), style: theme.textTheme.titleSmall),
            Text(
              'byokDescription'.tr(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Gap(2),
            body(),
          ],
        ),
      ),
    );
  }
}

class _ByokRow extends ConsumerWidget {
  const _ByokRow({required this.preset, this.credential});

  final SnByokPreset preset;
  final SnByokCredential? credential;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final connected = credential != null;
    final detail = connected
        ? '${credential!.name} · ${credential!.apiKeyPrefix}'
        : '${preset.id} · ${'byokModels'.tr(namedArgs: {'count': '${preset.models.length}'})}';
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      padding: const EdgeInsets.fromLTRB(
        SolSpace.md,
        SolSpace.sm,
        SolSpace.xs,
        SolSpace.sm,
      ),
      child: Row(
        children: [
          Icon(
            Symbols.key,
            size: 18,
            color: connected ? scheme.primary : scheme.onSurfaceVariant,
          ),
          const Gap(10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  preset.label.isEmpty ? preset.id : preset.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _edit(context, ref),
            child: Text(connected ? 'replaceKey'.tr() : 'connectKey'.tr()),
          ),
          if (connected)
            IconButton(
              tooltip: 'disconnect'.tr(),
              onPressed: () => _disconnect(context, ref),
              icon: const Icon(Symbols.delete_outline_rounded, size: 18),
            )
          else
            const SizedBox(width: 8),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ByokKeyDialog(preset: preset, existing: credential),
    );
    if (saved == true) ref.invalidate(byokCredentialsProvider);
  }

  Future<void> _disconnect(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'disconnectKeyConfirmation'.tr(namedArgs: {'provider': preset.label}),
        ),
        content: Text('disconnectKeyDescription'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('disconnect'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(personalityApiProvider).deleteByokCredential(preset.id);
      ref.invalidate(byokCredentialsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('settingsSaved'.tr())));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalityErrorMessage(error))));
      }
    }
  }
}

class _ByokKeyDialog extends HookConsumerWidget {
  const _ByokKeyDialog({required this.preset, this.existing});

  final SnByokPreset preset;
  final SnByokCredential? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final name = useTextEditingController(
      text: existing != null && existing!.name.isNotEmpty
          ? existing!.name
          : preset.label,
    );
    final apiKey = useTextEditingController();
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> save() async {
      if (busy.value) return;
      final key = apiKey.text.trim();
      if (key.isEmpty) {
        error.value = 'apiKeyRequired'.tr();
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        await ref
            .read(personalityApiProvider)
            .setByokCredential(preset.id, name: name.text, apiKey: key);
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return AlertDialog(
      title: Text(existing == null ? 'connectKey'.tr() : 'replaceKey'.tr()),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SolSpace.md,
            children: [
              Text(
                preset.label.isEmpty ? preset.id : preset.label,
                style: theme.textTheme.titleMedium,
              ),
              Text(
                'byokKeyNote'.tr(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              TextField(
                controller: name,
                enabled: !busy.value,
                decoration: InputDecoration(labelText: 'name'.tr()),
              ),
              TextField(
                controller: apiKey,
                enabled: !busy.value,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: 'apiKey'.tr()),
                onSubmitted: (_) => save(),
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

// ---------------------------------------------------------------------------
// Providers visible to the account
// ---------------------------------------------------------------------------

class _ProvidersList extends ConsumerWidget {
  const _ProvidersList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final providersAsync = ref.watch(aiProvidersProvider);
    return providersAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(SolSpace.xxl),
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
      error: (error, _) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(SolSpace.card),
          child: _InlineError(
            error: error,
            onRetry: () => ref.invalidate(aiProvidersProvider),
          ),
        ),
      ),
      data: (list) {
        if (list.isEmpty) {
          return Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(SolSpace.xxl),
              child: Text(
                'noProviders'.tr(),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        return Column(
          spacing: SolSpace.md,
          children: [
            for (final provider in list) _ProviderCard(provider: provider),
          ],
        );
      },
    );
  }
}

class _ProviderCard extends ConsumerWidget {
  const _ProviderCard({required this.provider});

  final SnAiProvider provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final modelNames = [for (final model in provider.models) model.name];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SolSpace.sm,
          children: [
            Row(
              children: [
                Icon(
                  Symbols.hub_rounded,
                  size: 20,
                  color: provider.enabled
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const Gap(8),
                Expanded(
                  child: Text(
                    provider.id,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                _SourceBadge(provider: provider),
                if (provider.isUserOwned) ...[
                  IconButton(
                    tooltip: 'editProvider'.tr(),
                    onPressed: () => _edit(context, ref),
                    icon: const Icon(Symbols.edit_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    tooltip: 'delete'.tr(),
                    onPressed: () => _delete(context, ref),
                    icon: const Icon(Symbols.delete_outline_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ],
            ),
            Wrap(
              spacing: SolSpace.sm,
              runSpacing: SolSpace.xs,
              children: [
                if (provider.type.isNotEmpty)
                  _MetaChip(label: 'providerType'.tr(), value: provider.type),
                if (provider.baseUrl.isNotEmpty)
                  _MetaChip(
                    label: 'providerBaseUrl'.tr(),
                    value: provider.baseUrl,
                  ),
                if (provider.hasApiKey)
                  _MetaChip(
                    label: 'providerKeyStored'.tr(),
                    value: provider.apiKeyPrefix,
                  ),
                if (provider.contextWindow > 0)
                  _MetaChip(
                    label: 'providerContextWindow'.tr(),
                    value: '${provider.contextWindow}',
                  ),
                if (provider.maxCompletionTokens > 0)
                  _MetaChip(
                    label: 'providerMaxTokens'.tr(),
                    value: '${provider.maxCompletionTokens}',
                  ),
                if (!provider.enabled)
                  _MetaChip(
                    label: 'providerStatus'.tr(),
                    value: 'providerDisabled'.tr(),
                  ),
              ],
            ),
            if (modelNames.isNotEmpty)
              Text(
                '${'providerModels'.tr()}: ${modelNames.join(', ')}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ProviderEditorDialog(existing: provider),
    );
    if (saved == true) {
      ref.invalidate(aiProvidersProvider);
      ref.invalidate(personalityModelsProvider);
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'providerDeleteConfirmation'.tr(namedArgs: {'id': provider.id}),
        ),
        content: Text('providerDeleteDescription'.tr()),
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
      await ref.read(personalityApiProvider).deleteAiProvider(provider.id);
      ref.invalidate(aiProvidersProvider);
      ref.invalidate(personalityModelsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('settingsSaved'.tr())));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalityErrorMessage(error))));
      }
    }
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.provider});

  final SnAiProvider provider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final yours = provider.isUserOwned;
    final label = yours ? 'providerYours'.tr() : 'providerSystem'.tr();
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: SolSpace.sm + SolSpace.xxs,
        vertical: SolSpace.xxs + 1,
      ),
      decoration: BoxDecoration(
        color: yours ? scheme.primaryContainer : scheme.secondaryContainer,
        borderRadius: SolRadius.pillRadius,
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: yours
              ? scheme.onPrimaryContainer
              : scheme.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: SolSpace.sm,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(SolRadius.sm),
        ),
        child: Text(
          '$label · $value',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          personalityErrorMessage(error),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        const Gap(SolSpace.sm),
        TextButton(onPressed: onRetry, child: Text('retry'.tr())),
      ],
    );
  }
}

class _ProviderEditorDialog extends HookConsumerWidget {
  const _ProviderEditorDialog({this.existing});

  final SnAiProvider? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final existing = this.existing;
    final type = useState<String>(
      existing?.type == 'openai' ? 'openai' : 'openai-compatible',
    );
    final baseUrl = useTextEditingController(text: existing?.baseUrl ?? '');
    final apiKey = useTextEditingController();
    final models = useTextEditingController(
      text: existing == null
          ? ''
          : [for (final model in existing.models) model.name].join('\n'),
    );
    final contextWindow = useTextEditingController(
      text: (existing?.contextWindow ?? 0) > 0
          ? '${existing!.contextWindow}'
          : '',
    );
    final maxTokens = useTextEditingController(
      text: (existing?.maxCompletionTokens ?? 0) > 0
          ? '${existing!.maxCompletionTokens}'
          : '',
    );
    final supportsVision = useState(existing?.supportsVision ?? false);
    final enabled = useState(existing?.enabled ?? true);
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> save() async {
      if (busy.value) return;
      final base = baseUrl.text.trim();
      final parsedBase = Uri.tryParse(base);
      if (parsedBase == null ||
          (parsedBase.scheme != 'http' && parsedBase.scheme != 'https') ||
          parsedBase.host.isEmpty) {
        error.value = 'providerBaseUrlRequired'.tr();
        return;
      }
      final names = [
        for (final item in models.text.split(RegExp(r'[\n,]')))
          if (item.trim().isNotEmpty) item.trim(),
      ];
      if (names.isEmpty) {
        error.value = 'providerModelsRequired'.tr();
        return;
      }
      int? parseNonNegative(TextEditingController controller) {
        final raw = controller.text.trim();
        if (raw.isEmpty) return null;
        final value = int.tryParse(raw);
        if (value == null || value < 0) return -1;
        return value;
      }

      final window = parseNonNegative(contextWindow);
      final completion = parseNonNegative(maxTokens);
      if ((window != null && window < 0) ||
          (completion != null && completion < 0)) {
        error.value = 'invalidNumber'.tr();
        return;
      }
      final input = <String, dynamic>{
        'type': type.value,
        'base_url': base,
        'models': [
          for (final name in names) {'name': name},
        ],
        'supports_vision': supportsVision.value,
        'enabled': enabled.value,
        'context_window': ?window,
        'max_completion_tokens': ?completion,
        if (apiKey.text.trim().isNotEmpty) 'api_key': apiKey.text.trim(),
      };
      busy.value = true;
      error.value = null;
      try {
        final api = ref.read(personalityApiProvider);
        if (existing == null) {
          await api.createAiProvider(input);
        } else {
          await api.updateAiProvider(existing.id, input);
        }
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return AlertDialog(
      title: Text(existing == null ? 'addProvider'.tr() : 'editProvider'.tr()),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SolSpace.md,
            children: [
              DropdownButtonFormField<String>(
                initialValue: type.value,
                decoration: InputDecoration(labelText: 'providerType'.tr()),
                items: const [
                  DropdownMenuItem(
                    value: 'openai-compatible',
                    child: Text('openai-compatible'),
                  ),
                  DropdownMenuItem(value: 'openai', child: Text('openai')),
                ],
                onChanged: busy.value
                    ? null
                    : (value) {
                        if (value != null) type.value = value;
                      },
              ),
              TextField(
                controller: baseUrl,
                enabled: !busy.value,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'providerBaseUrl'.tr(),
                  hintText: 'https://api.example.com/v1',
                ),
              ),
              TextField(
                controller: apiKey,
                enabled: !busy.value,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'apiKey'.tr(),
                  helperText: existing == null
                      ? 'optional'.tr()
                      : 'leaveBlankToKeepKey'.tr(),
                ),
              ),
              TextField(
                controller: models,
                enabled: !busy.value,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: 'providerModels'.tr(),
                  helperText: 'providerModelsHint'.tr(),
                ),
              ),
              TextField(
                controller: contextWindow,
                enabled: !busy.value,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'providerContextWindow'.tr(),
                  helperText: 'optional'.tr(),
                ),
              ),
              TextField(
                controller: maxTokens,
                enabled: !busy.value,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'providerMaxTokens'.tr(),
                  helperText: 'optional'.tr(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('providerSupportsVision'.tr()),
                value: supportsVision.value,
                onChanged: busy.value
                    ? null
                    : (value) => supportsVision.value = value,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('providerEnabled'.tr()),
                value: enabled.value,
                onChanged: busy.value ? null : (value) => enabled.value = value,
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
          child: Text(existing == null ? 'addProvider'.tr() : 'save'.tr()),
        ),
      ],
    );
  }
}
