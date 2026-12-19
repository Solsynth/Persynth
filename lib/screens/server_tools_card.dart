import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:persynth/personality/interaction_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';

const List<String> _kApprovalModes = [
  'always_ask',
  'auto_review',
  'always_allow',
];

const List<String> _kWriteServerSkills = [
  'social',
  'user_chat',
  'notifications',
  'agenda',
  'ritual',
  'mail',
  'boards',
];

/// Controls for server-side Solar Network tools: OAuth account authorization
/// (used by agents running on the server, including autonomous/scheduled runs)
/// and write-tool approval policies (`always_ask`, `auto_review`,
/// `always_allow`) with optional per-skill overrides.
class ServerToolsCard extends HookConsumerWidget {
  const ServerToolsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final busy = useState(false);

    final oauthAsync = ref.watch(solarOAuthStatusProvider);
    final oauth = oauthAsync.value ?? const SnSolarOAuthStatus();

    final prefAsync = ref.watch(toolApprovalPreferenceProvider);
    final pref = prefAsync.value ?? const SnToolApprovalPreference();
    final selectedMode = _kApprovalModes.contains(pref.mode)
        ? pref.mode
        : 'always_ask';

    Future<void> connectOAuth() async {
      busy.value = true;
      try {
        final started = await ref.read(personalityApiProvider).startSolarOAuth();
        final uri = Uri.tryParse(started.authorizationUrl);
        if (uri == null) {
          throw const PersonalityException('Server returned an invalid OAuth URL.');
        }
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (!launched && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('serverOAuthLaunchFailed'.tr())),
          );
        } else if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('serverOAuthBrowserOpened'.tr())),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(personalityErrorMessage(error))));
        }
      } finally {
        busy.value = false;
      }
    }

    Future<void> disconnectOAuth() async {
      busy.value = true;
      try {
        await ref.read(personalityApiProvider).disconnectSolarOAuth();
        ref.invalidate(solarOAuthStatusProvider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(personalityErrorMessage(error))));
        }
      } finally {
        busy.value = false;
      }
    }

    Future<void> saveApproval({
      required String mode,
      required Map<String, String> skillModes,
    }) async {
      try {
        await ref
            .read(personalityApiProvider)
            .setToolApprovalPreference(mode: mode, skillModes: skillModes);
        ref.invalidate(toolApprovalPreferenceProvider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(personalityErrorMessage(error))));
        }
      }
    }

    String oauthSubtitle() {
      if (oauthAsync.isLoading && !oauthAsync.hasValue) {
        return 'loading'.tr();
      }
      if (!oauth.configured && !oauth.connected) {
        return 'serverOAuthNotConfigured'.tr();
      }
      if (oauth.needsReauth) {
        return 'serverOAuthNeedsReauth'.tr();
      }
      if (oauth.connected) {
        if (oauth.scopes.isNotEmpty) {
          return 'serverOAuthConnectedScopes'.tr(
            namedArgs: {'scopes': oauth.scopes.join(', ')},
          );
        }
        return 'serverOAuthConnected'.tr();
      }
      return 'serverOAuthDisconnected'.tr();
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            leading: Icon(
              oauth.connected
                  ? Symbols.verified_user_rounded
                  : Symbols.passkey_rounded,
              color: oauth.connected
                  ? theme.colorScheme.primary
                  : (oauth.needsReauth
                        ? theme.colorScheme.error
                        : theme.colorScheme.onSurfaceVariant),
            ),
            title: Text('serverOAuthTitle'.tr()),
            subtitle: Text(
              oauthSubtitle(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: oauth.needsReauth
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'refresh'.tr(),
                  icon: const Icon(Symbols.refresh_rounded, size: 20),
                  onPressed: busy.value
                      ? null
                      : () => ref.invalidate(solarOAuthStatusProvider),
                ),
                if (oauth.connected)
                  TextButton(
                    onPressed: busy.value ? null : disconnectOAuth,
                    child: Text('disconnect'.tr()),
                  )
                else
                  FilledButton.tonal(
                    onPressed:
                        (busy.value || (!oauth.configured && !oauth.needsReauth))
                        ? null
                        : connectOAuth,
                    child: Text(
                      oauth.needsReauth
                          ? 'reconnect'.tr()
                          : 'connect'.tr(),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Symbols.shield_person_rounded),
            title: Text('toolApprovalPolicy'.tr()),
            subtitle: Text(
              _approvalModeDescription(selectedMode),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            trailing: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: selectedMode,
                onChanged: (value) {
                  if (value != null) {
                    saveApproval(mode: value, skillModes: pref.skillModes);
                  }
                },
                items: [
                  for (final mode in _kApprovalModes)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(_approvalModeLabel(mode)),
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          ExpansionTile(
            leading: const Icon(Symbols.tune_rounded),
            title: Text('toolApprovalPerSkill'.tr()),
            subtitle: Text(
              pref.skillModes.isEmpty
                  ? 'toolApprovalPerSkillDefault'.tr()
                  : 'toolApprovalPerSkillCount'.tr(
                      namedArgs: {'count': '${pref.skillModes.length}'},
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            children: [
              for (final skill in _kWriteServerSkills)
                ListTile(
                  dense: true,
                  title: Text(_skillLabel(skill)),
                  trailing: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: pref.skillModes[skill] ?? '',
                      onChanged: (value) {
                        if (value == null) return;
                        final next = Map<String, String>.from(pref.skillModes);
                        if (value.isEmpty) {
                          next.remove(skill);
                        } else {
                          next[skill] = value;
                        }
                        saveApproval(mode: selectedMode, skillModes: next);
                      },
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text('toolApprovalInherit'.tr()),
                        ),
                        for (final mode in _kApprovalModes)
                          DropdownMenuItem(
                            value: mode,
                            child: Text(_approvalModeLabel(mode)),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

String _approvalModeLabel(String mode) => switch (mode) {
  'auto_review' => 'approvalModeAutoReview'.tr(),
  'always_allow' => 'approvalModeAlwaysAllow'.tr(),
  _ => 'approvalModeAlwaysAsk'.tr(),
};

String _approvalModeDescription(String mode) => switch (mode) {
  'auto_review' => 'approvalModeAutoReviewDesc'.tr(),
  'always_allow' => 'approvalModeAlwaysAllowDesc'.tr(),
  _ => 'approvalModeAlwaysAskDesc'.tr(),
};

String _skillLabel(String skill) => switch (skill) {
  'social' => 'serverSkillSocial'.tr(),
  'user_chat' => 'serverSkillChat'.tr(),
  'notifications' => 'serverSkillNotifications'.tr(),
  'agenda' => 'serverSkillAgenda'.tr(),
  'ritual' => 'serverSkillRitual'.tr(),
  'mail' => 'serverSkillMail'.tr(),
  'boards' => 'serverSkillBoards'.tr(),
  _ => skill,
};
