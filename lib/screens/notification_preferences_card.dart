import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/personality/interaction_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';

/// Delivery preferences for durable agent notifications (`notify_user`): turn
/// them off for the account or require a higher minimum priority.
class NotificationPreferencesCard extends ConsumerWidget {
  const NotificationPreferencesCard({super.key});

  Future<void> _save(
    BuildContext context,
    WidgetRef ref, {
    bool? enabled,
    String? minPriority,
  }) async {
    try {
      await ref
          .read(personalityApiProvider)
          .setNotificationPreference(
            enabled: enabled,
            minPriority: minPriority,
          );
      ref.invalidate(notificationPreferenceProvider);
      ref.invalidate(agentInboxProvider);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalityErrorMessage(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final preferenceAsync = ref.watch(notificationPreferenceProvider);
    final preference =
        preferenceAsync.value ?? const SnNotificationPreference();
    final priorities = const ['info', 'attention', 'urgent'];
    final selectedPriority = priorities.contains(preference.minPriority)
        ? preference.minPriority
        : 'info';
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          SwitchListTile(
            value: preference.enabled,
            onChanged: (value) => _save(context, ref, enabled: value),
            secondary: const Icon(Symbols.notifications_rounded),
            title: Text('agentNotifications'.tr()),
            subtitle: Text(
              'agentNotificationsDescription'.tr(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const Divider(height: 1),
          ListTile(
            enabled: preference.enabled,
            title: Text('notificationMinPriority'.tr()),
            trailing: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: selectedPriority,
                onChanged: preference.enabled
                    ? (value) {
                        if (value != null) {
                          _save(context, ref, minPriority: value);
                        }
                      }
                    : null,
                items: [
                  for (final priority in priorities)
                    DropdownMenuItem(
                      value: priority,
                      child: Text(_priorityLabel(priority)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _priorityLabel(String priority) => switch (priority) {
  'urgent' => 'priorityUrgent'.tr(),
  'attention' => 'priorityAttention'.tr(),
  _ => 'priorityInfo'.tr(),
};
