import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/console_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';

/// The account's consent over personalization: whether the server may build a
/// private personality profile, and which deeper sources (Solar posts, chats,
/// email) it may read when that profile is built.
class PersonalizationCard extends HookConsumerWidget {
  const PersonalizationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preferenceAsync = ref.watch(personalizationPreferenceProvider);
    final local = useState<SnPersonalizationPreference?>(null);
    final saving = useState(false);

    final fetched = preferenceAsync.value;
    useEffect(() {
      if (fetched != null) local.value = fetched;
      return null;
    }, [fetched]);

    Future<void> update({
      bool? enabled,
      bool? posts,
      bool? chats,
      bool? email,
    }) async {
      if (saving.value) return;
      saving.value = true;
      try {
        final updated = await ref
            .read(personalityApiProvider)
            .setPersonalizationPreference(
              personalizationEnabled: enabled,
              allowPosts: posts,
              allowChats: chats,
              allowEmail: email,
            );
        if (!context.mounted) return;
        local.value = updated;
        ref.invalidate(personalizationPreferenceProvider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Widget card(Widget child) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.card),
        child: child,
      ),
    );

    if (local.value == null && preferenceAsync.isLoading) {
      return card(
        const Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (local.value == null && preferenceAsync.hasError) {
      return card(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              personalityErrorMessage(preferenceAsync.error!),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
            const Gap(8),
            TextButton(
              onPressed: () =>
                  ref.invalidate(personalizationPreferenceProvider),
              child: Text('retry'.tr()),
            ),
          ],
        ),
      );
    }

    final pref = local.value ?? fetched;
    if (pref == null) return const SizedBox.shrink();
    final disabled = saving.value;
    final child = Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(SolRadius.md),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: SolSpace.xs),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: SolSpace.md,
              ),
              title: Text('personalizationPosts'.tr()),
              subtitle: Text('personalizationPostsDesc'.tr()),
              value: pref.allowPosts,
              onChanged: disabled ? null : (value) => update(posts: value),
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: SolSpace.md,
              ),
              title: Text('personalizationChats'.tr()),
              subtitle: Text('personalizationChatsDesc'.tr()),
              value: pref.allowChats,
              onChanged: disabled ? null : (value) => update(chats: value),
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: SolSpace.md,
              ),
              title: Text('personalizationEmail'.tr()),
              subtitle: Text('personalizationEmailDesc'.tr()),
              value: pref.allowEmail,
              onChanged: disabled ? null : (value) => update(email: value),
            ),
          ],
        ),
      ),
    );

    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('personalizationToggle'.tr()),
            subtitle: Text('personalizationDescription'.tr()),
            value: pref.personalizationEnabled,
            onChanged: disabled ? null : (value) => update(enabled: value),
          ),
          if (pref.personalizationEnabled) ...[const Gap(SolSpace.md), child],
        ],
      ),
    );
  }
}
