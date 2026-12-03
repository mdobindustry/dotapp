import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/services.dart';
import '../../design_system/brand.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = ServicesScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ResponsiveBody(
        child: ListView(padding: const EdgeInsets.all(MdobSpace.md), children: [
          const SectionTitle('Security'),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('Permissions & remote control setup'),
                subtitle: const Text('Accessibility, notifications, background'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/permissions'),
              ),
              ListTile(
                leading: const Icon(Icons.devices_other),
                title: const Text('Trusted devices & access'),
                subtitle: const Text('See who can connect, revoke any time'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/trust'),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Session history'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/history'),
              ),
              ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Security log'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/audit'),
              ),
            ]),
          ),
          const SectionTitle('Appearance'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(MdobSpace.md),
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto), label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode), label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode), label: Text('Dark')),
                ],
                selected: {s.themeMode},
                onSelectionChanged: (v) => s.setTheme(v.first),
              ),
            ),
          ),
          const SectionTitle('Account'),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Rename this device'),
                onTap: () => _rename(context),
              ),
              ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('Server'),
                subtitle: Text(s.baseUrl),
              ),
              ListTile(
                leading: const Icon(Icons.logout, color: MdobColors.red),
                title: const Text('Sign out', style: TextStyle(color: MdobColors.red)),
                onTap: () async {
                  await s.signOut();
                  if (context.mounted) context.go('/login');
                },
              ),
            ]),
          ),
          const SizedBox(height: 32),
          Center(child: const MdobLogo(size: 40)),
          const SizedBox(height: 8),
          FutureBuilder(
            future: PackageInfo.fromPlatform(),
            builder: (_, snap) => Text(
              'MDOB Remote Access ${snap.data?.version ?? ''}\n© MDOB INDUSTRY',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _rename(BuildContext context) async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Device name'),
        content: TextField(controller: ctl, autofocus: true, maxLength: 64),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    try {
      await context.services.api.updateCurrentDevice({'name': name});
      if (context.mounted) showInfo(context, 'Renamed');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}
