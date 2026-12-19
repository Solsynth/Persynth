import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:persynth/personality/agent_extensions.dart';
import 'package:persynth/personality/personality_network.dart';

/// Pending questions/approvals and unread notifications for the signed-in
/// account. Invalidated after any answer, decision or read acknowledgement.
final agentInboxProvider = FutureProvider.autoDispose<SnAgentInbox>((ref) {
  return ref.watch(personalityApiProvider).listAgentInbox();
});

/// The account's notification delivery preference.
final notificationPreferenceProvider =
    FutureProvider.autoDispose<SnNotificationPreference>((ref) {
      return ref.watch(personalityApiProvider).notificationPreference();
    });

/// The account's paired user compute nodes.
final computeNodesProvider = FutureProvider.autoDispose<List<SnComputeNode>>((
  ref,
) {
  return ref.watch(personalityApiProvider).listComputeNodes();
});

/// The account's preferred compute node, when one is pinned.
final computePreferenceProvider =
    FutureProvider.autoDispose<SnComputePreference>((ref) {
      return ref.watch(personalityApiProvider).computePreference();
    });

/// Context diagnostics for one conversation, read on demand from the composer
/// context readout.
final conversationContextProvider = FutureProvider.autoDispose
    .family<SnConversationContext, String>((ref, conversationId) {
      return ref
          .watch(personalityApiProvider)
          .conversationContext(conversationId);
    });

/// Connection status of the account's server-side Solar Network OAuth token.
final solarOAuthStatusProvider =
    FutureProvider.autoDispose<SnSolarOAuthStatus>((ref) {
      return ref.watch(personalityApiProvider).solarOAuthStatus();
    });

/// Account-level write-tool approval policy (`always_ask`, `auto_review`,
/// `always_allow`) and per-skill overrides.
final toolApprovalPreferenceProvider =
    FutureProvider.autoDispose<SnToolApprovalPreference>((ref) {
      return ref.watch(personalityApiProvider).toolApprovalPreference();
    });
