import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'config.dart';
import 'crypto.dart';
import 'realtime.dart';
import 'token_store.dart';
import 'platform_info.dart';

/// Root object holding the long-lived services. Notifies listeners when the
/// sign-in state, server URL or theme changes.
class AppServices extends ChangeNotifier {
  AppServices._(this.store, this.key, this._baseUrl, this.themeMode);

  final SecureStore store;
  final DeviceKey key;
  String _baseUrl;
  ThemeMode themeMode;
  ApiClient? _api;
  RealtimeClient? _realtime;

  String get baseUrl => _baseUrl;
  bool get hasServer => _baseUrl.isNotEmpty;
  bool get signedIn => _api?.session != null;
  ApiClient get api => _api ??= _buildApi();
  RealtimeClient get realtime => _realtime ??= RealtimeClient(api);
  String? get deviceId => _api?.session?.deviceId;

  /// [key] can be replaced only by the developer browser preview (main_preview.dart).
  static Future<AppServices> create({DeviceKey? key}) async {
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeMode.values.byName(prefs.getString('mdob.theme') ?? 'system');
    final s = AppServices._(SecureStore(), key ?? DeviceKey(), await ServerConfig.load(), theme);
    if (s.hasServer) {
      s.api.session = await s.store.readSession();
      if (s.signedIn) s.realtime.start();
    }
    return s;
  }

  ApiClient _buildApi() {
    final a = ApiClient(baseUrl: _baseUrl, store: store, key: key);
    a.onSignedOut = () {
      _realtime?.stop();
      notifyListeners();
    };
    return a;
  }

  Future<void> setServer(String url) async {
    await ServerConfig.save(url);
    _baseUrl = ServerConfig.normalize(url);
    await _realtime?.stop();
    _realtime = null;
    _api = null;
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode = m;
    (await SharedPreferences.getInstance()).setString('mdob.theme', m.name);
    notifyListeners();
  }

  /// Description of this device sent at registration.
  Future<Map<String, dynamic>> deviceDescription(String name) async {
    if (PlatformInfo.isWeb) {
      // Developer browser preview only. Reported as a view-only device.
      return {'name': name, 'platform': 'ios', 'model': 'Browser preview', 'os_version': 'Web', 'app_version': 'preview'};
    }
    final info = DeviceInfoPlugin();
    final pkg = await PackageInfo.fromPlatform();
    if (PlatformInfo.isAndroid) {
      final a = await info.androidInfo;
      return {
        'name': name,
        'platform': 'android',
        'model': '${a.manufacturer} ${a.model}',
        'os_version': 'Android ${a.version.release}',
        'app_version': pkg.version,
      };
    }
    final i = await info.iosInfo;
    return {'name': name, 'platform': 'ios', 'model': i.utsname.machine, 'os_version': 'iOS ${i.systemVersion}', 'app_version': pkg.version};
  }

  Future<String> suggestedDeviceName() async {
    if (PlatformInfo.isWeb) return 'Browser preview';
    final info = DeviceInfoPlugin();
    if (PlatformInfo.isAndroid) {
      final a = await info.androidInfo;
      return '${a.manufacturer[0].toUpperCase()}${a.manufacturer.substring(1)} ${a.model}';
    }
    return (await info.iosInfo).name;
  }

  Future<void> completeSignIn() async {
    realtime.start();
    final caps = PlatformInfo.isAndroid ? ['screen', 'input', 'files', 'notifications'] : ['files', 'annotations'];
    unawaited(api.updateCurrentDevice({'capabilities': caps}).catchError((_) {}));
    notifyListeners();
  }

  Future<void> signOut() async {
    await _realtime?.stop();
    await api.logout();
    notifyListeners();
  }
}

/// Makes [AppServices] available to the widget tree and rebuilds dependents on change.
class ServicesScope extends InheritedNotifier<AppServices> {
  const ServicesScope({super.key, required AppServices services, required super.child}) : super(notifier: services);

  static AppServices of(BuildContext context, {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<ServicesScope>()
        : context.getInheritedWidgetOfExactType<ServicesScope>();
    return scope!.notifier!;
  }
}

extension ServicesX on BuildContext {
  AppServices get services => ServicesScope.of(this, listen: false);
}
