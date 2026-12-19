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
  initialLocation: kIsWeb ? '/web-login' : '/game',
  observers: [appRouteObserver],
  redirect: (context, state) {
    if (!kIsWeb) return null;
    final path = state.uri.path;
    if (path == '/web-login') return null;
    // Lock button, setup screen, or any page without a login in this page
    // load (e.g. after a refresh) goes back to the blank login page.
    if (path == '/game' || path.startsWith('/vault-setup')) {
      webSessionUnlocked = false;
      return '/web-login';
    }
    if (!webSessionUnlocked) return '/web-login';
    return null;
  },
  routes: [
    GoRoute(
      path: '/web-login',
      builder: (context, state) => const WebLoginScreen(),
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
