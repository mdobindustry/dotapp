import Flutter
import UIKit

/// Registers the MDOB native iOS module with the Flutter engine.
public class MdobRemoteNativePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    DeviceKeyApiSetup.setUp(binaryMessenger: registrar.messenger(), api: DeviceKeyStore())
    RemoteHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: RemoteHost())
  }
}
