// DEVELOPER BROWSER PREVIEW ONLY — never used by the Android or iOS app.
//
// Replaces the hardware-backed device key (Android Keystore / Secure Enclave)
// with a WebCrypto P-256 key so the real UI and server flows can be clicked
// through in a desktop browser. The private key is stored in localStorage and is
// NOT hardware-protected, which is acceptable only for local demos.
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:mdob_remote_native/mdob_remote_native.dart';
import 'package:web/web.dart' as web;

class WebDeviceKeyApi extends DeviceKeyApi {
  static const _storeKey = 'mdob.preview.device_key';
  static final _alg = {'name': 'ECDSA', 'namedCurve': 'P-256'}.jsify()!;
  static final _signAlg = {'name': 'ECDSA', 'hash': 'SHA-256'}.jsify()!;

  web.SubtleCrypto get _subtle => web.window.crypto.subtle;
  web.CryptoKey? _priv;
  String? _spki;

  Future<void> _load() async {
    if (_priv != null) return;
    final saved = web.window.localStorage.getItem(_storeKey);
    if (saved != null) {
      final m = jsonDecode(saved) as Map<String, dynamic>;
      _priv = await _subtle
          .importKey('jwk', (m['jwk'] as Map).jsify()! as JSObject, _alg, true, ['sign'.toJS].toJS)
          .toDart;
      _spki = m['spki'] as String;
      return;
    }
    final pair = (await _subtle.generateKey(_alg, true, ['sign'.toJS, 'verify'.toJS].toJS).toDart)! as JSObject;
    final publicKey = pair['publicKey']! as web.CryptoKey;
    final privateKey = pair['privateKey']! as web.CryptoKey;
    final spki = (await _subtle.exportKey('spki', publicKey).toDart) as JSArrayBuffer;
    final jwk = await _subtle.exportKey('jwk', privateKey).toDart;
    _priv = privateKey;
    _spki = base64Encode(spki.toDart.asUint8List());
    web.window.localStorage.setItem(_storeKey, jsonEncode({'spki': _spki, 'jwk': jwk.dartify()}));
  }

  @override
  Future<String> getOrCreatePublicKey() async {
    await _load();
    return _spki!;
  }

  @override
  Future<String> sign(Uint8List message) async {
    await _load();
    final raw = (await _subtle.sign(_signAlg, _priv!, message.toJS).toDart) as JSArrayBuffer;
    return base64Encode(_rawToDer(raw.toDart.asUint8List()));
  }

  @override
  Future<bool> verify(String publicKeySpki, Uint8List message, String signature) async {
    try {
      final pub = await _subtle
          .importKey('spki', base64Decode(publicKeySpki).toJS, _alg, false, ['verify'.toJS].toJS)
          .toDart;
      final raw = _derToRaw(base64Decode(signature));
      final ok = await _subtle.verify(_signAlg, pub, raw.toJS, message.toJS).toDart;
      return (ok as JSBoolean).toDart;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> deleteKey() async {
    web.window.localStorage.removeItem(_storeKey);
    _priv = null;
    _spki = null;
  }

  @override
  Future<bool> isHardwareBacked() async => false;

  // WebCrypto uses raw r||s; the server and native code use ASN.1 DER.
  static Uint8List _rawToDer(Uint8List raw) {
    List<int> intBytes(List<int> v) {
      var i = 0;
      while (i < v.length - 1 && v[i] == 0) {
        i++;
      }
      final t = v.sublist(i);
      return [0x02, ...(t[0] & 0x80 != 0 ? [t.length + 1, 0, ...t] : [t.length, ...t])];
    }

    final body = [...intBytes(raw.sublist(0, 32)), ...intBytes(raw.sublist(32))];
    return Uint8List.fromList([0x30, body.length, ...body]);
  }

  static Uint8List _derToRaw(Uint8List der) {
    var p = 2;
    final out = Uint8List(64);
    for (var k = 0; k < 2; k++) {
      final len = der[p + 1];
      var v = der.sublist(p + 2, p + 2 + len);
      if (v.length > 32) v = v.sublist(v.length - 32);
      out.setRange(32 * (k + 1) - v.length, 32 * (k + 1), v);
      p += 2 + len;
    }
    return out;
  }
}
