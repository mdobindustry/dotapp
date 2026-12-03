import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/crypto.dart';
import '../../core/models.dart';
import '../../core/services.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';
import '../../core/platform_info.dart';

/// Shown on the device that will BE controlled. Displays a one-time QR code + PIN,
/// then asks the owner to approve the controller after comparing a 6-digit code.
class ShowCodeScreen extends StatefulWidget {
  const ShowCodeScreen({super.key});
  @override
  State<ShowCodeScreen> createState() => _ShowCodeScreenState();
}

class _ShowCodeScreenState extends State<ShowCodeScreen> {
  Map<String, dynamic>? _pairing;
  DateTime? _expires;
  Timer? _tick;
  StreamSubscription<dynamic>? _sub;
  bool _dialogOpen = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _create();
    _sub = context.services.realtime.events.listen((e) {
      if (e.type == 'pairing.claimed' && e.data['pairing_id'] == _pairing?['pairing_id']) {
        _onClaimed(Peer.fromJson(e.data['controller'] as Map<String, dynamic>));
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      setState(() {});
      // Fallback polling if the realtime connection is down.
      final id = _pairing?['pairing_id'] as String?;
      if (id != null && !_dialogOpen && DateTime.now().second % 4 == 0 && !context.services.realtime.isConnected) {
        try {
          final p = await context.services.api.getPairing(id);
          if (p['status'] == 'claimed' && p['controller'] != null) {
            _onClaimed(Peer.fromJson(p['controller'] as Map<String, dynamic>));
          }
        } catch (_) {}
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _create() async {
    try {
      final p = await context.services.api.createPairing();
      setState(() {
        _pairing = p;
        _expires = DateTime.parse(p['expires_at'] as String).toLocal();
        _error = null;
      });
    } catch (e) {
      setState(() => _error = e);
    }
  }

  Future<void> _onClaimed(Peer controller) async {
    if (_dialogOpen || !mounted) return;
    _dialogOpen = true;
    final s = context.services;
    final id = _pairing!['pairing_id'] as String;
    final myKey = await s.key.publicKey();
    final sas = computeSas(myKey, controller.publicKey, id);
    if (!mounted) return;
    final approved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.security, color: MdobColors.amber, size: 40),
        title: const Text('Allow remote access?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('"${controller.name}" (${controller.model.isEmpty ? controller.platform : controller.model}) '
              '${controller.ownerName.isNotEmpty ? 'of ${controller.ownerName} ' : ''}wants permission to request remote sessions with this device.'),
          const SizedBox(height: 16),
          const Text('Check that BOTH devices show this code:'),
          const SizedBox(height: 8),
          Center(
            child: Text(sas.replaceAllMapped(RegExp(r'(\d{3})(\d{3})'), (m) => '${m[1]} ${m[2]}'),
                style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: 4)),
          ),
          const SizedBox(height: 12),
          const Text('Every session will still need your approval on this device. You can revoke access any time in Settings.',
              style: TextStyle(fontSize: 13)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Codes differ / Deny')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Codes match — Allow')),
        ],
      ),
    );
    try {
      if (approved == true) {
        await s.api.approvePairing(id, controller.deviceId);
        await s.store.pinKey(controller.deviceId, controller.publicKey);
        if (mounted) {
          showInfo(context, '${controller.name} paired');
          Navigator.of(context).pop();
        }
      } else {
        await s.api.rejectPairing(id);
        if (mounted) Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _pairing;
    final left = _expires?.difference(DateTime.now());
    final expired = left != null && left.isNegative;
    final pin = (p?['pin'] as String?) ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Pair this device')),
      body: ResponsiveBody(
        maxWidth: 520,
        child: ListView(padding: const EdgeInsets.all(MdobSpace.lg), children: [
          if (PlatformInfo.isIOS)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: InfoBanner(
                icon: Icons.info_outline,
                color: MdobColors.amber,
                text: 'On iPhone and iPad, Apple allows screen viewing and guidance only. Remote touch control is not possible.',
              ),
            ),
          const Text('On the other device, open MDOB Remote Access › Pair device › "Control another device" and scan this code.',
              textAlign: TextAlign.center),
          const SizedBox(height: 24),
          if (_error != null) InfoBanner(icon: Icons.error_outline, color: MdobColors.red, text: '$_error'),
          if (p == null && _error == null) const Center(child: CircularProgressIndicator()),
          if (p != null)
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
                child: Opacity(
                  opacity: expired ? 0.15 : 1,
                  child: QrImageView(data: p['qr_payload'] as String, size: 240, backgroundColor: Colors.white),
                ),
              ),
            ),
          if (p != null) ...[
            const SizedBox(height: 24),
            const Text('Or enter this PIN', textAlign: TextAlign.center),
            const SizedBox(height: 4),
            SelectableText('${pin.substring(0, 4)} ${pin.substring(4)}',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 4)),
            const SizedBox(height: 8),
            Text(expired ? 'Code expired' : 'Expires in ${left!.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                textAlign: TextAlign.center, style: TextStyle(color: expired ? MdobColors.red : null)),
            const SizedBox(height: 16),
            if (expired) FilledButton(onPressed: _create, child: const Text('New code')),
            const SizedBox(height: 8),
            const InfoBanner(
              icon: Icons.lock_outline,
              text: 'This code works once and only for 5 minutes. Only show it to devices you own or trust.',
            ),
          ],
        ]),
      ),
    );
  }
}
