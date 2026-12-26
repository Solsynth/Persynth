import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:snya/personality/interaction_providers.dart';
import 'package:snya/personality/personality_api.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:snya/theme/app_theme.dart';
import 'package:snya/widgets/app_sheet.dart';

/// Settings → General → External Connectors: OAuth and Personal Access Token
/// connections for external services (such as GitHub) used by Persona skills.
class ConnectorsCard extends HookConsumerWidget {
  const ConnectorsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final connectorsAsync = ref.watch(connectorStatusesProvider);
    final busyProvider = useState<String?>(null);

    Future<void> startOAuth(SnConnectorStatus connector) async {
      busyProvider.value = connector.provider;
      try {
        final start = await ref
            .read(personalityApiProvider)
            .startConnectorOAuth(connector.provider);
        final url = start.authorizationUrl.trim();
        if (url.isEmpty) {
          throw PersonalityException('connectorMissingAuthUrl'.tr());
        }
        final launched = await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        );
        if (!launched) {
          throw PersonalityException('serverOAuthLaunchFailed'.tr());
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('serverOAuthBrowserOpened'.tr())),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) busyProvider.value = null;
      }
    }

    Future<void> connectToken(SnConnectorStatus connector) async {
      final saved = await showAppSheet<bool>(
        context,
        title: 'connectorTokenSheetTitle'.tr(
          namedArgs: {'name': connector.displayName},
        ),
        heightFactor: 0.56,
        scrollable: false,
        builder: (_) => _ConnectorTokenSheet(connector: connector),
      );
      if (saved == true) {
        ref.invalidate(connectorStatusesProvider);
      }
    }

    Future<void> disconnect(SnConnectorStatus connector) async {
      final confirmed = await showConfirmSheet(
        context,
        title: 'connectorDisconnectTitle'.tr(
          namedArgs: {'name': connector.displayName},
        ),
        message: connector.broker.isNotEmpty
            ? 'connectorDisconnectBrokeredMessage'.tr(
                namedArgs: {'name': connector.displayName},
              )
            : 'connectorDisconnectMessage'.tr(
                namedArgs: {'name': connector.displayName},
              ),
        confirmLabel: 'disconnect'.tr(),
        isDanger: true,
      );
      if (!confirmed || !context.mounted) return;
      busyProvider.value = connector.provider;
      try {
        await ref
            .read(personalityApiProvider)
            .disconnectConnector(connector.provider);
        ref.invalidate(connectorStatusesProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('settingsSaved'.tr())));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) busyProvider.value = null;
      }
    }

    Widget body() {
      if (connectorsAsync.isLoading && !connectorsAsync.hasValue) {
        return const Padding(
          padding: EdgeInsets.all(SolSpace.xl),
          child: Center(
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      if (connectorsAsync.hasError && !connectorsAsync.hasValue) {
        return ListTile(
          leading: Icon(
            Symbols.error_rounded,
            color: theme.colorScheme.error,
          ),
          title: Text(
            personalityErrorMessage(connectorsAsync.error!),
            style: theme.textTheme.bodySmall,
          ),
          trailing: TextButton(
            onPressed: () => ref.invalidate(connectorStatusesProvider),
            child: Text('retry'.tr()),
          ),
        );
      }
      final items = connectorsAsync.value ?? const <SnConnectorStatus>[];
      if (items.isEmpty) {
        return Padding(
          padding: const EdgeInsets.all(SolSpace.card),
          child: Text(
            'connectorsEmpty'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        );
      }
      return Column(
        children: [
          for (final connector in items)
            _ConnectorTile(
              connector: connector,
              busy: busyProvider.value == connector.provider,
              onRefresh: () => ref.invalidate(connectorStatusesProvider),
              onOAuth: () => startOAuth(connector),
              onToken: () => connectToken(connector),
              onDisconnect: () => disconnect(connector),
            ),
        ],
      );
    }

    return Card(margin: EdgeInsets.zero, child: body());
  }
}

class _ConnectorTile extends StatelessWidget {
  const _ConnectorTile({
    required this.connector,
    required this.busy,
    required this.onRefresh,
    required this.onOAuth,
    required this.onToken,
    required this.onDisconnect,
  });

  final SnConnectorStatus connector;
  final bool busy;
  final VoidCallback onRefresh;
  final VoidCallback onOAuth;
  final VoidCallback onToken;
  final VoidCallback onDisconnect;

  String _subtitle() {
    if (!connector.configured && !connector.connected) {
      return 'connectorNotConfigured'.tr();
    }
    if (connector.needsReauth) {
      return 'connectorNeedsReauth'.tr();
    }
    if (connector.connected) {
      final parts = <String>[];
      if (connector.username.isNotEmpty) {
        parts.add('@${connector.username}');
      } else {
        parts.add('connectorConnected'.tr());
      }
      if (connector.broker.isNotEmpty) {
        parts.add('connectorManagedBySolar'.tr());
      }
      if (connector.scopes.isNotEmpty) {
        parts.add(connector.scopes.join(', '));
      }
      return parts.join(' · ');
    }
    return 'connectorDisconnected'.tr();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canOAuth = connector.oauthAvailable && connector.configured;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: SolSpace.card,
        vertical: SolSpace.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SolSpace.sm,
        children: [
          Row(
            children: [
              Icon(
                connector.connected
                    ? Symbols.link_rounded
                    : Symbols.link_off_rounded,
                color: connector.connected
                    ? scheme.primary
                    : (connector.needsReauth
                          ? scheme.error
                          : scheme.onSurfaceVariant),
              ),
              const Gap(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      connector.displayName,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      _subtitle(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: connector.needsReauth
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'refresh'.tr(),
                icon: const Icon(Symbols.refresh_rounded, size: 20),
                onPressed: busy ? null : onRefresh,
              ),
            ],
          ),
          Wrap(
            spacing: SolSpace.sm,
            runSpacing: SolSpace.xs,
            children: [
              if (canOAuth && (!connector.connected || connector.needsReauth))
                FilledButton.tonal(
                  onPressed: busy ? null : onOAuth,
                  child: Text(
                    connector.needsReauth ? 'reconnect'.tr() : 'connect'.tr(),
                  ),
                ),
              OutlinedButton(
                onPressed: busy ? null : onToken,
                child: Text('connectorUseToken'.tr()),
              ),
              if (connector.connected)
                TextButton(
                  onPressed: busy ? null : onDisconnect,
                  child: Text('disconnect'.tr()),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConnectorTokenSheet extends HookConsumerWidget {
  const _ConnectorTokenSheet({required this.connector});

  final SnConnectorStatus connector;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tokenController = useTextEditingController();
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> save() async {
      if (busy.value) return;
      final token = tokenController.text.trim();
      if (token.isEmpty) {
        error.value = 'connectorTokenRequired'.tr();
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        await ref
            .read(personalityApiProvider)
            .connectConnectorWithToken(connector.provider, token: token);
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        error.value = personalityErrorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(false),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value ? null : save,
          child: busy.value
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('connect'.tr()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.md,
        children: [
          Text(
            'connectorTokenNote'.tr(namedArgs: {'name': connector.displayName}),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          TextField(
            controller: tokenController,
            enabled: !busy.value,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'connectorTokenLabel'.tr(),
            ),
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
    );
  }
}
