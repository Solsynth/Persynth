import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:snya/personality/agent_extensions.dart';
import 'package:snya/personality/interaction_providers.dart';
import 'package:snya/screens/server_tools_card.dart';

void main() {
  testWidgets('ServerToolsCard renders OAuth status and approval policy', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          solarOAuthStatusProvider.overrideWith(
            (ref) async => const SnSolarOAuthStatus(
              connected: true,
              configured: true,
              hasRefresh: true,
              scopes: ['*', 'invoice'],
            ),
          ),
          toolApprovalPreferenceProvider.overrideWith(
            (ref) async => const SnToolApprovalPreference(
              accountId: 'acct-1',
              mode: 'auto_review',
              skillModes: {'solar_network': 'always_ask'},
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ServerToolsCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ServerToolsCard), findsOneWidget);
    expect(find.text('disconnect'), findsOneWidget);
    expect(find.text('approvalModeAutoReview'), findsOneWidget);

    // Expand per-skill overrides and verify write skills are listed.
    await tester.tap(find.text('toolApprovalPerSkill'));
    await tester.pumpAndSettle();
    expect(find.text('serverSkillSolarNetwork'), findsOneWidget);
    expect(find.text('serverSkillImage'), findsOneWidget);
    expect(find.text('serverSkillGithub'), findsOneWidget);
    expect(find.text('serverSkillCompute'), findsOneWidget);
    expect(find.text('serverSkillAutoChat'), findsOneWidget);
    expect(find.text('serverSkillAutoPost'), findsOneWidget);
  });

  testWidgets('ServerToolsCard renders reconnect when OAuth needs reauth', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          solarOAuthStatusProvider.overrideWith(
            (ref) async => const SnSolarOAuthStatus(
              connected: false,
              configured: true,
              needsReauth: true,
            ),
          ),
          toolApprovalPreferenceProvider.overrideWith(
            (ref) async => const SnToolApprovalPreference(),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ServerToolsCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('reconnect'), findsOneWidget);
    expect(find.text('approvalModeAlwaysAsk'), findsOneWidget);
  });
}
