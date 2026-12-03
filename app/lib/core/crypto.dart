import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:mdob_remote_native/mdob_remote_native.dart';

/// Signed-message builders. MUST match backend/internal/devicekey.
class SignedMessages {
  static Uint8List register(String challengeId) => _b('mdob-register-v1:$challengeId');
  static Uint8List refresh(String token, String ts) => _b('mdob-refresh-v1:$token:$ts');
  static Uint8List pairApprove(String pairingId, String controllerId) =>
      _b('mdob-pair-approve-v1:$pairingId:$controllerId');
  static Uint8List sessionAccept(String sessionId) => _b('mdob-session-accept-v1:$sessionId');

  /// Binds the WebRTC DTLS fingerprint to the device identity (anti man-in-the-middle).
  static Uint8List sdp(String sessionId, String role, String fingerprint) =>
      _b('mdob-sdp-v1:$sessionId:$role:$fingerprint');

  static Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));
}

/// 6-digit Short Authentication String. MUST match devicekey.SAS on the server.
String computeSas(String remoteSpkiB64, String controllerSpkiB64, String pairingId) {
  final bytes = <int>[
    ...utf8.encode('mdob-sas-v1'),
    ...base64.decode(remoteSpkiB64),
    ...base64.decode(controllerSpkiB64),
    ...utf8.encode(pairingId),
  ];
  final d = c.sha256.convert(bytes).bytes;
  final v = ((d[0] << 24) | (d[1] << 16) | (d[2] << 8) | d[3]) & 0xFFFFFFFF;
  return (v % 1000000).toString().padLeft(6, '0');
}

/// Short fingerprint shown to users to compare keys.
String keyFingerprint(String spkiB64) {
  final d = c.sha256.convert(base64.decode(spkiB64)).bytes;
  return d.take(8).map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join();
}

/// Extracts the DTLS fingerprint line from an SDP ("sha-256 AB:CD:...").
String? sdpFingerprint(String sdp) {
  for (final line in const LineSplitter().convert(sdp)) {
    if (line.startsWith('a=fingerprint:')) return line.substring('a=fingerprint:'.length).trim();
  }
  return null;
}

/// Thin wrapper over the hardware-backed device key (Keystore / Secure Enclave).
class DeviceKey {
  DeviceKey([DeviceKeyApi? api]) : _api = api ?? DeviceKeyApi();
  final DeviceKeyApi _api;

  Future<String> publicKey() => _api.getOrCreatePublicKey();
  Future<String> sign(Uint8List message) => _api.sign(message);
  Future<bool> verify(String spki, Uint8List message, String sig) => _api.verify(spki, message, sig);
  Future<void> reset() => _api.deleteKey();
  Future<bool> hardwareBacked() => _api.isHardwareBacked();
}
