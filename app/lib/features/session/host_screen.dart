import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mdob_remote_native/mdob_remote_native.dart';

import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';
import 'controller_screen.dart';
import 'remote_session.dart';

/// Shown on the REMOTE device while its screen is shared. Always offers a big Stop.
class HostScreen extends StatefulWidget {
  const HostScreen({super.key, required this.session});
  final RemoteSession session;
  @override
  State<HostScreen> createState() => _HostScreenState();
}

class _HostScreenState extends State<HostScreen> {
  RemoteSession get s => widget.session;
  Timer? _clock;
  bool _notifAccess = false;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    RemoteHostApi().getPermissionStatus().then((p) {
      if (mounted) setState(() => _notifAccess = p.notificationAccessEnabled);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _clock?.cancel();
    s.dispose();
    super.dispose();
  }

  String _elapsed() {
    final c = s.connectedAt;
    if (c == null) return '--:--';
    final d = DateTime.now().difference(c);
    return '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final ended = s.phase == SessionPhase.ended;
        return Scaffold(
          appBar: AppBar(title: const Text('Remote session')),
          body: ResponsiveBody(
            maxWidth: 560,
            child: ListView(padding: const EdgeInsets.all(MdobSpace.lg), children: [
              Container(
                padding: const EdgeInsets.all(MdobSpace.lg),
                decoration: BoxDecoration(
                  color: (ended ? Colors.grey : MdobColors.red).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(MdobSpace.radius),
                  border: Border.all(color: ended ? Colors.grey : MdobColors.red, width: 2),
                ),
                child: Column(children: [
                  Icon(ended ? Icons.stop_screen_share : Icons.screen_share, size: 56, color: ended ? Colors.grey : MdobColors.red),
                  const SizedBox(height: 12),
                  Text(
                    ended
                        ? (s.error ?? 'Session ended')
                        : s.phase == SessionPhase.connected
                            ? 'Your screen is shared with\n${s.peerName}'
                            : 'Connecting to ${s.peerName}…',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  if (!ended) ...[
                    const SizedBox(height: 8),
                    Text(_elapsed(), style: const TextStyle(fontSize: 28, fontFeatures: [FontFeature.tabularFigures()])),
                    const SizedBox(height: 4),
                    const Text('They can see your screen and use touch, typing and navigation.', textAlign: TextAlign.center),
                  ],
                ]),
              ),
              const SizedBox(height: 24),
              if (!ended)
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: MdobColors.red, minimumSize: const Size.fromHeight(64)),
                  onPressed: () => s.end('user_ended'),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('Stop sharing now'),
                )
              else
                OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
              const SizedBox(height: 16),
              if (!ended) ...[
                SwitchListTile(
                  value: s.shareNotifications,
                  onChanged: _notifAccess ? s.setShareNotifications : null,
                  title: const Text('Share my notifications'),
                  subtitle: Text(_notifAccess
                      ? 'Only during this session. Nothing is stored.'
                      : 'Turn on Notification access in Settings › Permissions first.'),
                ),
                ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: const Text('Send a file to the controller'),
                  onTap: () => pickAndSend(context, s),
                ),
              ],
              TransfersList(session: s),
              const SizedBox(height: 16),
              const InfoBanner(
                icon: Icons.shield_outlined,
                text: 'You can also stop the session from the red "End session" button on top of any app, '
                    'or from the notification.',
              ),
            ]),
          ),
        );
      },
    );
  }
}
