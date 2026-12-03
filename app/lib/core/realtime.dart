import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'platform_info.dart';

class RealtimeEvent {
  RealtimeEvent(this.type, this.sessionId, this.from, this.data);
  factory RealtimeEvent.fromJson(Map<String, dynamic> j) => RealtimeEvent(
        j['type'] as String,
        j['session_id'] as String?,
        j['from'] as String?,
        (j['data'] as Map<String, dynamic>?) ?? const {},
      );
  final String type;
  final String? sessionId;
  final String? from;
  final Map<String, dynamic> data;
}

/// Keeps a WebSocket open to the server with exponential-backoff reconnect.
class RealtimeClient {
  RealtimeClient(this.api);
  final ApiClient api;
  final _events = StreamController<RealtimeEvent>.broadcast();
  final _connected = StreamController<bool>.broadcast();
  WebSocketChannel? _ch;
  bool _running = false;
  int _attempt = 0;
  bool isConnected = false;

  Stream<RealtimeEvent> get events => _events.stream;
  Stream<bool> get connection => _connected.stream;

  void start() {
    if (_running) return;
    _running = true;
    _connect();
  }

  Future<void> stop() async {
    _running = false;
    await _ch?.sink.close();
    _ch = null;
  }

  Future<void> _connect() async {
    if (!_running) return;
    try {
      final token = await api.accessToken();
      if (token == null) return;
      final wsUrl = api.baseUrl.replaceFirst(RegExp('^http'), 'ws');
      // Browsers cannot set headers on a WebSocket, so the browser preview sends
      // the token as a subprotocol (the server accepts both).
      final WebSocketChannel ch = PlatformInfo.isWeb
          ? WebSocketChannel.connect(Uri.parse('$wsUrl/v1/ws'), protocols: ['bearer.$token'])
          : IOWebSocketChannel.connect(Uri.parse('$wsUrl/v1/ws'),
              headers: {'Authorization': 'Bearer $token'}, pingInterval: const Duration(seconds: 20));
      await ch.ready;
      _ch = ch;
      _attempt = 0;
      _setConnected(true);
      ch.stream.listen(
        (msg) {
          try {
            _events.add(RealtimeEvent.fromJson(jsonDecode(msg as String) as Map<String, dynamic>));
          } catch (_) {}
        },
        onDone: _onClosed,
        onError: (_) => _onClosed(),
        cancelOnError: true,
      );
    } catch (_) {
      _onClosed();
    }
  }

  void _setConnected(bool v) {
    isConnected = v;
    _connected.add(v);
  }

  void _onClosed() {
    _ch = null;
    _setConnected(false);
    if (!_running) return;
    final delay = Duration(milliseconds: min(30000, 500 * pow(2, _attempt++).toInt()) + Random().nextInt(500));
    Timer(delay, _connect);
  }

  /// Sends a WebRTC signaling payload to the other party of [sessionId].
  void signal(String sessionId, Map<String, dynamic> data) {
    _ch?.sink.add(jsonEncode({'type': 'signal', 'session_id': sessionId, 'data': data}));
  }
}
