import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/router.dart';
import 'core/theme.dart';
import 'services/auth_service.dart';
import 'services/notification_service.dart';
import 'services/vault_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Web: keep routing in memory so the address bar never shows vault or
  // conversation ids (it stays at the site root, history gets no entries).
  if (kIsWeb) setUrlStrategy(null);

  // Lock to portrait orientation
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Load environment variables
  await dotenv.load(fileName: '.env');

  // Initialize Supabase
  await Supabase.initialize(
    url: dotenv.env['SUPABASE_URL'] ?? '',
    anonKey: dotenv.env['SUPABASE_ANON_KEY'] ?? '',
    authOptions: const FlutterAuthClientOptions(
      authFlowType: AuthFlowType.pkce,
    ),
  );

  // Ensure anonymous auth
  final authService = AuthService();
  try {
    await authService.ensureAnonymousAuth();
    debugPrint('Current auth user: ${authService.currentUserId}');
  } catch (e, st) {
    debugPrint('Anonymous auth failed: $e');
    debugPrint('$st');
  }

  // Initialize default vault for the user (not on the messages-only web client)
  final vaultService = VaultService();
  if (!kIsWeb) try {
    await vaultService.initDefaultVault();
  } catch (e, st) {
    debugPrint('Default vault init failed: $e');
    debugPrint('$st');
  }

  // Initialize push notifications & FCM token sync (mobile only)
  if (!kIsWeb) try {
    await NotificationService().initialize();
  } catch (e, st) {
    debugPrint('NotificationService init failed: $e');
    debugPrint('$st');
  }

  runApp(const BoomYouApp());
}

class BoomYouApp extends StatefulWidget {
  const BoomYouApp({super.key});

  @override
  State<BoomYouApp> createState() => _BoomYouAppState();
}

class _BoomYouAppState extends State<BoomYouApp> {
  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: kIsWeb ? 'diger' : 'BoomYou',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      routerConfig: appRouter,
    );
  }
}
