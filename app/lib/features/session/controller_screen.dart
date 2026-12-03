import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';
import 'protocol.dart';
import 'remote_session.dart';

/// Controller viewer: live screen, touch/swipe mapping, navigation and tools.
class ControllerScreen extends StatefulWidget {
  const ControllerScreen({super.key, required this.session});
  final RemoteSession session;
  @override
  State<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends State<ControllerScreen> {
  RemoteSession get s => widget.session;
  Offset? _panStart, _panLast;
  DateTime? _panStartAt;
  Size _viewSize = Size.zero;

  @override
  void dispose() {
    s.dispose(); // ends the session if still open and releases the renderer
    super.dispose();
  }

  Offset? _map(Offset local) => mapToRemote(local, _viewSize, s.videoSize);

  Future<void> _confirmEnd() async {
    await s.end('user_ended');
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => PopScope(
        canPop: s.phase == SessionPhase.ended,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmEnd();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Column(children: [
              _topBar(context),
              Expanded(child: _viewer(context)),
              if (s.phase == SessionPhase.connected) _toolbar(context),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final st = s.remoteStatus;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.peerName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
            Text(
              switch (s.phase) {
                SessionPhase.waitingApproval => 'Waiting for approval on the device…',
                SessionPhase.connecting => 'Connecting securely…',
                SessionPhase.connected => st == null
                    ? 'Connected · end-to-end encrypted'
                    : 'Battery ${st.batteryLevel}%${st.charging ? ' ⚡' : ''} · ${st.network}',
                SessionPhase.reconnecting => 'Reconnecting…',
                SessionPhase.ended => 'Session ended',
              },
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ]),
        ),
        if (s.phase == SessionPhase.connected)
          QualityIndicator(
            quality: s.quality,
            relayed: s.relayed,
            label: s.rttMs == null ? null : '${s.rttMs!.round()} ms · ${s.relayed ? 'Relayed' : 'Direct'}',
          ),
        const SizedBox(width: 8),
        if (s.phase != SessionPhase.ended)
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: MdobColors.red, minimumSize: const Size(0, 40)),
            onPressed: _confirmEnd,
            icon: const Icon(Icons.call_end, size: 18),
            label: const Text('End'),
          ),
      ]),
    );
  }

  Widget _viewer(BuildContext context) {
    if (s.phase == SessionPhase.ended) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.link_off, color: Colors.white54, size: 56),
            const SizedBox(height: 12),
            Text(s.error ?? _reasonText(s.endReason), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
          ]),
        ),
      );
    }
    if (s.phase != SessionPhase.connected && s.phase != SessionPhase.reconnecting) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(builder: (context, c) {
      _viewSize = Size(c.maxWidth, c.maxHeight);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final p = _map(d.localPosition);
          if (p != null) s.send(ControlMessage.tap(p));
        },
        onLongPressStart: (d) {
          final p = _map(d.localPosition);
          if (p != null) s.send(ControlMessage.longPress(p));
        },
        onPanStart: (d) {
          _panStart = d.localPosition;
          _panLast = d.localPosition;
          _panStartAt = DateTime.now();
        },
        onPanUpdate: (d) => _panLast = d.localPosition,
        onPanEnd: (_) {
          final a = _panStart == null ? null : _map(_panStart!);
          final b = _panLast == null ? null : _map(_panLast!);
          if (a != null && b != null) {
            final ms = DateTime.now().difference(_panStartAt!).inMilliseconds.clamp(80, 2000);
            s.send(ControlMessage.swipe(a, b, ms));
          }
          _panStart = _panLast = null;
        },
        child: Stack(children: [
          Positioned.fill(child: RTCVideoView(s.renderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain)),
          if (s.phase == SessionPhase.reconnecting)
            const Positioned.fill(child: ColoredBox(color: Colors.black54, child: Center(child: CircularProgressIndicator()))),
        ]),
      );
    });
  }

  String _reasonText(String? r) => switch (r) {
        'declined' => 'The device owner declined the session.',
        'emergency_stop' => 'The device owner stopped the session.',
        'access_revoked' => 'Access to this device was revoked.',
        'network_lost' => 'The connection was lost.',
        _ => 'The session has ended.',
      };

  Widget _toolbar(BuildContext context) {
    Widget b(IconData i, String label, VoidCallback onTap) => Expanded(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: MdobSpace.touch + 8,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(i, color: Colors.white),
                const SizedBox(height: 2),
                Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
            ),
          ),
        );
    return Container(
      color: MdobColors.navy,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(children: [
        b(Icons.arrow_back, 'Back', () => s.send(ControlMessage.nav('back'))),
        b(Icons.circle_outlined, 'Home', () => s.send(ControlMessage.nav('home'))),
        b(Icons.crop_square, 'Recents', () => s.send(ControlMessage.nav('recents'))),
        b(Icons.keyboard, 'Type', () => _keyboard(context)),
        b(Icons.apps, 'Apps', () => _apps(context)),
        b(Icons.more_horiz, 'More', () => _more(context)),
      ]),
    );
  }

  Future<void> _keyboard(BuildContext context) async {
    final ctl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Tap a text field on the remote screen first, then type here.'),
          const SizedBox(height: 12),
          TextField(
            controller: ctl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Text to type'),
            onSubmitted: (v) {
              s.send(ControlMessage.text(v));
              ctl.clear();
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: () => s.send(ControlMessage.text('', mode: 'backspace')), icon: const Icon(Icons.backspace_outlined), label: const Text('Delete'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(onPressed: () => s.send(ControlMessage.text('', mode: 'enter')), icon: const Icon(Icons.keyboard_return), label: const Text('Enter'))),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: () {
                  s.send(ControlMessage.text(ctl.text));
                  ctl.clear();
                },
                child: const Text('Send'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _apps(BuildContext context) async {
    s.send(ControlMessage.requestApps());
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (ctx, scroll) => ListenableBuilder(
          listenable: s,
          builder: (ctx, _) => s.remoteApps.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : ListView(controller: scroll, children: [
                  const ListTile(title: Text('Open an app on the remote device', style: TextStyle(fontWeight: FontWeight.w700))),
                  for (final a in s.remoteApps)
                    ListTile(
                      leading: const Icon(Icons.android),
                      title: Text(a.label),
                      subtitle: Text(a.packageName, style: const TextStyle(fontSize: 11)),
                      onTap: () {
                        s.send(ControlMessage.launch(a.packageName));
                        Navigator.pop(ctx);
                      },
                    ),
                ]),
        ),
      ),
    );
  }

  Future<void> _more(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListenableBuilder(
          listenable: s,
          builder: (ctx, _) => ListView(shrinkWrap: true, children: [
            ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: const Text('Open notification shade'),
              onTap: () {
                s.send(ControlMessage.nav('notifications'));
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Quick settings'),
              onTap: () {
                s.send(ControlMessage.nav('quick_settings'));
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Lock remote screen'),
              onTap: () {
                s.send(ControlMessage.nav('lock'));
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: const Text('Send a file'),
              onTap: () async {
                Navigator.pop(ctx);
                await pickAndSend(context, s);
              },
            ),
            ListTile(
              leading: const Icon(Icons.mark_chat_unread_outlined),
              title: Text('Shared notifications (${s.notifications.length})'),
              subtitle: const Text('Only if the owner turned sharing on'),
              onTap: () {
                Navigator.pop(ctx);
                _notifications(context);
              },
            ),
          ]),
        ),
      ),
    );
  }

  void _notifications(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: s,
        builder: (ctx, _) => s.notifications.isEmpty
            ? const Padding(padding: EdgeInsets.all(32), child: Text('No notifications shared yet.'))
            : ListView(children: [
                for (final n in s.notifications)
                  ListTile(
                    leading: const Icon(Icons.notifications),
                    title: Text('${n.appName}: ${n.title}'),
                    subtitle: Text(n.text),
                  ),
              ]),
      ),
    );
  }
}

/// Picks a file and streams it to the peer; shows progress in a snackbar.
Future<void> pickAndSend(BuildContext context, RemoteSession s) async {
  final files = await FilePicker.pickFiles();
  if (files.isEmpty) return;
  final f = files.first;
  final path = f.path;
  if (path == null || !context.mounted) return;
  showInfo(context, 'Sending ${f.name}…');
  try {
    await s.sendFile(File(path), f.name);
    if (context.mounted) showInfo(context, 'Sent ${f.name}');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Small list of transfers (used by both screens).
class TransfersList extends StatelessWidget {
  const TransfersList({super.key, required this.session});
  final RemoteSession session;
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final t in session.transfers.values.toList().reversed)
          ListTile(
            dense: true,
            leading: Icon(t.incoming ? Icons.download : Icons.upload),
            title: Text(t.name, overflow: TextOverflow.ellipsis),
            subtitle: t.error != null
                ? Text(t.error!, style: const TextStyle(color: MdobColors.red))
                : t.savedTo != null
                    ? Text(t.incoming ? 'Saved to ${t.savedTo}' : 'Sent')
                    : LinearProgressIndicator(value: t.fraction),
          ),
      ]);
}
