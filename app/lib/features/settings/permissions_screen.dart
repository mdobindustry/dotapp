
import 'package:material_ui/material_ui.dart';
import 'package:mdob_remote_native/mdob_remote_native.dart';

import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';
import '../../core/platform_info.dart';

/// Guided setup for the permissions remote control needs on Android, with the
/// prominent disclosure required before enabling the Accessibility service.
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});
  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> with WidgetsBindingObserver {
  final _api = RemoteHostApi();
  PermissionStatus? _st;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final st = await _api.getPermissionStatus();
      if (mounted) setState(() => _st = st);
    } catch (_) {}
  }

  Future<void> _enableAccessibility() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remote control uses Accessibility'),
        content: const SingleChildScrollView(
          child: Text(
            'MDOB Remote Access uses the Android Accessibility API to perform taps, swipes, typing and '
            'Back/Home actions sent by a device YOU paired, only during a session YOU approved.\n\n'
            '• It does not run outside an approved session.\n'
            '• It does not collect, store or send your personal data or screen content to MDOB servers.\n'
            '• A red border and an "End session" button are always visible during a session.\n\n'
            'Next: find "MDOB Remote Access – remote control" in the list and switch it on.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('I agree, open settings')),
        ],
      ),
    );
    if (ok == true) await _api.openAccessibilitySettings();
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    return Scaffold(
      appBar: AppBar(title: const Text('Permissions')),
      body: ResponsiveBody(
        child: !PlatformInfo.isAndroid
            ? const Padding(
                padding: EdgeInsets.all(MdobSpace.lg),
                child: InfoBanner(
                  icon: Icons.info_outline,
                  color: MdobColors.amber,
                  text: 'On iPhone and iPad, Apple does not allow other apps to control the device. This device can '
                      'control Android devices and share its screen (view only) through Screen Recording › MDOB.',
                ),
              )
            : st == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(padding: const EdgeInsets.all(MdobSpace.md), children: [
                    if (st.restrictedSettingsMayApply && !st.accessibilityEnabled)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: InfoBanner(
                          icon: Icons.lock_open,
                          color: MdobColors.amber,
                          text: 'Installed from an APK: Android ${st.sdkInt >= 33 ? '13+' : ''} may grey out the switch. '
                              'Open App info › ⋮ (top right) › "Allow restricted settings", then come back.',
                          action: TextButton(onPressed: _api.openAppInfo, child: const Text('App info')),
                        ),
                      ),
                    _Step(
                      done: st.accessibilityEnabled,
                      icon: Icons.touch_app,
                      title: 'Remote control (Accessibility)',
                      text: 'Lets your paired controller tap, swipe and type during approved sessions.',
                      onTap: _enableAccessibility,
                    ),
                    _Step(
                      done: st.notificationAccessEnabled,
                      icon: Icons.notifications_active_outlined,
                      title: 'Notification sharing (optional)',
                      text: 'Share notifications with the controller only when you switch it on in a session.',
                      onTap: _api.openNotificationAccessSettings,
                    ),
                    _Step(
                      done: st.batteryOptimizationIgnored,
                      icon: Icons.battery_charging_full,
                      title: 'Stay reachable in background',
                      text: 'Allows session requests to arrive when the app is closed. On Xiaomi, Oppo, Vivo also enable '
                          '"Autostart" in the phone\'s security app.',
                      onTap: _api.requestIgnoreBatteryOptimizations,
                    ),
                    const SizedBox(height: 16),
                    const InfoBanner(
                      icon: Icons.screen_share_outlined,
                      text: 'Screen sharing permission is asked by Android at the start of every session. '
                          'This is an Android security rule and cannot be skipped.',
                    ),
                  ]),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.done, required this.icon, required this.title, required this.text, required this.onTap});
  final bool done;
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(MdobSpace.md),
            leading: Icon(icon, size: 32),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(text),
            trailing: done
                ? const Icon(Icons.check_circle, color: MdobColors.teal, size: 32)
                : FilledButton(onPressed: onTap, style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text('Enable')),
          ),
        ),
      );
}
