import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/services.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';

class CodeScreen extends StatefulWidget {
  const CodeScreen({super.key, required this.challengeId, required this.channel, required this.destination});
  final String challengeId;
  final String channel;
  final String destination;
  @override
  State<CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<CodeScreen> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  late String _challenge = widget.challengeId;

  @override
  void initState() {
    super.initState();
    context.services.suggestedDeviceName().then((n) {
      if (mounted && _name.text.isEmpty) _name.text = n;
    });
  }

  Future<void> _verify() async {
    final s = context.services;
    if (_code.text.trim().length != 6) return;
    setState(() => _busy = true);
    try {
      final name = _name.text.trim().isEmpty ? 'My device' : _name.text.trim();
      await s.api.verifyCode(challengeId: _challenge, code: _code.text.trim(), device: await s.deviceDescription(name));
      await s.completeSignIn();
      if (mounted) context.go('/');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    try {
      _challenge = await context.services.api.requestCode(widget.channel, widget.destination);
      if (mounted) showInfo(context, 'New code sent');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(),
      body: ResponsiveBody(
        maxWidth: 480,
        child: ListView(padding: const EdgeInsets.all(MdobSpace.lg), children: [
          Text('Enter code', style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text('Sent to ${widget.destination}. It expires in 10 minutes.', style: t.bodyLarge),
          const SizedBox(height: 24),
          TextField(
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textAlign: TextAlign.center,
            style: t.headlineMedium?.copyWith(letterSpacing: 12, fontWeight: FontWeight.w700),
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            autofillHints: const [AutofillHints.oneTimeCode],
            decoration: const InputDecoration(counterText: '', hintText: '••••••'),
            onChanged: (v) {
              if (v.length == 6) _verify();
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name for this device', helperText: 'Shown on your other devices'),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy ? null : _verify,
            child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Verify & continue'),
          ),
          TextButton(onPressed: _resend, child: const Text('Send a new code')),
        ]),
      ),
    );
  }
}
