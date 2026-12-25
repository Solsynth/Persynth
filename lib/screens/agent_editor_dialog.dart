import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';

/// Abilities a user-owned agent can be granted from this client. Server-side
/// `chat` and `solar_network` remain admin-managed.
const _userAbilities = <String>[
  'memory',
  'mood',
  'relationship',
  'humanizer',
  'web_search',
  'tasks',
  'compute',
  'notify',
];

/// Abilities only admins may set; a user save leaves these out rather than
/// sending a rejected value back to the server.
const _adminManagedAbilities = <String>{'chat', 'solar_network'};

/// Creates or edits a user agent. The dialog saves through the public agent
/// endpoints and returns `true` when the server accepted the change.
class AgentEditorDialog extends HookConsumerWidget {
  const AgentEditorDialog({super.key, this.agent, this.modelIds = const []});

  final SnPersonalityAgent? agent;
  final List<String> modelIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final existing = agent;
    final name = useTextEditingController(text: existing?.name ?? '');
    final description = useTextEditingController(
      text: existing?.description ?? '',
    );
    final systemPrompt = useTextEditingController(
      text: existing?.systemPrompt ?? '',
    );
    final defaultModel = useState<String>(existing?.resolvedDefaultModel ?? '');
    final abilities = useState<Set<String>>({
      for (final ability in existing?.abilities ?? const <String>[])
        if (_userAbilities.contains(ability)) ability,
    });
    final enabled = useState<bool>(existing?.enabled ?? true);
    final saving = useState(false);
    final error = useState<String?>(null);

    final choices = <String>[
      '',
      ...modelIds,
      if (defaultModel.value.isNotEmpty &&
          !modelIds.contains(defaultModel.value))
        defaultModel.value,
    ];

    Future<void> save() async {
      final trimmedName = name.text.trim();
      if (trimmedName.isEmpty) {
        error.value = 'agentNameRequired'.tr();
        return;
      }
      saving.value = true;
      error.value = null;
      final api = ref.read(personalityApiProvider);
      final existingAbilities = existing?.abilities ?? const <String>[];
      final orderedAbilities = [
        for (final ability in existingAbilities)
          if (!_userAbilities.contains(ability) &&
              !_adminManagedAbilities.contains(ability))
            ability,
        for (final ability in _userAbilities)
          if (abilities.value.contains(ability)) ability,
      ];
      try {
        if (existing == null) {
          await api.createAgent(
            name: trimmedName,
            description: description.text.trim(),
            systemPrompt: systemPrompt.text,
            defaultModel: defaultModel.value.trim().isEmpty
                ? null
                : defaultModel.value.trim(),
            abilities: orderedAbilities,
            enabled: enabled.value,
          );
        } else {
          await api.updateAgent(existing.id, {
            'name': trimmedName,
            'description': description.text.trim(),
            'system_prompt': systemPrompt.text,
            'default_model': defaultModel.value.trim().isEmpty
                ? null
                : defaultModel.value.trim(),
            'abilities': orderedAbilities,
            'enabled': enabled.value,
          });
        }
        ref.invalidate(personalityAgentsProvider);
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return AlertDialog(
      title: Text(existing == null ? 'newAgent'.tr() : 'editAgent'.tr()),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                enabled: !saving.value,
                decoration: InputDecoration(labelText: 'name'.tr()),
              ),
              const Gap(SolSpace.md),
              TextField(
                controller: description,
                enabled: !saving.value,
                maxLines: 2,
                decoration: InputDecoration(labelText: 'description'.tr()),
              ),
              const Gap(SolSpace.md),
              TextField(
                controller: systemPrompt,
                enabled: !saving.value,
                minLines: 3,
                maxLines: 8,
                decoration: InputDecoration(labelText: 'systemPrompt'.tr()),
              ),
              const Gap(SolSpace.md),
              DropdownButtonFormField<String>(
                initialValue: choices.contains(defaultModel.value)
                    ? defaultModel.value
                    : '',
                decoration: InputDecoration(labelText: 'defaultModel'.tr()),
                items: [
                  for (final id in choices)
                    DropdownMenuItem(
                      value: id,
                      child: Text(
                        id.isEmpty ? 'agentDefaultModel'.tr() : id,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: saving.value
                    ? null
                    : (value) => defaultModel.value = value ?? '',
              ),
              const Gap(SolSpace.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: enabled.value,
                onChanged: saving.value
                    ? null
                    : (value) => enabled.value = value,
                title: Text('enabled'.tr()),
              ),
              const Gap(SolSpace.xs),
              Text(
                'abilities'.tr(),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const Gap(SolSpace.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final ability in _userAbilities)
                    FilterChip(
                      label: Text(ability),
                      selected: abilities.value.contains(ability),
                      onSelected: saving.value
                          ? null
                          : (selected) {
                              final next = Set<String>.of(abilities.value);
                              if (selected) {
                                next.add(ability);
                              } else {
                                next.remove(ability);
                              }
                              abilities.value = next;
                            },
                    ),
                ],
              ),
              if (error.value != null) ...[
                const Gap(SolSpace.sm + SolSpace.xxs),
                Text(
                  error.value!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving.value
              ? null
              : () => Navigator.of(context).pop(false),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: saving.value ? null : save,
          child: saving.value
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('save'.tr()),
        ),
      ],
    );
  }
}
