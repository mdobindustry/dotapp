import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/services.dart';
import '../../design_system/brand.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';

/// Sign in with a one-time code sent by email or SMS. No passwords.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  String _channel = 'email';
  final _dest = TextEditingController();
  final _server = TextEditingController();
  bool _busy = false;
  bool _showServer = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = context.services;
    if (_server.text.isEmpty) _server.text = s.baseUrl;
    _showServer = !s.hasServer;
  }

  Future<void> _submit() async {
    final s = context.services;
    final url = ServerConfig.normalize(_server.text);
    if (!ServerConfig.isAllowed(url)) {
      showError(context, 'Enter your dotapp server address (https://...)');
      setState(() => _showServer = true);
      return;
    }
    setState(() => _busy = true);
    try {
      if (url != s.baseUrl) await s.setServer(url);
      final dest = _dest.text.trim();
      final challenge = await s.api.requestCode(_channel, dest);
      if (!mounted) return;
      context.push('/login/code', extra: {'challenge': challenge, 'channel': _channel, 'destination': dest});
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ResponsiveBody(
          maxWidth: 480,
          child: ListView(padding: const EdgeInsets.all(MdobSpace.lg), children: [
            const SizedBox(height: 32),
            const MdobWordmark(),
            const SizedBox(height: 40),
            Text('Sign in', style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text('We will send you a 6-digit code. No password needed.', style: t.bodyLarge),
            const SizedBox(height: 24),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'email', icon: Icon(Icons.mail_outline), label: Text('Email')),
                ButtonSegment(value: 'phone', icon: Icon(Icons.phone_iphone), label: Text('Phone')),
              ],
              selected: {_channel},
              onSelectionChanged: (v) => setState(() {
                _channel = v.first;
                _dest.clear();
              }),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _dest,
              keyboardType: _channel == 'email' ? TextInputType.emailAddress : TextInputType.phone,
              autofillHints: [_channel == 'email' ? AutofillHints.email : AutofillHints.telephoneNumber],
              decoration: InputDecoration(
                labelText: _channel == 'email' ? 'Email address' : 'Phone number',
                hintText: _channel == 'email' ? 'you@example.com' : '+92 300 1234567',
                helperText: _channel == 'phone' ? 'Include country code, e.g. +92' : null,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            if (_showServer)
              TextField(
                controller: _server,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Server address', hintText: 'https://api.your-domain.com'),
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showServer = true),
                  icon: const Icon(Icons.dns_outlined, size: 18),
                  label: Text('Server: ${Uri.tryParse(context.services.baseUrl)?.host ?? ''}'),
                ),
              ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Send code'),
            ),
            const SizedBox(height: 32),
            const InfoBanner(
              icon: Icons.verified_user_outlined,
              text: 'Remote sessions always need approval on the other device and show a visible indicator. '
                  'Your screen and files are end-to-end encrypted.',
            ),
          ]),
        ),
      ),
    );
  }
}
