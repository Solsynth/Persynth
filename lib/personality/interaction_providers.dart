import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:snya/personality/agent_extensions.dart';
import 'package:snya/personality/personality_network.dart';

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

/// Context diagnostics for one conversation, read on demand from the composer
/// context readout.
final conversationContextProvider = FutureProvider.autoDispose
    .family<SnConversationContext, String>((ref, conversationId) {
      return ref
          .watch(personalityApiProvider)
          .conversationContext(conversationId);
    });

/// Connection status of the account's server-side Solar Network OAuth token.
final solarOAuthStatusProvider = FutureProvider.autoDispose<SnSolarOAuthStatus>(
  (ref) {
    return ref.watch(personalityApiProvider).solarOAuthStatus();
  },
);

/// Account-level write-tool approval policy (`always_ask`, `auto_review`,
/// `always_allow`) and per-skill overrides.
final toolApprovalPreferenceProvider =
    FutureProvider.autoDispose<SnToolApprovalPreference>((ref) {
      return ref.watch(personalityApiProvider).toolApprovalPreference();
    });

/// Connection status of external service connectors (e.g. GitHub).
final connectorStatusesProvider =
    FutureProvider.autoDispose<List<SnConnectorStatus>>((ref) {
      return ref.watch(personalityApiProvider).listConnectorStatuses();
    });
