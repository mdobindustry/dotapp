import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'crypto.dart';
import 'models.dart';
import 'token_store.dart';

class ApiException implements Exception {
  ApiException(this.status, this.code, this.message);
  final int status;
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// REST client. Refreshes the access token automatically using the device key.
class ApiClient {
  ApiClient({required this.baseUrl, required this.store, required this.key, http.Client? client})
      : _http = client ?? http.Client();

  final String baseUrl;
  final SecureStore store;
  final DeviceKey key;
  final http.Client _http;
  Session? session;
  Completer<void>? _refreshing;

  /// Called when the session can no longer be refreshed (forces sign-in).
  void Function()? onSignedOut;

  Uri _u(String path, [Map<String, String>? q]) => Uri.parse('$baseUrl$path').replace(queryParameters: q);

  Future<Map<String, dynamic>> _send(String method, String path,
      {Object? body, bool auth = true, Map<String, String>? query, bool retried = false}) async {
    if (auth) await _ensureFresh();
    final headers = {'Content-Type': 'application/json'};
    if (auth && session != null) headers['Authorization'] = 'Bearer ${session!.accessToken}';
    final req = http.Request(method, _u(path, query))..headers.addAll(headers);
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 20)));
    if (res.statusCode == 401 && auth && !retried && session != null) {
      await _refresh();
      return _send(method, path, body: body, auth: auth, query: query, retried: true);
    }
    final decoded = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      final e = (decoded['error'] ?? {}) as Map<String, dynamic>;
      throw ApiException(res.statusCode, (e['code'] ?? 'error') as String, (e['message'] ?? 'Request failed') as String);
    }
    return decoded;
  }

  Future<void> _ensureFresh() async {
    final s = session;
    if (s == null) return;
    if (s.accessExpiresAt.isBefore(DateTime.now().add(const Duration(seconds: 30)))) await _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing != null) return _refreshing!.future;
    final c = _refreshing = Completer<void>();
    try {
      final s = session!;
      final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final sig = await key.sign(SignedMessages.refresh(s.refreshToken, ts));
      final j = await _send('POST', '/v1/auth/refresh',
          auth: false, body: {'device_id': s.deviceId, 'refresh_token': s.refreshToken, 'timestamp': ts, 'signature': sig});
      session = Session.fromJson(j);
      await store.writeSession(session!);
      c.complete();
    } catch (e) {
      if (e is ApiException && e.status == 401) {
        session = null;
        await store.clearSession();
        onSignedOut?.call();
      }
      c.completeError(e);
    } finally {
      _refreshing = null;
    }
  }

  /// Current access token, refreshed if close to expiry.
  Future<String?> accessToken() async {
    await _ensureFresh();
    return session?.accessToken;
  }

  // ----- auth -----

  Future<String> requestCode(String channel, String destination) async {
    final j = await _send('POST', '/v1/auth/otp/request', auth: false, body: {'channel': channel, 'destination': destination});
    return j['challenge_id'] as String;
  }

  Future<Session> verifyCode({
    required String challengeId,
    required String code,
    required Map<String, dynamic> device,
  }) async {
    final pub = await key.publicKey();
    final proof = await key.sign(SignedMessages.register(challengeId));
    final j = await _send('POST', '/v1/auth/otp/verify',
        auth: false,
        body: {'challenge_id': challengeId, 'code': code, 'device': {...device, 'public_key': pub}, 'key_proof': proof});
    session = Session.fromJson(j);
    await store.writeSession(session!);
    return session!;
  }

  Future<void> logout() async {
    try {
      await _send('POST', '/v1/auth/logout');
    } catch (_) {}
    session = null;
    await store.clearSession();
  }

  Future<Map<String, dynamic>> me() => _send('GET', '/v1/me');
  Future<void> updateMe(String displayName) => _send('PATCH', '/v1/me', body: {'display_name': displayName});

  // ----- devices -----

  Future<List<Device>> devices() async {
    final j = await _send('GET', '/v1/devices');
    return (j['devices'] as List).map((e) => Device.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> updateCurrentDevice(Map<String, dynamic> fields) => _send('PATCH', '/v1/devices/current', body: fields);
  Future<void> removeDevice(String id) => _send('DELETE', '/v1/devices/$id');

  // ----- pairing -----

  Future<Map<String, dynamic>> createPairing() => _send('POST', '/v1/pairings');

  Future<Map<String, dynamic>> claimPairing({String? pairingId, String? secret, String? pin}) => _send('POST', '/v1/pairings/claim',
      body: {'pairing_id': ?pairingId, 'secret': ?secret, 'pin': ?pin});

  Future<Map<String, dynamic>> getPairing(String id) => _send('GET', '/v1/pairings/$id');

  Future<Map<String, dynamic>> approvePairing(String id, String controllerId) async {
    final sig = await key.sign(SignedMessages.pairApprove(id, controllerId));
    return _send('POST', '/v1/pairings/$id/approve', body: {'signature': sig});
  }

  Future<void> rejectPairing(String id) => _send('POST', '/v1/pairings/$id/reject');

  Future<List<TrustGrant>> trust() async {
    final j = await _send('GET', '/v1/trust');
    return (j['grants'] as List).map((e) => TrustGrant.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> revokeTrust(String id) => _send('DELETE', '/v1/trust/$id');

  // ----- sessions -----

  Future<Map<String, dynamic>> requestSession(String remoteDeviceId) =>
      _send('POST', '/v1/sessions', body: {'remote_device_id': remoteDeviceId});

  Future<void> acceptSession(String id) async {
    final sig = await key.sign(SignedMessages.sessionAccept(id));
    await _send('POST', '/v1/sessions/$id/accept', body: {'signature': sig});
  }

  Future<void> declineSession(String id) => _send('POST', '/v1/sessions/$id/decline');
  Future<void> endSession(String id, String reason) => _send('POST', '/v1/sessions/$id/end', body: {'reason': reason});

  Future<List<SessionRecord>> sessions({String? status}) async {
    final j = await _send('GET', '/v1/sessions', query: {'status': ?status, 'limit': '100'});
    return (j['sessions'] as List).map((e) => SessionRecord.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<Map<String, dynamic>>> iceServers() async {
    final j = await _send('GET', '/v1/ice-servers');
    return (j['ice_servers'] as List).cast<Map<String, dynamic>>();
  }

  Future<List<AuditEvent>> audit() async {
    final j = await _send('GET', '/v1/audit');
    return (j['events'] as List).map((e) => AuditEvent.fromJson(e as Map<String, dynamic>)).toList();
  }
}
