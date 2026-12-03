import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/services.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';

final _fmt = DateFormat('d MMM y, HH:mm');

class TrustScreen extends StatefulWidget {
  const TrustScreen({super.key});
  @override
  State<TrustScreen> createState() => _TrustScreenState();
}

class _TrustScreenState extends State<TrustScreen> {
  late Future<List<TrustGrant>> _f = context.services.api.trust();

  Future<void> _revoke(TrustGrant g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke access?'),
        content: Text(g.direction == 'controlled_by'
            ? '"${g.peerName}" will no longer be able to request sessions with this device. Any active session ends now.'
            : 'This device will no longer be able to connect to "${g.peerName}".'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: MdobColors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Revoke')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final s = context.services;
    try {
      await s.api.revokeTrust(g.id);
      await s.store.unpinKey(g.peerDeviceId);
      setState(() => _f = s.api.trust());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Trusted devices')),
        body: ResponsiveBody(
          child: FutureBuilder<List<TrustGrant>>(
            future: _f,
            builder: (context, snap) {
              if (snap.hasError) return Center(child: Text('${snap.error}'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final grants = snap.data!;
              final incoming = grants.where((g) => g.direction == 'controlled_by').toList();
              final outgoing = grants.where((g) => g.direction == 'can_control').toList();
              Widget tile(TrustGrant g) => Card(
                    child: ListTile(
                      leading: Icon(g.peerPlatform == 'android' ? Icons.phone_android : Icons.phone_iphone),
                      title: Text(g.peerName),
                      subtitle: Text('Paired ${_fmt.format(g.createdAt.toLocal())}'),
                      trailing: TextButton(
                        onPressed: () => _revoke(g),
                        child: const Text('Revoke', style: TextStyle(color: MdobColors.red)),
                      ),
                    ),
                  );
              return ListView(padding: const EdgeInsets.all(MdobSpace.md), children: [
                const SectionTitle('Can control this device'),
                if (incoming.isEmpty) const Text('Nobody. This device cannot be accessed remotely.'),
                for (final g in incoming) Padding(padding: const EdgeInsets.only(bottom: 8), child: tile(g)),
                const SectionTitle('This device can control'),
                if (outgoing.isEmpty) const Text('No devices.'),
                for (final g in outgoing) Padding(padding: const EdgeInsets.only(bottom: 8), child: tile(g)),
              ]);
            },
          ),
        ),
      );
}

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Session history')),
        body: ResponsiveBody(
          child: FutureBuilder<List<SessionRecord>>(
            future: context.services.api.sessions(),
            builder: (context, snap) {
              if (snap.hasError) return Center(child: Text('${snap.error}'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              if (snap.data!.isEmpty) return const Center(child: Text('No sessions yet'));
              return ListView(padding: const EdgeInsets.all(MdobSpace.md), children: [
                for (final r in snap.data!)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(r.role == 'controller' ? Icons.cast : Icons.screen_share),
                      title: Text(r.role == 'controller' ? 'You controlled ${r.remoteName}' : '${r.controllerName} accessed this device'),
                      subtitle: Text('${_fmt.format(r.requestedAt.toLocal())} · ${r.status}'
                          '${r.duration != null ? ' · ${r.duration!.inMinutes}m ${r.duration!.inSeconds % 60}s' : ''}'
                          '${r.endReason != null && r.endReason != r.status ? ' · ${r.endReason}' : ''}'),
                    ),
                  ),
              ]);
            },
          ),
        ),
      );
}

class AuditScreen extends StatelessWidget {
  const AuditScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Security log')),
        body: ResponsiveBody(
          child: FutureBuilder<List<AuditEvent>>(
            future: context.services.api.audit(),
            builder: (context, snap) {
              if (snap.hasError) return Center(child: Text('${snap.error}'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              return ListView(padding: const EdgeInsets.all(MdobSpace.md), children: [
                for (final e in snap.data!)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.shield_outlined),
                    title: Text(e.label),
                    subtitle: Text('${e.deviceName} · ${_fmt.format(e.createdAt.toLocal())}'),
                  ),
              ]);
            },
          ),
        ),
      );
}
