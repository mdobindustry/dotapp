/// Native bridge for MDOB Remote Access.
///
/// - Android module: Kotlin (Keystore keys, MediaProjection foreground service,
///   AccessibilityService remote input + session overlay, notification relay).
/// - iOS module: Swift (Secure Enclave keys; remote input is not permitted by iOS).
library;

export 'src/messages.g.dart';
