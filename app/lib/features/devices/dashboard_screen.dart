import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/services.dart';
import '../../design_system/brand.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';
import '../session/session_launcher.dart';
import '../../core/platform_info.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  List<Device>? _devices;
  Object? _error;
  StreamSubscription<dynamic>? _sub;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    final rt = context.services.realtime;
    _sub = rt.events.listen((e) {
      if (e.type.startsWith('pairing.') || e.type.startsWith('trust.')) _load();
    });
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await context.services.api.devices();
      if (mounted) {
        setState(() {
          _devices = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    final current = devices?.where((d) => d.isCurrent).firstOrNull;
    final controllable = devices?.where((d) => d.canControl).toList() ?? [];
    final others = devices?.where((d) => !d.isCurrent && !d.canControl).toList() ?? [];
    return Scaffold(
      appBar: AppBar(
        title: const MdobWordmark(compact: true),
        toolbarHeight: 72,
        actions: [
          IconButton(tooltip: 'Settings', onPressed: () => context.push('/settings'), icon: const Icon(Icons.settings_outlined)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _pairSheet(context),
        icon: const Icon(Icons.qr_code_2),
        label: const Text('Pair device'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ResponsiveBody(
          maxWidth: 1000,
          child: ListView(padding: const EdgeInsets.fromLTRB(MdobSpace.md, 0, MdobSpace.md, 120), children: [
            if (_error != null && devices == null)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: InfoBanner(icon: Icons.cloud_off, color: MdobColors.red, text: 'Cannot reach the server: $_error'),
              ),
            if (devices == null && _error == null) const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
            if (current != null) _ThisDeviceCard(device: current),
            if (devices != null) ...[
              SectionTitle('Devices you can control (${controllable.length})'),
              if (controllable.isEmpty)
                const InfoBanner(
                  icon: Icons.add_link,
                  text: 'No devices yet. On the phone you want to control, open dotapp › Pair device › "Show code", '
                      'then scan it from here.',
                ),
              _Grid(children: [for (final d in controllable) DeviceCard(device: d, onRefresh: _load)]),
              if (others.isNotEmpty) ...[
                const SectionTitle('Other devices'),
                _Grid(children: [for (final d in others) DeviceCard(device: d, onRefresh: _load)]),
              ],
            ],
          ]),
        ),
      ),
    );
  }

  void _pairSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(MdobSpace.md, 0, MdobSpace.md, MdobSpace.lg),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.qr_code_scanner)),
              title: const Text('Control another device'),
              subtitle: const Text('Scan the QR code or enter the PIN shown on it'),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/pair/scan');
              },
            ),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.qr_code_2)),
              title: const Text('Let a device control this one'),
              subtitle: Text(PlatformInfo.isIOS ? 'iPhone/iPad: view & assist only (Apple rules)' : 'Shows a one-time QR code and PIN'),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/pair/show');
              },
            ),
          ]),
        ),
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 900 ? 3 : (c.maxWidth > 560 ? 2 : 1);
        final w = (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final ch in children) SizedBox(width: w, child: ch)]);
      });
}

class _ThisDeviceCard extends StatelessWidget {
  const _ThisDeviceCard({required this.device});
  final Device device;
  @override
  Widget build(BuildContext context) {
    final rt = context.services.realtime;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(MdobSpace.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(MdobSpace.radius),
        gradient: const LinearGradient(colors: [MdobColors.blue, Color(0xFF1B3FB8)]),
      ),
      child: Row(children: [
        Icon(device.isAndroid ? Icons.phone_android : Icons.phone_iphone, color: Colors.white, size: 40),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('THIS DEVICE', style: TextStyle(color: Colors.white70, fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w700)),
            Text(device.name, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            Text('${device.model} · ${device.osVersion}', style: const TextStyle(color: Colors.white70)),
          ]),
        ),
        StreamBuilder<bool>(
          stream: rt.connection,
          initialData: rt.isConnected,
          builder: (_, s) => Column(children: [
            StatusDot(online: s.data ?? false, size: 12),
            const SizedBox(height: 4),
            Text((s.data ?? false) ? 'Ready' : 'Offline', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }
}

class DeviceCard extends StatelessWidget {
  const DeviceCard({super.key, required this.device, required this.onRefresh});
  final Device device;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MdobSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
              child: Icon(device.isAndroid ? Icons.phone_android : Icons.phone_iphone, color: cs.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(device.name, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                Text(device.model.isEmpty ? device.osVersion : '${device.model} · ${device.osVersion}',
                    style: t.bodySmall, overflow: TextOverflow.ellipsis),
              ]),
            ),
            StatusDot(online: device.online),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, children: [
            Pill(
              label: device.capabilityLabel,
              color: device.isAndroid ? MdobColors.teal : MdobColors.amber,
              icon: device.isAndroid ? Icons.touch_app : Icons.visibility,
            ),
            Pill(label: device.online ? 'Online' : _lastSeen(device.lastSeenAt), color: device.online ? MdobColors.teal : Colors.grey),
            if (device.controlledByGrantId != null) const Pill(label: 'Can control this phone', color: MdobColors.blue),
          ]),
          if (device.canControl) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => startControllerSession(context, device),
                icon: const Icon(Icons.cast_connected),
                label: Text(device.online ? 'Connect' : 'Connect (device offline)'),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  String _lastSeen(DateTime? t) {
    if (t == null) return 'Never seen';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 60) return 'Seen ${d.inMinutes}m ago';
    if (d.inHours < 48) return 'Seen ${d.inHours}h ago';
    return 'Seen ${d.inDays}d ago';
  }
}
