import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/console_models.dart';
import 'package:persynth/personality/personality_network.dart';

/// The account's personalization consent (`GET/PUT /persona/profiles/personalization`).
final personalizationPreferenceProvider =
    FutureProvider.autoDispose<SnPersonalizationPreference>((ref) {
      return ref.watch(personalityApiProvider).personalizationPreference();
    });

/// The providers visible to this account, system and user-owned alike.
final aiProvidersProvider = FutureProvider.autoDispose<List<SnAiProvider>>((
  ref,
) {
  return ref.watch(personalityApiProvider).listAiProviders();
});

/// The built-in providers that accept bring-your-own-key credentials.
final byokPresetsProvider = FutureProvider.autoDispose<List<SnByokPreset>>((
  ref,
) {
  return ref.watch(personalityApiProvider).byokPresets();
});

/// The API keys this account has stored for built-in BYOK providers.
final byokCredentialsProvider =
    FutureProvider.autoDispose<List<SnByokCredential>>((ref) {
      return ref.watch(personalityApiProvider).byokCredentials();
    });

/// Preview templates and available models for connecting a local coding agent,
/// read before minting a scoped credential.
final localAgentSetupGuideProvider =
    FutureProvider.autoDispose<SnLocalAgentSetupGuide>((ref) {
      return ref.watch(personalityApiProvider).localAgentSetupGuide();
    });

/// One agent's durable memories, narrowed by a search phrase.
@immutable
class SnMemoriesQuery {
  const SnMemoriesQuery({
    required this.agentId,
    this.query = '',
    this.limit = 50,
  });

  final String agentId;
  final String query;
  final int limit;

  @override
  bool operator ==(Object other) =>
      other is SnMemoriesQuery &&
      other.agentId == agentId &&
      other.query == query &&
      other.limit == limit;

  @override
  int get hashCode => Object.hash(agentId, query, limit);
}

final agentMemoriesProvider = FutureProvider.autoDispose
    .family<List<SnAgentMemory>, SnMemoriesQuery>((ref, query) {
      return ref
          .watch(personalityApiProvider)
          .listAgentMemories(
            query.agentId,
            query: query.query,
            limit: query.limit,
          );
    });

/// Cost over time for the selected ledger window and filters.
final billingTimeseriesProvider = FutureProvider.autoDispose
    .family<SnBillingTimeseries, SnBillingTimeseriesQuery>((ref, query) {
      return ref.watch(personalityApiProvider).billingLedgerTimeseries(query);
    });
