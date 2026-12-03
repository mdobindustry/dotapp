import Foundation
import Security
import Flutter

/// Device identity key: ECDSA P-256 in the Secure Enclave (falls back to a
/// Keychain key on the Simulator). The private key never leaves the device.
final class DeviceKeyStore: DeviceKeyApi {
  private let tag = "com.mdobindustry.remoteaccess.identity.v1".data(using: .utf8)!
  /// DER prefix that turns a raw uncompressed P-256 point into SubjectPublicKeyInfo.
  private static let spkiPrefix: [UInt8] = [
    0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
    0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
  ]
  private var usedSecureEnclave = false

  private func loadKey() -> SecKey? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: tag,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecReturnRef as String: true,
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let key = item else { return nil }
    return (key as! SecKey)
  }

  private func createKey(secureEnclave: Bool) throws -> SecKey {
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(
      nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, secureEnclave ? .privateKeyUsage : [], &error)
    else { throw error!.takeRetainedValue() as Error }
    var attrs: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: tag,
        kSecAttrAccessControl as String: access,
      ],
    ]
    if secureEnclave { attrs[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave }
    guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &error) else {
      throw error!.takeRetainedValue() as Error
    }
    usedSecureEnclave = secureEnclave
    return key
  }

  private func privateKey() throws -> SecKey {
    if let k = loadKey() { return k }
    do { return try createKey(secureEnclave: true) } catch { return try createKey(secureEnclave: false) }
  }

  func getOrCreatePublicKey() throws -> String {
    let key = try privateKey()
    guard let pub = SecKeyCopyPublicKey(key) else { throw PigeonError(code: "key", message: "no public key", details: nil) }
    var error: Unmanaged<CFError>?
    guard let raw = SecKeyCopyExternalRepresentation(pub, &error) as Data? else { throw error!.takeRetainedValue() as Error }
    return (Data(DeviceKeyStore.spkiPrefix) + raw).base64EncodedString()
  }

  func sign(message: FlutterStandardTypedData) throws -> String {
    let key = try privateKey()
    var error: Unmanaged<CFError>?
    guard let sig = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message.data as CFData, &error) as Data?
    else { throw error!.takeRetainedValue() as Error }
    return sig.base64EncodedString() // ASN.1 DER
  }

  func verify(publicKeySpki: String, message: FlutterStandardTypedData, signature: String) throws -> Bool {
    guard let spki = Data(base64Encoded: publicKeySpki), spki.count == 91,
          Array(spki.prefix(26)) == DeviceKeyStore.spkiPrefix,
          let sig = Data(base64Encoded: signature) else { return false }
    let attrs: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
      kSecAttrKeySizeInBits as String: 256,
    ]
    guard let pub = SecKeyCreateWithData(spki.suffix(65) as CFData, attrs as CFDictionary, nil) else { return false }
    return SecKeyVerifySignature(pub, .ecdsaSignatureMessageX962SHA256, message.data as CFData, sig as CFData, nil)
  }

  func deleteKey() throws {
    let query: [String: Any] = [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag]
    SecItemDelete(query as CFDictionary)
  }

  func isHardwareBacked() throws -> Bool {
    _ = try privateKey()
    guard let key = loadKey(), let attrs = SecKeyCopyAttributes(key) as? [String: Any] else { return false }
    return (attrs[kSecAttrTokenID as String] as? String) == (kSecAttrTokenIDSecureEnclave as String)
  }
}
