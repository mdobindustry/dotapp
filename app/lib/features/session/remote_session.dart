import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mdob_remote_native/mdob_remote_native.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/crypto.dart';
import '../../core/realtime.dart';
import '../../core/services.dart';
import '../../design_system/widgets.dart';
import 'protocol.dart';
import '../../core/platform_info.dart';

enum SessionRole { controller, remote }

enum SessionPhase { waitingApproval, connecting, connected, reconnecting, ended }

class FileProgress {
  FileProgress(this.id, this.name, this.size, this.incoming);
  final String id;
  final String name;
  final int size;
  final bool incoming;
  int done = 0;
  String? savedTo;
  String? error;
  double get fraction => size == 0 ? 1 : done / size;
}

/// One end-to-end-encrypted remote session (either role).
///
/// Security:
///  * The DTLS fingerprint in every SDP is signed with this device's hardware key
///    and verified against the peer key pinned at pairing; the signaling server
///    therefore cannot insert itself into the media/data path.
///  * On the remote side every input message is validated (validateInput) and
///    only applied while the visible session overlay is active.
class RemoteSession extends ChangeNotifier {
  RemoteSession({
    required this.services,
    required this.role,
    required this.sessionId,
    required this.peerDeviceId,
    required this.peerName,
  });

  final AppServices services;
  final SessionRole role;
  final String sessionId;
  final String peerDeviceId;
  final String peerName;

  SessionPhase phase = SessionPhase.waitingApproval;
  String? endReason;
  String? error;
  final renderer = RTCVideoRenderer();
  Size videoSize = Size.zero;
  Quality quality = Quality.unknown;
  bool relayed = false;
  double? rttMs;
  DeviceStatus? remoteStatus;
  List<AppEntry> remoteApps = [];
  final List<NotificationInfo> notifications = [];
  final Map<String, FileProgress> transfers = {};
  bool shareNotifications = false;
  DateTime? connectedAt;

  RTCPeerConnection? _pc;
  RTCDataChannel? _control, _meta, _file;
  MediaStream? _localStream;
  StreamSubscription<RealtimeEvent>? _sub;
  final List<RTCIceCandidate> _pendingIce = [];
  bool _remoteDescSet = false;
  Timer? _statsTimer, _statusTimer;
  final _host = RemoteHostApi();
  String? _peerKey;

  // incoming file state
  IOSink? _rxSink;
  File? _rxFile;
  FileProgress? _rx;
  Sink<List<int>>? _rxHashSink;
  _DigestSink? _rxDigest;

  bool get isController => role == SessionRole.controller;

  void _set(SessionPhase p) {
    phase = p;
    notifyListeners();
  }

  Future<void> _init() async {
    await renderer.initialize();
    _peerKey = (await services.store.pinnedKeys())[peerDeviceId];
    _sub = services.realtime.events.where((e) => e.sessionId == sessionId).listen(_onEvent);
  }

  // =========================== CONTROLLER ===========================

  /// Requests the session; the connection starts when the remote accepts.
  static Future<RemoteSession> startAsController(AppServices s, String remoteId, String remoteName) async {
    final r = await s.api.requestSession(remoteId);
    final rs = RemoteSession(
        services: s, role: SessionRole.controller, sessionId: r['session_id'] as String, peerDeviceId: remoteId, peerName: remoteName);
    await rs._init();
    if (rs._peerKey == null) {
      await rs.end('error', message: 'This device is not paired from this phone. Pair again to connect securely.');
    }
    return rs;
  }

  Future<void> _controllerConnect() async {
    _set(SessionPhase.connecting);
    final pc = await _createPc();
    _control = await pc.createDataChannel('control', RTCDataChannelInit()..ordered = true);
    _meta = await pc.createDataChannel('meta', RTCDataChannelInit()..ordered = true);
    _file = await pc.createDataChannel('file', RTCDataChannelInit()..ordered = true);
    _wireChannels();
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    pc.onTrack = (e) {
      if (e.track.kind == 'video') {
        if (e.streams.isNotEmpty) {
          renderer.srcObject = e.streams.first;
        } else {
          createLocalMediaStream('remote').then((ms) {
            ms.addTrack(e.track);
            renderer.srcObject = ms;
          });
        }
      }
    };
    renderer.onResize = () {
      videoSize = Size(renderer.videoWidth.toDouble(), renderer.videoHeight.toDouble());
      notifyListeners();
    };
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _sendSignedSdp('offer', offer);
  }

  // ============================ REMOTE ============================

  static Future<RemoteSession> acceptAsRemote(AppServices s, String sessionId, String controllerId, String controllerName) async {
    final rs = RemoteSession(
        services: s, role: SessionRole.remote, sessionId: sessionId, peerDeviceId: controllerId, peerName: controllerName);
    await rs._init();
    if (rs._peerKey == null) {
      await s.api.declineSession(sessionId).catchError((_) {});
      rs.error = 'This controller is not paired with this device.';
      rs._set(SessionPhase.ended);
      return rs;
    }
    rs._set(SessionPhase.connecting);
    try {
      await rs._startCapture();
      await s.api.acceptSession(sessionId);
    } catch (e) {
      await rs.end('os_capture_stopped', message: 'Screen sharing was not started: $e');
    }
    return rs;
  }

  Future<void> _startCapture() async {
    if (!PlatformInfo.isAndroid) {
      throw 'iPhone/iPad screen sharing uses the dotapp broadcast extension (Control Center › Screen Recording › dotapp).';
    }
    // 1) System consent dialog ("Start now"). Cannot be bypassed — by design.
    final ok = await Helper.requestCapturePermission();
    if (!ok) throw 'Permission to share the screen was declined.';
    // 2) Visible foreground service with Stop action (required on Android 10+ / 14+).
    //    It must be running before the projection is created.
    await _host.startCaptureService(peerName);
    // 3) Start capturing (retry once while the service finishes starting).
    for (var attempt = 0;; attempt++) {
      await Future<void>.delayed(Duration(milliseconds: attempt == 0 ? 400 : 1200));
      try {
        _localStream = await navigator.mediaDevices.getDisplayMedia({'video': true, 'audio': false});
        break;
      } catch (e) {
        if (attempt >= 2) rethrow;
      }
    }
    // 4) Red border + End session button above all apps; enables input.
    await _host.showSessionOverlay(peerName);
    RemoteHostEvents.setUp(_RemoteEvents(this));
  }

  Future<void> _remoteAnswer(Map<String, dynamic> offer) async {
    final pc = await _createPc();
    pc.onDataChannel = (ch) {
      switch (ch.label) {
        case 'control':
          _control = ch;
        case 'meta':
          _meta = ch;
        case 'file':
          _file = ch;
      }
      _wireChannel(ch);
    };
    final track = _localStream!.getVideoTracks().first;
    final sender = await pc.addTrack(track, _localStream!);
    await pc.setRemoteDescription(RTCSessionDescription(offer['sdp'] as String, 'offer'));
    _remoteDescSet = true;
    await _flushIce();
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    await _sendSignedSdp('answer', answer);
    // Bandwidth/quality limits: readable text at moderate bitrate.
    try {
      final p = sender.parameters;
      if (p.encodings != null && p.encodings!.isNotEmpty) {
        p.encodings![0]
          ..maxBitrate = 2500000
          ..maxFramerate = 24
          ..scaleResolutionDownBy = 1.5;
        await sender.setParameters(p);
      }
    } catch (_) {}
    _statusTimer = Timer.periodic(const Duration(seconds: 5), (_) => _sendStatus());
  }

  Future<void> _sendStatus() async {
    try {
      final s = await _host.getDeviceStatus();
      _sendMeta('status', {
        'battery': s.batteryLevel,
        'charging': s.charging,
        'network': s.network,
        'w': s.screenWidth,
        'h': s.screenHeight,
      });
    } catch (_) {}
  }

  Future<void> setShareNotifications(bool v) async {
    shareNotifications = v;
    await _host.setNotificationForwarding(v);
    notifyListeners();
  }

  Future<void> _applyControl(ControlMessage m) async {
    if (m.type == 'apps') {
      final apps = await _host.listLaunchableApps();
      _sendMeta('apps', {
        'list': [for (final a in apps) {'p': a.packageName, 'l': a.label}]
      });
      return;
    }
    final f = validateInput(m);
    if (f == null) return; // not allowed -> dropped
    await _host.performInput(InputCommand(
      type: f['type']! as String,
      x: f['x'] as double?,
      y: f['y'] as double?,
      x2: f['x2'] as double?,
      y2: f['y2'] as double?,
      durationMs: f['durationMs'] as int?,
      text: f['text'] as String?,
      action: f['action'] as String?,
      packageName: f['packageName'] as String?,
    ));
  }

  // ============================ SHARED ============================

  Future<RTCPeerConnection> _createPc() async {
    final ice = await services.api.iceServers();
    final pc = await createPeerConnection({'iceServers': ice, 'sdpSemantics': 'unified-plan', 'bundlePolicy': 'max-bundle'});
    _pc = pc;
    pc.onIceCandidate = (cand) {
      if (cand.candidate == null) return;
      services.realtime.signal(sessionId, {
        'kind': 'ice',
        'candidate': cand.candidate,
        'sdpMid': cand.sdpMid,
        'sdpMLineIndex': cand.sdpMLineIndex,
      });
    };
    pc.onConnectionState = (st) {
      switch (st) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          connectedAt ??= DateTime.now();
          _set(SessionPhase.connected);
          _startStats();
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          _set(SessionPhase.reconnecting);
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          end('network_lost', message: 'Connection lost.');
        default:
          break;
      }
    };
    return pc;
  }

  Future<void> _sendSignedSdp(String kind, RTCSessionDescription d) async {
    final fp = sdpFingerprint(d.sdp ?? '');
    if (fp == null) throw StateError('SDP without DTLS fingerprint');
    final sig = await services.key.sign(SignedMessages.sdp(sessionId, isController ? 'controller' : 'remote', fp));
    services.realtime.signal(sessionId, {'kind': kind, 'sdp': d.sdp, 'sig': sig});
  }

  /// Verifies the peer's SDP signature against the key pinned at pairing.
  Future<bool> _verifySdp(Map<String, dynamic> data, String peerRole) async {
    final sdp = data['sdp'] as String?, sig = data['sig'] as String?;
    final key = _peerKey;
    if (sdp == null || sig == null || key == null) return false;
    final fp = sdpFingerprint(sdp);
    if (fp == null) return false;
    return services.key.verify(key, SignedMessages.sdp(sessionId, peerRole, fp), sig);
  }

  Future<void> _onEvent(RealtimeEvent e) async {
    switch (e.type) {
      case 'session.accepted':
        if (isController) await _controllerConnect();
      case 'session.declined':
        await _teardown('declined', notifyServer: false);
      case 'session.ended':
        await _teardown((e.data['reason'] as String?) ?? 'ended', notifyServer: false);
      case 'signal':
        if (e.from != peerDeviceId) return;
        final d = e.data;
        switch (d['kind']) {
          case 'offer' when !isController:
            if (!await _verifySdp(d, 'controller')) {
              await end('error', message: 'Security check failed: controller identity did not match. Session stopped.');
              return;
            }
            await _remoteAnswer(d);
          case 'answer' when isController:
            if (!await _verifySdp(d, 'remote')) {
              await end('error', message: 'Security check failed: remote device identity did not match. Session stopped.');
              return;
            }
            await _pc?.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, 'answer'));
            _remoteDescSet = true;
            await _flushIce();
          case 'ice':
            final cand = RTCIceCandidate(d['candidate'] as String?, d['sdpMid'] as String?, d['sdpMLineIndex'] as int?);
            if (_remoteDescSet && _pc != null) {
              await _pc!.addCandidate(cand);
            } else {
              _pendingIce.add(cand);
            }
        }
    }
  }

  Future<void> _flushIce() async {
    for (final cand in _pendingIce) {
      await _pc?.addCandidate(cand);
    }
    _pendingIce.clear();
  }

  void _wireChannels() {
    for (final ch in [_control, _meta, _file]) {
      if (ch != null) _wireChannel(ch);
    }
  }

  void _wireChannel(RTCDataChannel ch) {
    ch.onMessage = (msg) {
      if (ch.label == 'file') {
        _onFileMessage(msg);
        return;
      }
      if (msg.isBinary) return;
      final m = ControlMessage.decode(msg.text);
      if (m == null) return;
      if (ch.label == 'control' && !isController) {
        _applyControl(m);
      } else if (ch.label == 'meta') {
        _onMeta(m);
      }
    };
  }

  void _onMeta(ControlMessage m) {
    switch (m.type) {
      case 'status' when isController:
        remoteStatus = DeviceStatus(
          batteryLevel: (m.fields['battery'] as num?)?.toInt() ?? -1,
          charging: m.fields['charging'] == true,
          network: (m.fields['network'] ?? 'unknown') as String,
          screenWidth: (m.fields['w'] as num?)?.toInt() ?? 0,
          screenHeight: (m.fields['h'] as num?)?.toInt() ?? 0,
        );
      case 'apps' when isController:
        remoteApps = [
          for (final a in (m.fields['list'] as List? ?? const []))
            AppEntry(packageName: (a as Map)['p'] as String, label: a['l'] as String)
        ];
      case 'notif' when isController:
        notifications.insert(
            0,
            NotificationInfo(
                appName: (m.fields['app'] ?? '') as String,
                title: (m.fields['title'] ?? '') as String,
                text: (m.fields['text'] ?? '') as String,
                postedAt: (m.fields['at'] as num?)?.toInt() ?? 0));
        if (notifications.length > 50) notifications.removeLast();
      case 'bye':
        _teardown((m.fields['reason'] ?? 'ended') as String, notifyServer: false);
    }
    notifyListeners();
  }

  void _sendMeta(String type, [Map<String, dynamic> f = const {}]) {
    final ch = _meta;
    if (ch == null || ch.state != RTCDataChannelState.RTCDataChannelOpen) return;
    ch.send(RTCDataChannelMessage(ControlMessage(type, f).encode()));
  }

  /// Controller: sends an input command to the remote device.
  void send(ControlMessage m) {
    final ch = _control;
    if (ch == null || ch.state != RTCDataChannelState.RTCDataChannelOpen) return;
    ch.send(RTCDataChannelMessage(m.encode()));
  }

  void _startStats() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final pc = _pc;
      if (pc == null) return;
      try {
        final reports = await pc.getStats();
        String? localId, remoteId;
        double? rtt;
        for (final r in reports) {
          if (r.type == 'candidate-pair' && (r.values['state'] == 'succeeded') && (r.values['nominated'] == true)) {
            final v = r.values['currentRoundTripTime'];
            if (v is num) rtt = v * 1000;
            localId = r.values['localCandidateId'] as String?;
            remoteId = r.values['remoteCandidateId'] as String?;
          }
        }
        var isRelay = false;
        for (final r in reports) {
          if ((r.id == localId || r.id == remoteId) && r.values['candidateType'] == 'relay') isRelay = true;
        }
        rttMs = rtt;
        relayed = isRelay;
        quality = qualityFrom(rttMs: rtt);
        notifyListeners();
      } catch (_) {}
    });
  }

  // ============================ FILES ============================

  /// Sends a file to the peer over the encrypted "file" data channel.
  Future<void> sendFile(File f, String name) async {
    final ch = _file;
    if (ch == null || ch.state != RTCDataChannelState.RTCDataChannelOpen) throw 'Not connected';
    final size = await f.length();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final p = transfers[id] = FileProgress(id, name, size, false);
    notifyListeners();
    ch.send(RTCDataChannelMessage(jsonEncode({'t': 'offer', 'id': id, 'name': name, 'size': size})));
    final digest = _DigestSink();
    final hasher = c.sha256.startChunkedConversion(digest);
    await for (final chunk in f.openRead()) {
      for (var i = 0; i < chunk.length; i += 16 * 1024) {
        final part = Uint8List.fromList(chunk.sublist(i, (i + 16 * 1024).clamp(0, chunk.length)));
        while ((ch.bufferedAmount ?? 0) > 1024 * 1024) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        ch.send(RTCDataChannelMessage.fromBinary(part));
        hasher.add(part);
        p.done += part.length;
      }
      notifyListeners();
    }
    hasher.close();
    ch.send(RTCDataChannelMessage(jsonEncode({'t': 'end', 'id': id, 'sha256': digest.value.toString()})));
    p.savedTo = 'Sent';
    notifyListeners();
  }

  Future<void> _onFileMessage(RTCDataChannelMessage msg) async {
    if (msg.isBinary) {
      if (_rx == null) return;
      _rxSink?.add(msg.binary);
      _rxHashSink?.add(msg.binary);
      _rx!.done += msg.binary.length;
      if (_rx!.done % (256 * 1024) < msg.binary.length) notifyListeners();
      return;
    }
    final j = jsonDecode(msg.text) as Map<String, dynamic>;
    if (j['t'] == 'offer') {
      final size = (j['size'] as num).toInt();
      if (size > 2 * 1024 * 1024 * 1024) return; // 2 GB cap
      final dir = await getTemporaryDirectory();
      _rxFile = File('${dir.path}/mdob_rx_${j['id']}');
      _rxSink = _rxFile!.openWrite();
      _rxDigest = _DigestSink();
      _rxHashSink = c.sha256.startChunkedConversion(_rxDigest!);
      _rx = transfers[j['id'] as String] = FileProgress(j['id'] as String, j['name'] as String, size, true);
      notifyListeners();
    } else if (j['t'] == 'end' && _rx != null) {
      final p = _rx!;
      await _rxSink?.close();
      _rxHashSink?.close();
      if (_rxDigest!.value.toString() != j['sha256']) {
        p.error = 'Integrity check failed — file discarded';
        await _rxFile?.delete();
      } else {
        final name = p.name.split(RegExp(r'[\\/]')).last;
        p.savedTo = await _host.saveToDownloads(_rxFile!.path, name, '');
      }
      _rx = null;
      notifyListeners();
    }
  }

  // ============================ ENDING ============================

  /// Ends the session from this side (also used by the emergency stop).
  Future<void> end(String reason, {String? message}) async {
    error ??= message;
    _sendMeta('bye', {'reason': reason});
    await _teardown(reason, notifyServer: true);
  }

  Future<void> _teardown(String reason, {required bool notifyServer}) async {
    if (phase == SessionPhase.ended) return;
    endReason = reason;
    phase = SessionPhase.ended;
    _statsTimer?.cancel();
    _statusTimer?.cancel();
    if (notifyServer) {
      unawaited(services.api.endSession(sessionId, reason).catchError((_) {}));
    }
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
    for (final t in _localStream?.getTracks() ?? <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _localStream?.dispose();
    _localStream = null;
    if (!isController && PlatformInfo.isAndroid) {
      RemoteHostEvents.setUp(null);
      await _host.hideSessionOverlay().catchError((_) {});
      await _host.stopCaptureService().catchError((_) {});
    }
    await _sub?.cancel();
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (phase != SessionPhase.ended) end('user_ended');
    _disposed = true;
    renderer.dispose();
    super.dispose();
  }

  void _forwardNotification(NotificationInfo n) {
    _sendMeta('notif', {'app': n.appName, 'title': n.title, 'text': n.text, 'at': n.postedAt});
  }
}

class _RemoteEvents implements RemoteHostEvents {
  _RemoteEvents(this.s);
  final RemoteSession s;
  @override
  void onEmergencyStop() => s.end('emergency_stop');
  @override
  void onNotification(NotificationInfo info) => s._forwardNotification(info);
}

class _DigestSink implements Sink<c.Digest> {
  late c.Digest value;
  @override
  void add(c.Digest data) => value = data;
  @override
  void close() {}
}
