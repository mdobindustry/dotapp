import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mdob_remote_access/features/session/protocol.dart';

void main() {
  group('mapToRemote', () {
    test('maps centre and corners with letterboxing', () {
      // 1000x1000 view showing a 500x1000 (portrait) video: 250px bars left/right.
      const view = Size(1000, 1000), video = Size(500, 1000);
      expect(mapToRemote(const Offset(500, 500), view, video), const Offset(0.5, 0.5));
      expect(mapToRemote(const Offset(250, 0), view, video), const Offset(0, 0));
      expect(mapToRemote(const Offset(750, 1000), view, video), const Offset(1, 1));
    });
    test('returns null outside the video and for unknown size', () {
      const view = Size(1000, 1000), video = Size(500, 1000);
      expect(mapToRemote(const Offset(100, 500), view, video), isNull);
      expect(mapToRemote(const Offset(500, 500), view, Size.zero), isNull);
    });
  });

  group('ControlMessage', () {
    test('round-trips and clamps coordinates', () {
      final m = ControlMessage.decode(ControlMessage.tap(const Offset(1.7, -0.2)).encode())!;
      expect(m.type, 'tap');
      expect(m.fields['x'], 1.0);
      expect(m.fields['y'], 0.0);
    });
    test('rejects garbage', () {
      expect(ControlMessage.decode('not json'), isNull);
      expect(ControlMessage.decode('{"x":1}'), isNull);
    });
  });

  group('validateInput (remote-side allow-list)', () {
    test('accepts valid commands', () {
      expect(validateInput(ControlMessage.tap(const Offset(0.2, 0.3))), {'type': 'tap', 'x': 0.2, 'y': 0.3});
      expect(validateInput(ControlMessage.swipe(const Offset(0, 0), const Offset(1, 1), 300))!['durationMs'], 300);
      expect(validateInput(ControlMessage.nav('home')), {'type': 'global', 'action': 'home'});
      expect(validateInput(ControlMessage.text('hi'))!['text'], 'hi');
      expect(validateInput(ControlMessage.launch('com.example.app'))!['packageName'], 'com.example.app');
    });
    test('rejects anything outside the allow-list', () {
      expect(validateInput(const ControlMessage('global', {'a': 'power_off'})), isNull);
      expect(validateInput(const ControlMessage('tap', {'x': 2, 'y': 0.5})), isNull);
      expect(validateInput(const ControlMessage('swipe', {'x': 0, 'y': 0, 'x2': 1, 'y2': 1, 'ms': 99999})), isNull);
      expect(validateInput(const ControlMessage('launch', {'p': '../../etc'})), isNull);
      expect(validateInput(ControlMessage.text('x' * 2001)), isNull);
      expect(validateInput(const ControlMessage('shell', {'cmd': 'rm'})), isNull);
    });
  });
}
