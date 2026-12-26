import 'package:auto_route/auto_route.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:snya/gate/gate_page.dart';
import 'package:snya/screens/conversation_page.dart';
import 'package:snya/screens/settings_page.dart';

part 'router.gr.dart';

/// App router shared by the app shell and providers that need to navigate or
/// present a full-screen challenge without a [BuildContext].
final appRouterProvider = Provider<AppRouter>((ref) => AppRouter());

@AutoRouterConfig()
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes {
    return [
      // The gate is the front door: it hands the user to the conversation as
      // soon as the stored session answers, so the chat is only ever reached
      // with an account behind it.
      AutoRoute(page: GateRoute.page, path: '/', initial: true),
      AutoRoute(page: ConversationRoute.page, path: '/conversation'),
      AutoRoute(page: SettingsRoute.page, path: '/settings'),
    ];
  }
}
