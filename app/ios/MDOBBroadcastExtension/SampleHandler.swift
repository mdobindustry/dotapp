// MDOB Remote Access — ReplayKit Broadcast Upload Extension (iOS/iPadOS screen sharing, VIEW ONLY).
//
// STATUS: source provided; the Xcode target must be created on a Mac (see
// docs/ios/BROADCAST_EXTENSION.md). Not yet built or tested on a real device.
//
// Design:
//  * The user starts the broadcast from Control Center › Screen Recording › MDOB
//    (or the in-app RPSystemBroadcastPickerView). iOS shows the red indicator.
//  * The main app writes the approved session (id, server URL, access token,
//    pinned controller key) into the shared App Group before asking the user to start.
//  * This extension runs its own lightweight WebRTC peer (WebRTC-SDK pod) and sends
//    H.264 frames. Memory limit is tight (~50 MB): frames are downscaled and the
//    frame rate is capped.
//  * Remote stop: when the session ends, finishBroadcastWithError is called.

import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
  private let appGroup = "group.com.mdobindustry.remoteaccess"
  private var session: SharedSession?
  private var streamer: BroadcastStreamer?

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    guard let s = SharedSession.load(appGroup: appGroup), !s.isExpired else {
      finishBroadcastWithError(NSError(domain: "MDOB", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "No approved dotapp session. Approve the request in the dotapp app first.",
      ]))
      return
    }
    session = s
    streamer = BroadcastStreamer(session: s) { [weak self] reason in
      self?.finishBroadcastWithError(NSError(domain: "MDOB", code: 2, userInfo: [NSLocalizedDescriptionKey: reason]))
    }
    streamer?.start()
  }

  override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
    guard sampleBufferType == .video else { return } // no audio, no microphone
    streamer?.push(sampleBuffer)
  }

  override func broadcastFinished() {
    streamer?.stop(reason: "user_ended")
    SharedSession.clear(appGroup: appGroup)
  }
}

/// Session hand-off from the main app through the App Group.
struct SharedSession: Codable {
  let sessionId: String
  let serverURL: String
  let accessToken: String
  let controllerPublicKey: String
  let expiresAt: Date

  var isExpired: Bool { expiresAt < Date() }

  static func load(appGroup: String) -> SharedSession? {
    guard let d = UserDefaults(suiteName: appGroup)?.data(forKey: "mdob.session") else { return nil }
    return try? JSONDecoder().decode(SharedSession.self, from: d)
  }

  static func clear(appGroup: String) {
    UserDefaults(suiteName: appGroup)?.removeObject(forKey: "mdob.session")
  }
}

/// Placeholder for the WebRTC sender. Implementation plan (Phase 5):
/// RTCPeerConnectionFactory with VideoToolbox H.264 encoder, RTCVideoSource fed from
/// CVPixelBuffers (downscaled to max 1280 px, <= 15 fps), signaling over the same
/// WebSocket protocol as the app, SDP fingerprint signed with the device key
/// (shared Keychain access group).
final class BroadcastStreamer {
  private let session: SharedSession
  private let onFatal: (String) -> Void
  init(session: SharedSession, onFatal: @escaping (String) -> Void) {
    self.session = session
    self.onFatal = onFatal
  }
  func start() {}
  func push(_ buffer: CMSampleBuffer) {}
  func stop(reason: String) {}
}
