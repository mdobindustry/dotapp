import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class Session {
  Session({
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    required this.userId,
    required this.deviceId,
  });

  final String accessToken;
  final DateTime accessExpiresAt;
  final String refreshToken;
  final String userId;
  final String deviceId;

  factory Session.fromJson(Map<String, dynamic> j) => Session(
        accessToken: j['access_token'] as String,
        accessExpiresAt: DateTime.parse(j['access_expires_at'] as String),
        refreshToken: j['refresh_token'] as String,
        userId: j['user_id'] as String,
        deviceId: j['device_id'] as String,
      );

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'access_expires_at': accessExpiresAt.toIso8601String(),
        'refresh_token': refreshToken,
        'user_id': userId,
        'device_id': deviceId,
      };
}

/// Tokens and pinned peer keys live in Keystore/Keychain-backed secure storage.
class SecureStore {
  SecureStore([FlutterSecureStorage? s])
      : _s = s ??
            const FlutterSecureStorage(
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            );
  final FlutterSecureStorage _s;
  static const _sessionKey = 'mdob.session';
  static const _pinsKey = 'mdob.pinned_keys';

  Future<Session?> readSession() async {
    final raw = await _s.read(key: _sessionKey);
    if (raw == null) return null;
    try {
      return Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> writeSession(Session s) => _s.write(key: _sessionKey, value: jsonEncode(s.toJson()));
  Future<void> clearSession() => _s.delete(key: _sessionKey);

  /// Peer public keys pinned at pairing (deviceId -> SPKI base64).
  Future<Map<String, String>> pinnedKeys() async {
    final raw = await _s.read(key: _pinsKey);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String));
  }

  Future<void> pinKey(String deviceId, String spki) async {
    final m = await pinnedKeys();
    m[deviceId] = spki;
    await _s.write(key: _pinsKey, value: jsonEncode(m));
  }

  Future<void> unpinKey(String deviceId) async {
    final m = await pinnedKeys()..remove(deviceId);
    await _s.write(key: _pinsKey, value: jsonEncode(m));
  }

  Future<void> clearAll() => _s.deleteAll();
}
