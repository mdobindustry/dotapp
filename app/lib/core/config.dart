import 'package:shared_preferences/shared_preferences.dart';

/// Server address. Self-hosted: the owner points the app at their own server.
/// A default can be baked in at build time:
///   flutter build apk --dart-define=MDOB_API_URL=https://api.example.com
class ServerConfig {
  static const _key = 'mdob.server_url';
  static const defaultUrl = String.fromEnvironment('MDOB_API_URL', defaultValue: '');

  static Future<String> load() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_key) ?? defaultUrl;
  }

  static Future<void> save(String url) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, normalize(url));
  }

  /// Trims, removes trailing slashes, and requires https (http only for local dev).
  static String normalize(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'https://$u';
    return u;
  }

  static bool isAllowed(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return false;
    if (uri.scheme == 'https') return true;
    // Plain http only for local development servers.
    return uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '10.0.2.2' || uri.host.startsWith('192.168.') || uri.host.startsWith('10.'));
  }
}
