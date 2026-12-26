import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:snya/personality/console_providers.dart';
import 'package:snya/personality/personality_api.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:snya/theme/app_theme.dart';
import 'package:snya/widgets/app_sheet.dart';

/// Abilities a user-owned agent can be granted from this client. Server-side
/// `solar_network`, `auto_chat`, and `auto_post` remain admin-managed.
const _userAbilities = <String>[
  'memory',
  'mood',
  'relationship',
  'humanizer',
  'web_search',
  'tasks',
  'compute',
  'notify',
  'knowledge',
];

/// Abilities only admins may set; a user save leaves these out rather than
/// sending a rejected value back to the server.
const _adminManagedAbilities = <String>{
  'solar_network',
  'auto_chat',
  'auto_post',
};

/// Server skills an account can preset on an agent. The server still filters
/// by abilities/perks at run time.
const _configurableSkills = <String>[
  'memory',
  'tasks',
  'web_search',
  'knowledge',
  'compute',
  'web_fetch',
  'solar_network',
  'image',
  'github',
  'auto_chat',
  'auto_post',
];

/// Legacy per-feature Solar Network skills folded into `solar_network`.
const _legacySolarSkillAliases = <String>{
  'social',
  'pulsar',
  'drive',
  'relationships',
  'workspaces',
  'user_chat',
  'notifications',
  'agenda',
  'ritual',
  'profile',
  'wallet',
  'mail',
  'boards',
};

String _canonicalSkillName(String raw) {
  final value = raw.trim().toLowerCase();
  if (_legacySolarSkillAliases.contains(value)) return 'solar_network';
  return value;
}

/// Opens the agent editor as a bottom sheet and returns whether the server
/// accepted the change.
Future<bool> showAgentEditorSheet(
  BuildContext context, {
  SnPersonalityAgent? agent,
  List<String> modelIds = const [],
}) async {
  final saved = await showAppSheet<bool>(
    context,
    title: (agent == null ? 'newAgent' : 'editAgent').tr(),
    heightFactor: 0.85,
    scrollable: false,
    builder: (_) => AgentEditorSheet(agent: agent, modelIds: modelIds),
  );
  return saved == true;
}

/// Creates or edits a user agent. The sheet saves through the public agent
/// endpoints and returns `true` when the server accepted the change.
class AgentEditorSheet extends HookConsumerWidget {
  const AgentEditorSheet({super.key, this.agent, this.modelIds = const []});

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
    final defaultSkills = useState<Set<String>>({
      for (final skill in existing?.defaultSkills ?? const <String>[])
        if (_canonicalSkillName(skill).isNotEmpty) _canonicalSkillName(skill),
    });
    final alwaysSkills = useState<Set<String>>({
      for (final skill in existing?.alwaysSkills ?? const <String>[])
        if (_canonicalSkillName(skill).isNotEmpty) _canonicalSkillName(skill),
    });
    final defaultKBs = useState<Set<String>>({
      ...existing?.defaultKnowledgeBases ?? const <String>[],
    });
    final alwaysKBs = useState<Set<String>>({
      ...existing?.alwaysKnowledgeBases ?? const <String>[],
    });
    final enabled = useState<bool>(existing?.enabled ?? true);
    final saving = useState(false);
    final error = useState<String?>(null);
    final knowledgeAsync = ref.watch(knowledgeBasesProvider);
    final knowledgeBases = knowledgeAsync.value ?? const <SnKnowledgeBase>[];
    final kbLabels = <String, String>{};
    for (final kb in knowledgeBases) {
      kbLabels[kb.id] = kb.name.trim().isEmpty ? kb.id : kb.name.trim();
    }
    for (final id in [
      ...existing?.defaultKnowledgeBases ?? const <String>[],
      ...existing?.alwaysKnowledgeBases ?? const <String>[],
      ...defaultKBs.value,
      ...alwaysKBs.value,
    ]) {
      kbLabels.putIfAbsent(id, () => id);
    }
    List<String> orderedSkills(
      Set<String> selected,
      List<String> existingOrder,
    ) {
      final out = <String>[];
      for (final raw in existingOrder) {
        final canonical = _canonicalSkillName(raw);
        if (selected.contains(canonical) && !out.contains(canonical)) {
          out.add(canonical);
        }
      }
      for (final raw in _configurableSkills) {
        if (selected.contains(raw) && !out.contains(raw)) out.add(raw);
      }
      return out;
    }

    List<String> orderedKBs(Set<String> selected) => [
      for (final id in kbLabels.keys)
        if (selected.contains(id)) id,
    ];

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
        final skillsDefault = orderedSkills(
          defaultSkills.value,
          existing?.defaultSkills ?? const <String>[],
        );
        final skillsAlways = orderedSkills(
          alwaysSkills.value,
          existing?.alwaysSkills ?? const <String>[],
        );
        final basesDefault = orderedKBs(defaultKBs.value);
        final basesAlways = orderedKBs(alwaysKBs.value);
        if (existing == null) {
          await api.createAgent(
            name: trimmedName,
            description: description.text.trim(),
            systemPrompt: systemPrompt.text,
            defaultModel: defaultModel.value.trim().isEmpty
                ? null
                : defaultModel.value.trim(),
            abilities: orderedAbilities,
            defaultSkills: skillsDefault,
            alwaysSkills: skillsAlways,
            defaultKnowledgeBases: basesDefault,
            alwaysKnowledgeBases: basesAlways,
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
            'default_skills': skillsDefault,
            'always_skills': skillsAlways,
            'default_knowledge_bases': basesDefault,
            'always_knowledge_bases': basesAlways,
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

    return SheetFormBody(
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
            onChanged: saving.value ? null : (value) => enabled.value = value,
            title: Text('enabled'.tr()),
          ),
          const Gap(SolSpace.xs),
          Text('abilities'.tr(), style: Theme.of(context).textTheme.titleSmall),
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
          const Gap(SolSpace.lg),
          Text(
            'agentActivationHint'.tr(),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const Gap(SolSpace.md),
          _AgentActivationSection(
            title: 'defaultSkills'.tr(),
            options: [
              for (final skill in _configurableSkills)
                (id: skill, label: skill),
            ],
            selected: defaultSkills.value,
            enabled: !saving.value,
            onToggle: (skill, selected) {
              final nextDefault = Set<String>.of(defaultSkills.value);
              final nextAlways = Set<String>.of(alwaysSkills.value);
              if (selected) {
                nextDefault.add(skill);
                nextAlways.remove(skill);
              } else {
                nextDefault.remove(skill);
              }
              defaultSkills.value = nextDefault;
              alwaysSkills.value = nextAlways;
            },
          ),
          const Gap(SolSpace.md),
          _AgentActivationSection(
            title: 'alwaysSkills'.tr(),
            options: [
              for (final skill in _configurableSkills)
                (id: skill, label: skill),
            ],
            selected: alwaysSkills.value,
            enabled: !saving.value,
            onToggle: (skill, selected) {
              final nextDefault = Set<String>.of(defaultSkills.value);
              final nextAlways = Set<String>.of(alwaysSkills.value);
              if (selected) {
                nextAlways.add(skill);
                nextDefault.remove(skill);
              } else {
                nextAlways.remove(skill);
              }
              defaultSkills.value = nextDefault;
              alwaysSkills.value = nextAlways;
            },
          ),
          const Gap(SolSpace.lg),
          if (kbLabels.isEmpty)
            Text(
              'agentNoKnowledgeBases'.tr(),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          else ...[
            _AgentActivationSection(
              title: 'defaultKnowledgeBases'.tr(),
              options: [
                for (final entry in kbLabels.entries)
                  (id: entry.key, label: entry.value),
              ],
              selected: defaultKBs.value,
              enabled: !saving.value,
              onToggle: (id, selected) {
                final nextDefault = Set<String>.of(defaultKBs.value);
                final nextAlways = Set<String>.of(alwaysKBs.value);
                if (selected) {
                  nextDefault.add(id);
                  nextAlways.remove(id);
                } else {
                  nextDefault.remove(id);
                }
                defaultKBs.value = nextDefault;
                alwaysKBs.value = nextAlways;
              },
            ),
            const Gap(SolSpace.md),
            _AgentActivationSection(
              title: 'alwaysKnowledgeBases'.tr(),
              options: [
                for (final entry in kbLabels.entries)
                  (id: entry.key, label: entry.value),
              ],
              selected: alwaysKBs.value,
              enabled: !saving.value,
              onToggle: (id, selected) {
                final nextDefault = Set<String>.of(defaultKBs.value);
                final nextAlways = Set<String>.of(alwaysKBs.value);
                if (selected) {
                  nextAlways.add(id);
                  nextDefault.remove(id);
                } else {
                  nextAlways.remove(id);
                }
                defaultKBs.value = nextDefault;
                alwaysKBs.value = nextAlways;
              },
            ),
          ],
          if (error.value != null) ...[
            const Gap(SolSpace.sm + SolSpace.xxs),
            Text(
              error.value!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

class _AgentActivationSection extends StatelessWidget {
  const _AgentActivationSection({
    required this.title,
    required this.options,
    required this.selected,
    required this.enabled,
    required this.onToggle,
  });

  final String title;
  final List<({String id, String label})> options;
  final Set<String> selected;
  final bool enabled;
  final void Function(String id, bool selected) onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        const Gap(SolSpace.sm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in options)
              FilterChip(
                label: Text(option.label, overflow: TextOverflow.ellipsis),
                selected: selected.contains(option.id),
                onSelected: enabled
                    ? (value) => onToggle(option.id, value)
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}
