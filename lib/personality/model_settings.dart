import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/personality_network.dart';

/// SharedPreferences key holding the model selected for the next run.
const kModelSettingStoreKey = 'persynth_model_setting';

/// The model the composer will ask for on the next run.
///
/// Empty means "no override": the server resolves the agent's default model,
/// then the deployment default. A chosen `provider/model` id is sent verbatim
/// and persisted by the server on the thread for later turns.
class ModelSettingNotifier extends Notifier<String> {
  @override
  String build() {
    final stored = ref.watch(
      sharedPreferencesProvider.select(
        (prefs) => prefs.getString(kModelSettingStoreKey),
      ),
    );
    return stored?.trim() ?? '';
  }

  Future<void> set(String model) async {
    final value = model.trim();
    state = value;
    final prefs = ref.read(sharedPreferencesProvider);
    if (value.isEmpty) {
      await prefs.remove(kModelSettingStoreKey);
    } else {
      await prefs.setString(kModelSettingStoreKey, value);
    }
  }
}

final modelSettingProvider = NotifierProvider<ModelSettingNotifier, String>(
  ModelSettingNotifier.new,
);
