import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/personality_network.dart';

/// SharedPreferences key holding whether per-turn token counts and context
/// diagnostics are shown below assistant bubbles.
const kShowAdvancedDiagnosticsStoreKey = 'persynth_show_advanced_diagnostics';

/// Advanced user preference: when enabled, assistant replies show a compact
/// per-turn token/context footer that opens context diagnostics on tap.
class ShowAdvancedDiagnosticsNotifier extends Notifier<bool> {
  @override
  bool build() {
    return ref.watch(
      sharedPreferencesProvider.select(
        (prefs) => prefs.getBool(kShowAdvancedDiagnosticsStoreKey) ?? false,
      ),
    );
  }

  Future<void> set(bool enabled) async {
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .setBool(kShowAdvancedDiagnosticsStoreKey, enabled);
  }
}

final showAdvancedDiagnosticsProvider =
    NotifierProvider<ShowAdvancedDiagnosticsNotifier, bool>(
      ShowAdvancedDiagnosticsNotifier.new,
    );
