/// Data objects returned by the MDOB API (see docs/api/openapi.yaml).
library;

class Device {
  Device.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String,
        platform = j['platform'] as String,
        model = (j['model'] ?? '') as String,
        osVersion = (j['os_version'] ?? '') as String,
        publicKey = j['public_key'] as String,
        online = (j['online'] ?? false) as bool,
        lastSeenAt = j['last_seen_at'] == null ? null : DateTime.parse(j['last_seen_at'] as String),
        isCurrent = (j['is_current'] ?? false) as bool,
        ownedByMe = (j['owned_by_me'] ?? false) as bool,
        controlGrantId = j['control_grant_id'] as String?,
        controlledByGrantId = j['controlled_by_grant_id'] as String?;

  final String id;
  final String name;
  final String platform;
  final String model;
  final String osVersion;
  final String publicKey;
  final bool online;
  final DateTime? lastSeenAt;
  final bool isCurrent;
  final bool ownedByMe;
  final String? controlGrantId;
  final String? controlledByGrantId;

  bool get isAndroid => platform == 'android';
  bool get canControl => controlGrantId != null;

  /// What a controller can do with this device as the remote side.
  String get capabilityLabel => isAndroid ? 'Full control' : 'View & assist';
}

class Peer {
  Peer.fromJson(Map<String, dynamic> j)
      : deviceId = j['device_id'] as String,
        name = j['name'] as String,
        platform = j['platform'] as String,
        model = (j['model'] ?? '') as String,
        publicKey = j['public_key'] as String,
        ownerName = (j['owner_name'] ?? '') as String;
  final String deviceId;
  final String name;
  final String platform;
  final String model;
  final String publicKey;
  final String ownerName;
}

class TrustGrant {
  TrustGrant.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        direction = j['direction'] as String,
        peerDeviceId = j['peer_device_id'] as String,
        peerName = j['peer_name'] as String,
        peerPlatform = j['peer_platform'] as String,
        peerOnline = (j['peer_online'] ?? false) as bool,
        createdAt = DateTime.parse(j['created_at'] as String);
  final String id;
  final String direction; // can_control | controlled_by
  final String peerDeviceId;
  final String peerName;
  final String peerPlatform;
  final bool peerOnline;
  final DateTime createdAt;
}

class SessionRecord {
  SessionRecord.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        status = j['status'] as String,
        role = j['role'] as String,
        requestedAt = DateTime.parse(j['requested_at'] as String),
        startedAt = j['started_at'] == null ? null : DateTime.parse(j['started_at'] as String),
        endedAt = j['ended_at'] == null ? null : DateTime.parse(j['ended_at'] as String),
        endReason = j['end_reason'] as String?,
        controllerDeviceId = j['controller_device_id'] as String,
        controllerName = j['controller_device_name'] as String,
        remoteName = j['remote_device_name'] as String;
  final String id;
  final String status;
  final String role;
  final DateTime requestedAt;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final String? endReason;
  final String controllerDeviceId;
  final String controllerName;
  final String remoteName;

  Duration? get duration => startedAt != null && endedAt != null ? endedAt!.difference(startedAt!) : null;
}

class AuditEvent {
  AuditEvent.fromJson(Map<String, dynamic> j)
      : type = j['type'] as String,
        deviceName = (j['device_name'] ?? '') as String,
        createdAt = DateTime.parse(j['created_at'] as String);
  final String type;
  final String deviceName;
  final DateTime createdAt;

  String get label => switch (type) {
        'auth.sign_in' => 'Signed in',
        'auth.sign_out' => 'Signed out',
        'auth.refresh_reuse_detected' => 'Suspicious token reuse blocked',
        'pairing.created' => 'Pairing code created',
        'pairing.claimed' => 'Pairing code used',
        'pairing.approved' => 'Pairing approved',
        'pairing.rejected' => 'Pairing rejected',
        'trust.revoked' => 'Access revoked',
        'device.removed' => 'Device removed',
        'session.requested' => 'Session requested',
        'session.accepted' => 'Session accepted',
        'session.declined' => 'Session declined',
        'session.ended' => 'Session ended',
        _ => type,
      };
}
