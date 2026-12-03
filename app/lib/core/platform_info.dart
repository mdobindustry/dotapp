import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// Platform checks that are safe on every target. `dart:io`'s [Platform]
/// throws in a browser, which is used only for the developer preview build.
abstract final class PlatformInfo {
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get isIOS => !kIsWeb && Platform.isIOS;
  static bool get isWeb => kIsWeb;
}
