import 'package:pigeon/pigeon.dart';

// Typed bridge between the Flutter app and the native modules.
// Regenerate after editing:  dart run pigeon --input pigeon/messages.dart

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'mdob_remote_native',
    dartOut: 'lib/src/messages.g.dart',
    kotlinOut:
        'android/src/main/kotlin/com/mdobindustry/remote/mdob_remote_native/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.mdobindustry.remote.mdob_remote_native'),
    swiftOut: 'ios/mdob_remote_native/Sources/mdob_remote_native/Messages.g.swift',
  ),
)

/// Device identity key stored in hardware (Android Keystore / iOS Secure Enclave).
@HostApi()
abstract class DeviceKeyApi {
  /// Creates the P-256 key on first call. Returns the public key as base64 SPKI DER.
  String getOrCreatePublicKey();

  /// Signs [message] with ECDSA-SHA256. Returns base64 DER signature.
  String sign(Uint8List message);

  /// Verifies a base64 DER signature from another device's base64 SPKI public key.
  bool verify(String publicKeySpki, Uint8List message, String signature);

  /// Deletes the key (sign-out / reset). A new identity is created on next use.
  void deleteKey();

  /// True when the key is backed by secure hardware (StrongBox/TEE/Secure Enclave).
  bool isHardwareBacked();
}

class PermissionStatus {
  PermissionStatus({
    required this.accessibilityEnabled,
    required this.notificationAccessEnabled,
    required this.batteryOptimizationIgnored,
    required this.restrictedSettingsMayApply,
    required this.remoteInputSupported,
    required this.sdkInt,
  });
  bool accessibilityEnabled;
  bool notificationAccessEnabled;
  bool batteryOptimizationIgnored;

  /// Android 13+ sideloaded install: user must "Allow restricted settings" first.
  bool restrictedSettingsMayApply;

  /// False on iOS: Apple does not allow remote input.
  bool remoteInputSupported;
  int sdkInt;
}

/// One remote input action. Coordinates are normalized 0..1 of the shared screen.
class InputCommand {
  InputCommand({required this.type});

  /// tap | long_press | swipe | text | global | launch
  String type;
  double? x;
  double? y;
  double? x2;
  double? y2;
  int? durationMs;
  String? text;

  /// For "global": back | home | recents | notifications | quick_settings | lock
  String? action;
  String? packageName;
}

class AppEntry {
  AppEntry({required this.packageName, required this.label});
  String packageName;
  String label;
}

class DeviceStatus {
  DeviceStatus({
    required this.batteryLevel,
    required this.charging,
    required this.network,
    required this.screenWidth,
    required this.screenHeight,
  });
  int batteryLevel;
  bool charging;

  /// wifi | cellular | ethernet | none | unknown
  String network;
  int screenWidth;
  int screenHeight;
}

class NotificationInfo {
  NotificationInfo({required this.appName, required this.title, required this.text, required this.postedAt});
  String appName;
  String title;
  String text;
  int postedAt;
}

/// Remote-device (host) side features. Android implements all of them;
/// iOS implements only what Apple permits (see docs/phase-0).
@HostApi()
abstract class RemoteHostApi {
  PermissionStatus getPermissionStatus();
  void openAccessibilitySettings();
  void openNotificationAccessSettings();
  void openAppInfo();
  void requestIgnoreBatteryOptimizations();

  /// Starts the visible foreground service required for screen capture (Android 10+).
  /// Must be called AFTER the user accepted the system screen-capture dialog.
  void startCaptureService(String peerName);
  void stopCaptureService();

  /// Red border + "End session" button drawn over all apps during a session.
  void showSessionOverlay(String peerName);
  void hideSessionOverlay();

  /// Applies one input command. Returns false if not possible (service off, etc.).
  bool performInput(InputCommand command);
  List<AppEntry> listLaunchableApps();
  DeviceStatus getDeviceStatus();
  void setNotificationForwarding(bool enabled);

  /// Moves a received file into the public Downloads/MDOB Remote Access folder.
  /// Returns a user-visible location description.
  String saveToDownloads(String tempPath, String fileName, String mimeType);
}

/// Events from native code to Flutter.
@FlutterApi()
abstract class RemoteHostEvents {
  /// The user pressed the on-screen emergency "End session" control.
  void onEmergencyStop();

  /// A notification was posted (only while forwarding is enabled).
  void onNotification(NotificationInfo info);
}
