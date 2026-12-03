import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mdob_remote_native/mdob_remote_native.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

import '../../core/models.dart';
import '../../core/realtime.dart';
import '../../core/services.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';
import 'remote_session.dart';
import '../../core/platform_info.dart';

/// Controller side: request a session and open the viewer.
Future<void> startControllerSession(BuildContext context, Device d) async {
  try {
    final s = await RemoteSession.startAsController(context.services, d.id, d.name);
    if (context.mounted) await context.push('/session', extra: s);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Listens for incoming session requests anywhere in the app and asks the owner.
class IncomingSessionListener extends StatefulWidget {
  const IncomingSessionListener({super.key, required this.child, required this.navigatorKey});
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  @override
  State<IncomingSessionListener> createState() => _IncomingSessionListenerState();
}

class _IncomingSessionListenerState extends State<IncomingSessionListener> with WidgetsBindingObserver {
  StreamSubscription<RealtimeEvent>? _sub;
  AppServices? _services;
  final Set<String> _handled = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = ServicesScope.of(context);
    if (!identical(s, _services) || _sub == null) {
      _sub?.cancel();
      _services = s;
      if (s.signedIn) {
        _sub = s.realtime.events.listen(_onEvent);
        _checkPending();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkPending();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _checkPending() async {
    final s = _services;
    if (s == null || !s.signedIn) return;
    try {
      final pending = await s.api.sessions(status: 'requested');
      for (final p in pending.where((p) => p.role == 'remote' && p.status == 'requested')) {
        _ask(p.id, p.controllerDeviceId, p.controllerName);
      }
    } catch (_) {}
  }

  void _onEvent(RealtimeEvent e) {
    if (e.type != 'session.requested' || e.sessionId == null) return;
    final c = e.data['controller'] as Map<String, dynamic>? ?? {};
    _ask(e.sessionId!, (c['device_id'] ?? '') as String, (c['name'] ?? 'A paired device') as String);
  }

  Future<void> _ask(String sessionId, String controllerId, String name) async {
    if (!_handled.add(sessionId) || controllerId.isEmpty) return;
    final ctx = widget.navigatorKey.currentContext;
    if (ctx == null) return;
    final s = _services!;
    final status = await RemoteHostApi().getPermissionStatus().catchError((_) => PermissionStatus(
        accessibilityEnabled: false,
        notificationAccessEnabled: false,
        batteryOptimizationIgnored: false,
        restrictedSettingsMayApply: false,
        remoteInputSupported: false,
        sdkInt: 0));
    if (!ctx.mounted) return;
    final ok = await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (dctx) => AlertDialog(
        icon: const Icon(Icons.screen_share, size: 40, color: MdobColors.blue),
        title: const Text('Remote session request'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('"$name" wants to view${PlatformInfo.isAndroid ? ' and control' : ''} this device.'),
          const SizedBox(height: 12),
          if (PlatformInfo.isAndroid && !status.accessibilityEnabled)
            const InfoBanner(
              icon: Icons.touch_app,
              color: MdobColors.amber,
              text: 'Remote touch is OFF (Accessibility service not enabled). The controller will only see the screen. '
                  'Enable it in Settings › Permissions.',
            ),
          const SizedBox(height: 8),
          Text(
            PlatformInfo.isAndroid
                ? 'Android will ask you to confirm screen sharing. A red border and an "End session" button stay on screen the whole time.'
                : 'You will be asked to start screen broadcast. iOS shows a red indicator while sharing.',
            style: const TextStyle(fontSize: 13),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Decline')),
          FilledButton(onPressed: () => Navigator.pop(dctx, true), child: const Text('Allow')),
        ],
      ),
    );
    if (ok != true) {
      await s.api.declineSession(sessionId).catchError((_) {});
      return;
    }
    // Android 13+: the "screen is shared" notification needs this permission to be visible.
    if (PlatformInfo.isAndroid) await ph.Permission.notification.request();
    final session = await RemoteSession.acceptAsRemote(s, sessionId, controllerId, name);
    if (session.phase == SessionPhase.ended) {
      final c2 = widget.navigatorKey.currentContext;
      if (c2 != null && c2.mounted) showError(c2, session.error ?? 'Session could not start');
      return;
    }
    final c3 = widget.navigatorKey.currentContext;
    if (c3 != null && c3.mounted) GoRouter.of(c3).push('/hosting', extra: session);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
