import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'navigation_observer.dart';
import '../screens/game_screen.dart';
import '../screens/vault_setup_screen.dart';
import '../screens/vault_home_screen.dart';
import '../screens/chat_screen.dart';
import '../screens/attachment_gallery_screen.dart';
import '../screens/web_login_screen.dart';

final appRouter = GoRouter(
  // On web this is a messages-only client: no game, no setup screen.
  initialLocation: kIsWeb ? '/web-login?auto=1' : '/game',
  observers: [appRouteObserver],
  redirect: (context, state) {
    if (!kIsWeb) return null;
    final path = state.uri.path;
    if (path == '/game' || path.startsWith('/vault-setup')) {
      return '/web-login';
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/web-login',
      builder: (context, state) => WebLoginScreen(
        autoResume: state.uri.queryParameters['auto'] == '1',
      ),
    ),
    GoRoute(
      path: '/game',
      builder: (context, state) => const GameScreen(),
    ),
    GoRoute(
      path: '/vault-setup/:vaultId',
      builder: (context, state) => VaultSetupScreen(
        vaultId: state.pathParameters['vaultId']!,
      ),
    ),
    GoRoute(
      path: '/vault/:vaultId',
      builder: (context, state) {
        final existingSession = !kIsWeb &&
            state.uri.queryParameters['existingSession'] == '1';
        return VaultHomeScreen(
          vaultId: state.pathParameters['vaultId']!,
          existingSession: existingSession,
        );
      },
    ),
    GoRoute(
      path: '/chat/:conversationId',
      builder: (context, state) {
        final conversationId = state.pathParameters['conversationId']!;
        final activeVaultId = state.uri.queryParameters['vaultId'];
        final historyLocked =
            !kIsWeb && state.uri.queryParameters['historyLocked'] == '1';
        return ChatScreen(
          key: ValueKey(
              'chat:$conversationId:${activeVaultId ?? ""}:$historyLocked'),
          conversationId: conversationId,
          activeVaultId: activeVaultId,
          historyLocked: historyLocked,
        );
      },
    ),
    GoRoute(
      path: '/gallery',
      builder: (context, state) => const AttachmentGalleryScreen(),
    ),
  ],
);
