// Developer browser preview: `flutter run -d chrome -t lib/main_preview.dart`.
// Uses the real UI and the real server; only the device key is a WebCrypto
// stand-in (see preview/web_device_key.dart). Screen sharing and remote control
// are not available in a browser.
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/crypto.dart';
import 'core/services.dart';
import 'preview/web_device_key.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = await AppServices.create(key: DeviceKey(WebDeviceKeyApi()));
  runApp(MdobApp(services: services));
}
