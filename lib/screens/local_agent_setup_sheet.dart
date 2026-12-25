import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/scroll_edge_fade.dart';

/// Starts a scoped Persona API credential and returns ready-to-use config or
/// provider-plugin files for a local coding agent (`opencode`, `pi`, `omp`,
/// `codex`, `claude`, or `generic`).
class LocalAgentSetupSheet extends HookConsumerWidget {
  const LocalAgentSetupSheet({super.key, this.onCreated});

  /// Called once the server mints the credential, so the opener can refresh
  /// its credentials list even if the sheet is dismissed without Done.
  final VoidCallback? onCreated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final guide = ref.watch(localAgentSetupGuideProvider);
    final selectedTarget = useState<String?>(null);
    final mode = useState('config');
    final name = useTextEditingController();
    final limit = useTextEditingController(text: '0');
    final busy = useState(false);
    final error = useState<String?>(null);
    final result = useState<SnLocalAgentSetupResult?>(null);

    final targets = guide.value?.targets ?? const <SnLocalAgentTarget>[];
    useEffect(() {
      if (targets.isEmpty) return null;
      final current = selectedTarget.value;
      if (current == null ||
          !targets.any((target) => target.target == current)) {
        selectedTarget.value = targets.first.target;
      }
      return null;
    }, [guide.value]);

    SnLocalAgentTarget? selected;
    for (final target in targets) {
      if (target.target == selectedTarget.value) {
        selected = target;
        break;
      }
    }
    if (selected == null && targets.isNotEmpty) selected = targets.first;
    useEffect(() {
      if (selected != null &&
          !selected.supportsPlugin &&
          mode.value != 'config') {
        mode.value = 'config';
      }
      return null;
    }, [selected?.target, selected?.supportsPlugin]);

    Future<void> submit() async {
      final target = selected;
      if (target == null || busy.value) return;
      busy.value = true;
      error.value = null;
      try {
        final created = await ref
            .read(personalityApiProvider)
            .setupLocalAgent(
              target: target.target,
              mode: target.supportsPlugin ? mode.value : 'config',
              name: name.text.trim(),
              usageLimit: limit.text.trim(),
            );
        onCreated?.call();
        if (context.mounted) result.value = created;
      } catch (e) {
        if (context.mounted) error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Widget form() {
      final target = selected!;
      final modes = target.supportsPlugin
          ? const [
              ('config', 'setupModeConfig'),
              ('plugin', 'setupModePlugin'),
              ('both', 'setupModeBoth'),
            ]
          : const [('config', 'setupModeConfig')];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.md,
        children: [
          Text(
            'localAgentSetupDescription'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: target.target,
            decoration: InputDecoration(labelText: 'localAgentTarget'.tr()),
            items: [
              for (final item in targets)
                DropdownMenuItem(
                  value: item.target,
                  child: Text(
                    item.displayName.isEmpty ? item.target : item.displayName,
                  ),
                ),
            ],
            onChanged: busy.value
                ? null
                : (value) {
                    if (value != null) selectedTarget.value = value;
                  },
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('localAgentMode'.tr(), style: theme.textTheme.labelLarge),
              const Gap(SolSpace.sm),
              Wrap(
                spacing: SolSpace.sm,
                runSpacing: SolSpace.sm,
                children: [
                  for (final entry in modes)
                    ChoiceChip(
                      label: Text(entry.$2.tr()),
                      selected: mode.value == entry.$1,
                      onSelected: busy.value
                          ? null
                          : (_) => mode.value = entry.$1,
                    ),
                ],
              ),
            ],
          ),
          TextField(
            controller: name,
            enabled: !busy.value,
            decoration: InputDecoration(
              labelText: 'nameOptional'.tr(),
              hintText: 'localAgentNameHint'.tr(),
            ),
          ),
          TextField(
            controller: limit,
            enabled: !busy.value,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'usageLimit'.tr(),
              helperText: 'usageLimitUnlimited'.tr(),
            ),
          ),
          if (error.value != null)
            Text(
              error.value!,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          const Gap(SolSpace.xs),
          FilledButton.icon(
            onPressed: busy.value ? null : submit,
            icon: const Icon(Symbols.computer_rounded),
            label: Text('localAgentSetup'.tr()),
          ),
        ],
      );
    }

    return SheetScaffold(
      titleText: 'localAgentSetup'.tr(),
      child: ScrollEdgeFade(
        builder: (context, controller) => SingleChildScrollView(
          controller: controller,
          padding: const EdgeInsets.all(SolSpace.xl),
          child: result.value != null
              ? _SetupResultView(
                  result: result.value!,
                  onDone: () => Navigator.of(context).pop(true),
                )
              : guide.when(
                  loading: () => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(SolSpace.xxl),
                      child: SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
                  error: (e, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        personalityErrorMessage(e),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.error,
                        ),
                      ),
                      const Gap(SolSpace.sm),
                      TextButton(
                        onPressed: () =>
                            ref.invalidate(localAgentSetupGuideProvider),
                        child: Text('retry'.tr()),
                      ),
                    ],
                  ),
                  data: (value) => value.targets.isEmpty
                      ? Text(
                          'nothingHere'.tr(),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : form(),
                ),
        ),
      ),
    );
  }
}

class _SetupResultView extends StatelessWidget {
  const _SetupResultView({required this.result, required this.onDone});

  final SnLocalAgentSetupResult result;
  final VoidCallback onDone;

  void _copy(BuildContext context, String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('copiedToClipboard'.tr())));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final setup = result.setup;
    final env = setup != null && setup.env.isNotEmpty
        ? [for (final entry in setup.env.entries) '${entry.key}=${entry.value}']
              .join('\n')
        : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SolSpace.md,
      children: [
        Icon(Symbols.computer_rounded, size: 40, color: scheme.primary),
        Center(
          child: Text(
            'localAgentCreated'.tr(),
            style: theme.textTheme.titleMedium,
          ),
        ),
        Text(
          'copyTokenDescription'.tr(),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        _CopyBlock(
          label: 'tokenLabel'.tr(),
          value: result.token,
          onCopy: () => _copy(context, result.token),
        ),
        if (result.baseUrl.isNotEmpty)
          _CopyBlock(
            label: 'providerBaseUrl'.tr(),
            value: result.baseUrl,
            onCopy: () => _copy(context, result.baseUrl),
          ),
        if (result.chatCompletionsUrl.isNotEmpty)
          _CopyBlock(
            label: 'chatCompletionsUrl'.tr(),
            value: result.chatCompletionsUrl,
            onCopy: () => _copy(context, result.chatCompletionsUrl),
          ),
        if (result.defaultModel.isNotEmpty)
          Text(
            '${'defaultModel'.tr()}: ${result.defaultModel}',
            style: theme.textTheme.bodyMedium,
          ),
        if (setup != null) ...[
          if (setup.configContent.isNotEmpty)
            _CopyBlock(
              label: 'localAgentConfig'.tr(),
              hint: setup.configPathHint,
              value: setup.configContent,
              monospace: true,
              onCopy: () => _copy(context, setup.configContent),
            ),
          if (setup.pluginContent.isNotEmpty)
            _CopyBlock(
              label: 'localAgentPlugin'.tr(),
              hint: setup.pluginPathHint,
              value: setup.pluginContent,
              monospace: true,
              onCopy: () => _copy(context, setup.pluginContent),
            ),
          if (env.isNotEmpty)
            _CopyBlock(
              label: 'localAgentEnv'.tr(),
              value: env,
              monospace: true,
              onCopy: () => _copy(context, env),
            ),
          if (setup.verifyCommand.isNotEmpty)
            _CopyBlock(
              label: 'localAgentVerify'.tr(),
              value: setup.verifyCommand,
              monospace: true,
              onCopy: () => _copy(context, setup.verifyCommand),
            ),
          if (setup.setupSteps.isNotEmpty) ...[
            Text('localAgentSteps'.tr(), style: theme.textTheme.titleSmall),
            for (final (index, step) in setup.setupSteps.indexed)
              Text(
                '${index + 1}. $step',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ],
        const Gap(SolSpace.xs),
        FilledButton(onPressed: onDone, child: Text('done'.tr())),
      ],
    );
  }
}

class _CopyBlock extends StatelessWidget {
  const _CopyBlock({
    required this.label,
    required this.value,
    required this.onCopy,
    this.hint = '',
    this.monospace = false,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final String hint;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      padding: const EdgeInsets.fromLTRB(
        SolSpace.md,
        SolSpace.sm,
        SolSpace.xs,
        SolSpace.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  hint.isEmpty ? label : '$label · $hint',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: onCopy,
                icon: const Icon(Symbols.content_copy, size: 16),
                label: Text('copy'.tr()),
              ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: ScrollEdgeFade(
              builder: (context, controller) => SingleChildScrollView(
                controller: controller,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    value,
                    style: monospace
                        ? theme.textTheme.labelSmall?.copyWith(
                            fontFamily: PersynthFonts.mono,
                          )
                        : theme.textTheme.bodyMedium,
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
