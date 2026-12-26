import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/console_models.dart';
import 'package:persynth/personality/knowledge_models.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/personality_service.dart';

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

/// The account's knowledge bases, newest first as the server returns them.
final knowledgeBasesProvider =
    FutureProvider.autoDispose<List<SnKnowledgeBase>>((ref) {
      return ref.watch(personalityApiProvider).listKnowledgeBases();
    });

/// One knowledge base's sources with their current ingest status.
final knowledgeSourcesProvider = FutureProvider.autoDispose
    .family<List<SnKnowledgeSource>, String>((ref, kbId) {
      return ref.watch(personalityApiProvider).listKnowledgeSources(kbId);
    });

/// One source with its immutable version history.
final knowledgeSourceDetailProvider = FutureProvider.autoDispose
    .family<SnKnowledgeSourceDetail, (String, String)>((ref, ids) {
      return ref
          .watch(personalityApiProvider)
          .getKnowledgeSource(ids.$1, ids.$2);
    });

/// The account's Solar Drive files offered as knowledge sources. Folders and
/// entries without a media type are left out; the knowledge server decides
/// whether a particular file is indexable.
final knowledgeDriveFilesProvider = FutureProvider.autoDispose
    .family<List<PersonalityDriveFile>, String>((ref, query) async {
      final files = await ref
          .watch(personalityCoreServiceProvider)
          .listDriveFiles(
            driveBaseUrl: ref.watch(personalityDriveBaseUrlProvider),
            query: query.isEmpty ? null : query,
            take: 60,
          );
      return [
        for (final file in files)
          if (file.mimeType.trim().isNotEmpty) file,
      ];
    });
