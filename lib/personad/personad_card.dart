import 'package:material_ui/material_ui.dart';
import 'package:gap/gap.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart'
    show showSnackBar;
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:snya/personad/personad_client.dart';
import 'package:snya/personad/personad_launcher.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:snya/theme/app_theme.dart';

/// Settings card for the local personad daemon: connection state, pairing
/// approval and the server coordinates it should pair with.
class PersonadCard extends ConsumerStatefulWidget {
  const PersonadCard({super.key});

  @override
  ConsumerState<PersonadCard> createState() => _PersonadCardState();
}

class _PersonadCardState extends ConsumerState<PersonadCard> {
  final _apiBase = TextEditingController();
  final _deviceGrpc = TextEditingController();
  final _deviceName = TextEditingController();
  String? _syncedFor;

  bool _busy = false;

  @override
  void dispose() {
    _apiBase.dispose();
    _deviceGrpc.dispose();
    _deviceName.dispose();
    super.dispose();
  }

  void _syncFields(PersonadProbe probe) {
    final key = '${probe.listen}|${probe.status.deviceId}|${probe.status.apiBase}';
    if (_syncedFor == key) return;
    _syncedFor = key;
    _apiBase.text = probe.status.apiBase;
    _deviceGrpc.text = probe.status.deviceGrpc;
    _deviceName.text = probe.status.deviceName;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) showSnackBar('personad: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveConfig(PersonadProbe probe) => _run(() async {
    await patchPersonadConfig(probe, {
      'api_base': _apiBase.text.trim(),
      'device_grpc': _deviceGrpc.text.trim(),
      'device_name': _deviceName.text.trim(),
    });
    ref.invalidate(personadProbeProvider);
  });

  Future<void> _approvePairing(PersonadProbe probe) => _run(() async {
    final code = probe.status.pairCode.trim();
    if (code.isEmpty) return;
    await approvePersonadPairing(
      ref.read(personalityApiClientProvider),
      code,
    );
    if (mounted) showSnackBar('Pairing approved');
    // The daemon polls every couple of seconds; re-check shortly after.
    await Future<void>.delayed(const Duration(seconds: 3));
    ref.invalidate(personadProbeProvider);
  });

  Future<void> _unpair(PersonadProbe probe) => _run(() async {
    await patchPersonadConfig(probe, {'unpair': true});
    ref.invalidate(personadProbeProvider);
  });

  Future<void> _startDaemon() => _run(() async {
    final started = await startPersonadLocal();
    if (!started) {
      if (mounted) {
        showSnackBar(
          'Could not start personad. Install the binary (or set PERSONAD_BIN) '
          'on desktop, or use the native host on mobile.',
        );
      }
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    ref.invalidate(personadProbeProvider);
  });

  Future<void> _installService() => _run(() async {
    final message = await installPersonadService();
    if (mounted) {
      showSnackBar(message.isEmpty ? 'personad service installed' : message);
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    ref.invalidate(personadProbeProvider);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final probeAsync = ref.watch(personadProbeProvider);
    final probe = probeAsync.value;
    if (probe != null) _syncFields(probe);
    final status = probe?.status;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Local daemon (personad)',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: () => ref.invalidate(personadProbeProvider),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const Gap(4),
            if (probeAsync.isLoading && status == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Checking for a local daemon…',
                  style: theme.textTheme.bodySmall,
                ),
              )
            else if (probe == null || status == null) ...[
              Text(
                'No running personad daemon was found on this device. Start '
                'personad (or install it as a user service) to let this app '
                'use the device as a personal agent.',
                style: theme.textTheme.bodySmall,
              ),
              const Gap(8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : _startDaemon,
                    child: const Text('Start daemon'),
                  ),
                  if (personadServiceInstallSupported)
                    OutlinedButton(
                      onPressed: _busy ? null : _installService,
                      child: const Text('Install background service'),
                    ),
                  OutlinedButton(
                    onPressed: () => ref.invalidate(personadProbeProvider),
                    child: const Text('Check again'),
                  ),
                ],
              ),
            ] else ...[
              Text(
                '${status.deviceName.isEmpty ? 'Unnamed device' : status.deviceName}'
                ' · ${status.connected ? 'connected' : (status.paired ? 'offline' : 'unpaired')}'
                ' · ${status.tools.length} tools',
                style: theme.textTheme.bodyMedium,
              ),
              if (status.deviceId.isNotEmpty)
                Text(
                  'Device ${status.deviceId} · v${status.version}',
                  style: theme.textTheme.bodySmall,
                ),
              if (status.providers.isNotEmpty)
                Text(
                  'Providers: ${status.providers.join(', ')}',
                  style: theme.textTheme.bodySmall,
                ),
              if (status.lastError.isNotEmpty) ...[
                const Gap(4),
                Text(
                  status.lastError,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              if (!status.paired) ...[
                if (status.pairCode.isNotEmpty) ...[
                  const Gap(12),
                  Text('Pairing code', style: theme.textTheme.labelLarge),
                  const Gap(4),
                  SelectableText(
                    status.pairCode,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const Gap(8),
                  Text(
                    'Approve this code with the signed-in account: the daemon '
                    'connects as soon as it is approved.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Gap(8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton(
                      onPressed: _busy ? null : () => _approvePairing(probe),
                      child: const Text('Approve pairing'),
                    ),
                  ),
                ],
                const Gap(12),
                Text('Persona server for the daemon', style: theme.textTheme.labelLarge),
                const Gap(6),
                TextField(
                  controller: _apiBase,
                  decoration: const InputDecoration(
                    labelText: 'API base URL',
                    hintText: 'http://localhost:8090/api',
                  ),
                ),
                const Gap(6),
                TextField(
                  controller: _deviceGrpc,
                  decoration: const InputDecoration(
                    labelText: 'Device gRPC address',
                    hintText: '127.0.0.1:9096',
                  ),
                ),
                const Gap(6),
                TextField(
                  controller: _deviceName,
                  decoration: const InputDecoration(labelText: 'Device name'),
                ),
                const Gap(8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _saveConfig(probe),
                    child: const Text('Save and pair'),
                  ),
                ),
              ] else ...[
                const Gap(8),
                Text(
                  'Requests go through the daemon (${probe.baseUrl}/persona).',
                  style: theme.textTheme.bodySmall,
                ),
                const Gap(8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _unpair(probe),
                    child: const Text('Unpair device'),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
