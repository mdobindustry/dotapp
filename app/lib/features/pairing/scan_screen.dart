import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/crypto.dart';
import '../../core/models.dart';
import '../../core/services.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';

/// Shown on the CONTROLLER. Scans the remote's QR (camera used only here) or takes the PIN.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _pin = TextEditingController();
  bool _busy = false;
  bool _usePin = false;
  String? _sas;
  Peer? _remote;
  StreamSubscription<dynamic>? _sub;
  Timer? _poll;

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _claim({String? id, String? secret, String? pin}) async {
    if (_busy || _remote != null) return;
    setState(() => _busy = true);
    final s = context.services;
    try {
      final r = await s.api.claimPairing(pairingId: id, secret: secret, pin: pin);
      final remote = Peer.fromJson(r['remote'] as Map<String, dynamic>);
      final pid = r['pairing_id'] as String;
      final sas = computeSas(remote.publicKey, await s.key.publicKey(), pid);
      setState(() {
        _remote = remote;
        _sas = sas;
      });
      _sub = s.realtime.events.listen((e) {
        if (e.data['pairing_id'] != pid) return;
        if (e.type == 'pairing.approved') _done(true);
        if (e.type == 'pairing.rejected') _done(false);
      });
      _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
        try {
          final p = await s.api.getPairing(pid);
          if (p['status'] == 'approved') _done(true);
          if (p['status'] == 'rejected' || p['status'] == 'expired') _done(false);
        } catch (_) {}
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _finished = false;
  Future<void> _done(bool approved) async {
    if (_finished) return;
    _finished = true;
    _poll?.cancel();
    final s = context.services;
    if (approved) {
      // Pin the remote's key: every future session must be signed by it.
      await s.store.pinKey(_remote!.deviceId, _remote!.publicKey);
      if (mounted) {
        showInfo(context, '${_remote!.name} paired. You can connect from the dashboard.');
        Navigator.of(context).pop();
      }
    } else if (mounted) {
      showError(context, 'Pairing was declined or expired');
      Navigator.of(context).pop();
    }
  }

  void _onDetect(BarcodeCapture cap) {
    for (final b in cap.barcodes) {
      final raw = b.rawValue;
      if (raw == null) continue;
      final uri = Uri.tryParse(raw);
      if (uri == null || uri.scheme != 'mdob' || uri.host != 'pair') continue;
      final id = uri.queryParameters['id'], secret = uri.queryParameters['s'];
      if (id != null && secret != null) {
        _claim(id: id, secret: secret);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Control another device')),
      body: ResponsiveBody(
        maxWidth: 520,
        child: _remote != null ? _waiting(context) : _scanner(context),
      ),
    );
  }

  Widget _waiting(BuildContext context) => ListView(padding: const EdgeInsets.all(MdobSpace.lg), children: [
        const SizedBox(height: 24),
        const Icon(Icons.phonelink_lock, size: 64, color: MdobColors.blue),
        const SizedBox(height: 16),
        Text('Waiting for approval on "${_remote!.name}"',
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 24),
        const Text('Make sure the other device shows the same code:', textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(_sas!.replaceAllMapped(RegExp(r'(\d{3})(\d{3})'), (m) => '${m[1]} ${m[2]}'),
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: 4)),
        const SizedBox(height: 24),
        const InfoBanner(
          icon: Icons.warning_amber,
          color: MdobColors.amber,
          text: 'If the codes are different, cancel: someone may be trying to intercept the pairing.',
        ),
        const SizedBox(height: 24),
        const Center(child: CircularProgressIndicator()),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      ]);

  Widget _scanner(BuildContext context) => ListView(padding: const EdgeInsets.all(MdobSpace.lg), children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, icon: Icon(Icons.qr_code_scanner), label: Text('Scan QR')),
            ButtonSegment(value: true, icon: Icon(Icons.dialpad), label: Text('Enter PIN')),
          ],
          selected: {_usePin},
          onSelectionChanged: (v) => setState(() => _usePin = v.first),
        ),
        const SizedBox(height: 16),
        if (!_usePin)
          ClipRRect(
            borderRadius: BorderRadius.circular(MdobSpace.radius),
            child: AspectRatio(aspectRatio: 1, child: MobileScanner(onDetect: _onDetect)),
          )
        else ...[
          TextField(
            controller: _pin,
            keyboardType: TextInputType.number,
            maxLength: 8,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(counterText: '', hintText: '8-digit PIN'),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : () => _claim(pin: _pin.text),
            child: const Text('Pair'),
          ),
        ],
        const SizedBox(height: 16),
        const Text('The camera is used only to read the pairing code. Nothing is recorded.', textAlign: TextAlign.center),
      ]);
}
