import 'dart:convert';
import 'dart:ui';

/// Messages on the end-to-end-encrypted WebRTC data channels.
///
/// channel "control": controller -> remote input commands
/// channel "meta":    status, app list, notifications, annotations (both ways)
/// channel "file":    file offers + binary chunks
class ControlMessage {
  const ControlMessage(this.type, [this.fields = const {}]);
  final String type;
  final Map<String, dynamic> fields;

  static const protocolVersion = 1;

  String encode() => jsonEncode({'v': protocolVersion, 't': type, ...fields});

  static ControlMessage? decode(String raw) {
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final t = j.remove('t');
      j.remove('v');
      if (t is! String) return null;
      return ControlMessage(t, j);
    } catch (_) {
      return null;
    }
  }

  // ---- factories used by the controller ----
  static ControlMessage tap(Offset p) => ControlMessage('tap', {'x': _r(p.dx), 'y': _r(p.dy)});
  static ControlMessage longPress(Offset p) => ControlMessage('long_press', {'x': _r(p.dx), 'y': _r(p.dy)});
  static ControlMessage swipe(Offset a, Offset b, int ms) =>
      ControlMessage('swipe', {'x': _r(a.dx), 'y': _r(a.dy), 'x2': _r(b.dx), 'y2': _r(b.dy), 'ms': ms});
  static ControlMessage nav(String action) => ControlMessage('global', {'a': action});
  static ControlMessage text(String text, {String mode = 'append'}) => ControlMessage('text', {'s': text, 'm': mode});
  static ControlMessage launch(String pkg) => ControlMessage('launch', {'p': pkg});
  static ControlMessage requestApps() => const ControlMessage('apps');

  static double _r(double v) => double.parse(v.clamp(0.0, 1.0).toStringAsFixed(5));
}

/// Allowed global actions (anything else is dropped by the remote).
const allowedGlobalActions = {'back', 'home', 'recents', 'notifications', 'quick_settings', 'lock'};

/// Maps a touch point inside the viewer to normalized (0..1) coordinates of the
/// remote screen, accounting for letterboxing ("contain" fit).
/// Returns null when the point is outside the video area.
Offset? mapToRemote(Offset local, Size view, Size video) {
  if (video.width <= 0 || video.height <= 0 || view.width <= 0 || view.height <= 0) return null;
  final scale = (view.width / video.width) < (view.height / video.height)
      ? view.width / video.width
      : view.height / video.height;
  final w = video.width * scale, h = video.height * scale;
  final left = (view.width - w) / 2, top = (view.height - h) / 2;
  final x = (local.dx - left) / w, y = (local.dy - top) / h;
  if (x < 0 || x > 1 || y < 0 || y > 1) return null;
  return Offset(x, y);
}

/// Validates an incoming control message on the REMOTE side and converts it into
/// the fields of a native InputCommand. Returns null for anything not allowed.
Map<String, Object?>? validateInput(ControlMessage m) {
  double? n(Object? v) => v is num && v >= 0 && v <= 1 ? v.toDouble() : null;
  switch (m.type) {
    case 'tap':
    case 'long_press':
      final x = n(m.fields['x']), y = n(m.fields['y']);
      if (x == null || y == null) return null;
      return {'type': m.type, 'x': x, 'y': y};
    case 'swipe':
      final x = n(m.fields['x']), y = n(m.fields['y']), x2 = n(m.fields['x2']), y2 = n(m.fields['y2']);
      final ms = m.fields['ms'];
      if (x == null || y == null || x2 == null || y2 == null || ms is! int || ms < 30 || ms > 5000) return null;
      return {'type': 'swipe', 'x': x, 'y': y, 'x2': x2, 'y2': y2, 'durationMs': ms};
    case 'global':
      final a = m.fields['a'];
      if (a is! String || !allowedGlobalActions.contains(a)) return null;
      return {'type': 'global', 'action': a};
    case 'text':
      final s = m.fields['s'], mode = m.fields['m'];
      if (s is! String || s.length > 2000) return null;
      if (mode is! String || !{'append', 'replace', 'backspace', 'enter'}.contains(mode)) return null;
      return {'type': 'text', 'text': s, 'action': mode};
    case 'launch':
      final p = m.fields['p'];
      if (p is! String || !RegExp(r'^[a-zA-Z][\w]*(\.[a-zA-Z_][\w]*)+$').hasMatch(p)) return null;
      return {'type': 'launch', 'packageName': p};
  }
  return null;
}
