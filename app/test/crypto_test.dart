import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mdob_remote_access/core/crypto.dart';

void main() {
  test('SAS matches the backend golden vector', () {
    final a = base64.encode(List.filled(91, 1));
    final b = base64.encode(List.filled(91, 2));
    expect(computeSas(a, b, 'pairing-123'), '274904');
    expect(keyFingerprint(a), '614E82506390A420');
  });

  test('SAS depends on every input', () {
    final a = base64.encode(List.filled(91, 1));
    final b = base64.encode(List.filled(91, 2));
    final base = computeSas(a, b, 'p');
    expect(computeSas(b, a, 'p'), isNot(base));
    expect(computeSas(a, b, 'q'), isNot(base));
  });

  test('signed messages match backend formats', () {
    expect(utf8.decode(SignedMessages.register('c1')), 'mdob-register-v1:c1');
    expect(utf8.decode(SignedMessages.refresh('t', '5')), 'mdob-refresh-v1:t:5');
    expect(utf8.decode(SignedMessages.pairApprove('p', 'd')), 'mdob-pair-approve-v1:p:d');
    expect(utf8.decode(SignedMessages.sessionAccept('s')), 'mdob-session-accept-v1:s');
    expect(utf8.decode(SignedMessages.sdp('s', 'remote', 'sha-256 AA')), 'mdob-sdp-v1:s:remote:sha-256 AA');
  });

  test('extracts DTLS fingerprint from SDP', () {
    const sdp = 'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\na=fingerprint:sha-256 AB:CD:EF\r\na=setup:actpass\r\n';
    expect(sdpFingerprint(sdp), 'sha-256 AB:CD:EF');
    expect(sdpFingerprint('v=0\r\n'), isNull);
  });
}
