import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/services.dart';
import 'design_system/theme.dart';
import 'features/auth/code_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/devices/dashboard_screen.dart';
import 'features/pairing/scan_screen.dart';
import 'features/pairing/show_code_screen.dart';
import 'features/session/controller_screen.dart';
import 'features/session/host_screen.dart';
import 'features/session/remote_session.dart';
import 'features/session/session_launcher.dart';
import 'features/settings/lists_screens.dart';
import 'features/settings/permissions_screen.dart';
import 'features/settings/settings_screen.dart';

class MdobApp extends StatefulWidget {
  const MdobApp({super.key, required this.services});
  final AppServices services;
  @override
  State<MdobApp> createState() => _MdobAppState();
}

class _MdobAppState extends State<MdobApp> {
  final _navKey = GlobalKey<NavigatorState>();
  late final GoRouter _router = GoRouter(
    navigatorKey: _navKey,
    refreshListenable: widget.services,
    redirect: (context, state) {
      final atLogin = state.matchedLocation.startsWith('/login');
      if (!widget.services.signedIn) return atLogin ? null : '/login';
      if (atLogin) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(
        path: '/login/code',
        builder: (_, st) {
          final m = st.extra! as Map<String, String>;
          return CodeScreen(challengeId: m['challenge']!, channel: m['channel']!, destination: m['destination']!);
        },
      ),
      GoRoute(path: '/pair/show', builder: (_, _) => const ShowCodeScreen()),
      GoRoute(path: '/pair/scan', builder: (_, _) => const ScanScreen()),
      GoRoute(path: '/session', builder: (_, st) => ControllerScreen(session: st.extra! as RemoteSession)),
      GoRoute(path: '/hosting', builder: (_, st) => HostScreen(session: st.extra! as RemoteSession)),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(path: '/settings/permissions', builder: (_, _) => const PermissionsScreen()),
      GoRoute(path: '/settings/trust', builder: (_, _) => const TrustScreen()),
      GoRoute(path: '/settings/history', builder: (_, _) => const HistoryScreen()),
      GoRoute(path: '/settings/audit', builder: (_, _) => const AuditScreen()),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return ServicesScope(
      services: widget.services,
      child: ListenableBuilder(
        listenable: widget.services,
        builder: (context, _) => MaterialApp.router(
          title: 'MDOB Remote Access',
          debugShowCheckedModeBanner: false,
          theme: mdobTheme(Brightness.light),
          darkTheme: mdobTheme(Brightness.dark),
          themeMode: widget.services.themeMode,
          routerConfig: _router,
          builder: (context, child) => IncomingSessionListener(navigatorKey: _navKey, child: child!),
        ),
      ),
    );
  }
}
