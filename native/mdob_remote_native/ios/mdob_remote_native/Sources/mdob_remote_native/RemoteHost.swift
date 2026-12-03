import Foundation
import UIKit
import Flutter

/// iOS remote-device features. Apple does not allow third-party apps to inject
/// input, open other apps or read other apps' notifications, so those calls
/// report "unsupported" instead of pretending to work. Screen sharing on iOS is
/// done by the ReplayKit Broadcast Upload Extension (see app/ios/MDOBBroadcastExtension).
final class RemoteHost: RemoteHostApi {
  func getPermissionStatus() throws -> PermissionStatus {
    PermissionStatus(
      accessibilityEnabled: false, notificationAccessEnabled: false, batteryOptimizationIgnored: true,
      restrictedSettingsMayApply: false, remoteInputSupported: false, sdkInt: 0)
  }

  func openAccessibilitySettings() throws { openSettings() }
  func openNotificationAccessSettings() throws { openSettings() }
  func openAppInfo() throws { openSettings() }
  func requestIgnoreBatteryOptimizations() throws {}

  private func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
      DispatchQueue.main.async { UIApplication.shared.open(url) }
    }
  }

  func startCaptureService(peerName: String) throws {}  // ReplayKit shows its own system indicator.
  func stopCaptureService() throws {}
  func showSessionOverlay(peerName: String) throws {}  // System overlays over other apps are not allowed on iOS.
  func hideSessionOverlay() throws {}

  func performInput(command: InputCommand) throws -> Bool { false }  // Not permitted by iOS.
  func listLaunchableApps() throws -> [AppEntry] { [] }  // Not permitted by iOS.

  func getDeviceStatus() throws -> DeviceStatus {
    var level: Int64 = -1
    var charging = false
    let work = {
      UIDevice.current.isBatteryMonitoringEnabled = true
      level = UIDevice.current.batteryLevel < 0 ? -1 : Int64(UIDevice.current.batteryLevel * 100)
      charging = [.charging, .full].contains(UIDevice.current.batteryState)
    }
    if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
    let bounds = UIScreen.main.nativeBounds
    return DeviceStatus(batteryLevel: level, charging: charging, network: "unknown",
                        screenWidth: Int64(bounds.width), screenHeight: Int64(bounds.height))
  }

  func setNotificationForwarding(enabled: Bool) throws {}  // Not permitted by iOS.

  func saveToDownloads(tempPath: String, fileName: String, mimeType: String) throws -> String {
    // Saved into the app's Documents folder, visible in the Files app (UIFileSharingEnabled).
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Received", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    let safe = fileName.replacingOccurrences(of: "/", with: "_")
    let dest = docs.appendingPathComponent(safe.isEmpty ? "file" : safe)
    if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
    try FileManager.default.moveItem(at: URL(fileURLWithPath: tempPath), to: dest)
    return "Files › MDOB Remote Access › Received › \(dest.lastPathComponent)"
  }
}
