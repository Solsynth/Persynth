import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/personality/interaction_providers.dart';
import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/theme/app_theme.dart';

/// Settings → Devices: approve an `agentd login` code, see the account's
/// connected compute nodes, prefer one for scheduling and revoke nodes.
class ComputeNodesTab extends HookConsumerWidget {
  const ComputeNodesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final nodesAsync = ref.watch(computeNodesProvider);
    final preference = ref.watch(computePreferenceProvider).value;
    final codeController = useTextEditingController();
    final approving = useState(false);

    Future<void> approve() async {
      final code = codeController.text.trim();
      if (code.isEmpty || approving.value) return;
      approving.value = true;
      try {
        await ref.read(personalityApiProvider).approveComputePairing(code);
        codeController.clear();
        ref.invalidate(computeNodesProvider);
        ref.invalidate(computePreferenceProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('nodePairingApproved'.tr())));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) approving.value = false;
      }
    }

    Future<void> setPreferred(SnComputeNode node, bool preferred) async {
      try {
        await ref
            .read(personalityApiProvider)
            .setComputePreference(preferred ? null : node.id);
        ref.invalidate(computePreferenceProvider);
        ref.invalidate(computeNodesProvider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      }
    }

    Future<void> revoke(SnComputeNode node) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            'revokeNodeConfirmation'.tr(namedArgs: {'name': node.name}),
          ),
          content: Text('revokeNodeDescription'.tr()),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('cancel'.tr()),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('revoke'.tr()),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await ref.read(personalityApiProvider).revokeComputeNode(node.id);
        ref.invalidate(computeNodesProvider);
        ref.invalidate(computePreferenceProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('nodeRevoked'.tr())));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(SolSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SolSpace.xl,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: SolSpace.xs),
            child: Text(
              'computeNodes'.tr(),
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ),
          Text(
            'computeNodesDescription'.tr(),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(SolSpace.card),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'approveNodePairing'.tr(),
                    style: theme.textTheme.titleSmall,
                  ),
                  const Gap(4),
                  Text(
                    'approveNodePairingHint'.tr(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const Gap(12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: codeController,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            hintText: 'nodePairingCode'.tr(),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: SolSpace.lg,
                              vertical: SolSpace.md,
                            ),
                          ),
                          onSubmitted: (_) => approve(),
                        ),
                      ),
                      const Gap(8),
                      FilledButton(
                        onPressed: approving.value ? null : approve,
                        child: Text('approve'.tr()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          nodesAsync.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            ),
            error: (error, _) => Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(SolSpace.card),
                child: Column(
                  children: [
                    Text(
                      personalityErrorMessage(error),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                    const Gap(8),
                    TextButton(
                      onPressed: () => ref.invalidate(computeNodesProvider),
                      child: Text('retry'.tr()),
                    ),
                  ],
                ),
              ),
            ),
            data: (nodes) {
              if (nodes.isEmpty) {
                return Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'noComputeNodes'.tr(),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                );
              }
              return Column(
                spacing: SolSpace.md,
                children: [
                  for (final node in nodes)
                    _ComputeNodeCard(
                      node: node,
                      preferred: preference?.preferredNodeId == node.id,
                      onPreferred: () => setPreferred(
                        node,
                        preference?.preferredNodeId == node.id,
                      ),
                      onRevoke: () => revoke(node),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ComputeNodeCard extends StatelessWidget {
  const _ComputeNodeCard({
    required this.node,
    required this.preferred,
    required this.onPreferred,
    required this.onRevoke,
  });

  final SnComputeNode node;
  final bool preferred;
  final VoidCallback onPreferred;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final platform = [
      if (node.os.isNotEmpty) node.os,
      if (node.arch.isNotEmpty) node.arch,
    ].join(' / ');
    final heartbeat = node.lastHeartbeatAt;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Symbols.computer_rounded,
                  color: node.connected
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const Gap(8),
                Expanded(
                  child: Text(
                    node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (preferred)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Tooltip(
                      message: 'preferredNode'.tr(),
                      child: Icon(
                        Symbols.star_rounded,
                        size: 18,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: preferred
                      ? 'clearPreferredNode'.tr()
                      : 'preferNode'.tr(),
                  onPressed: onPreferred,
                  icon: Icon(
                    preferred
                        ? Symbols.star_rounded
                        : Symbols.star_outline_rounded,
                    size: 20,
                  ),
                ),
                IconButton(
                  tooltip: 'revoke'.tr(),
                  onPressed: onRevoke,
                  icon: const Icon(Symbols.delete_outline_rounded, size: 20),
                ),
              ],
            ),
            const Gap(4),
            Row(
              children: [
                Icon(
                  node.connected ? Icons.circle : Icons.circle_outlined,
                  size: 10,
                  color: node.connected
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const Gap(6),
                Text(
                  node.connected ? 'nodeOnline'.tr() : 'nodeOffline'.tr(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: node.connected
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                ),
                if (platform.isNotEmpty) ...[
                  const Gap(10),
                  Flexible(
                    child: Text(
                      platform,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                ],
                if (node.runtime.isNotEmpty) ...[
                  const Gap(10),
                  Text(node.runtime, style: theme.textTheme.labelSmall),
                ],
              ],
            ),
            if (node.capabilities.isNotEmpty) ...[
              const Gap(8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final capability in node.capabilities)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(capability),
                      labelStyle: theme.textTheme.labelSmall,
                    ),
                ],
              ),
            ],
            const Gap(6),
            Text(
              'concurrencyHeartbeat'.tr(
                namedArgs: {
                  'concurrency': '${node.maxConcurrency}',
                  'heartbeat': heartbeat == null
                      ? 'never'.tr()
                      : _formatHeartbeat(heartbeat),
                },
              ),
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}

String _formatHeartbeat(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
