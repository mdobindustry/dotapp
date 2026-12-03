package com.mdobindustry.remote.mdob_remote_native

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import android.util.Base64
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec

/**
 * Device identity key: ECDSA P-256 generated inside Android Keystore (StrongBox when
 * available). The private key is non-exportable; only signatures leave the keystore.
 */
class DeviceKeyStore(private val context: Context) : DeviceKeyApi {
    private val alias = "mdob_device_identity_v1"
    private val keyStore: KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun generate(strongBox: Boolean) {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) spec.setIsStrongBoxBacked(true)
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
            initialize(spec.build())
            generateKeyPair()
        }
    }

    private fun ensureKey() {
        if (keyStore.containsAlias(alias)) return
        val hasStrongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)
        try {
            generate(strongBox = hasStrongBox)
        } catch (e: Exception) {
            if (hasStrongBox && (e is StrongBoxUnavailableException || e.cause is StrongBoxUnavailableException)) {
                generate(strongBox = false)
            } else if (hasStrongBox) {
                generate(strongBox = false)
            } else {
                throw e
            }
        }
    }

    override fun getOrCreatePublicKey(): String {
        ensureKey()
        val cert = keyStore.getCertificate(alias)
        return Base64.encodeToString(cert.publicKey.encoded, Base64.NO_WRAP) // X.509 SPKI DER
    }

    override fun sign(message: ByteArray): String {
        ensureKey()
        val key = keyStore.getKey(alias, null) as PrivateKey
        val sig = Signature.getInstance("SHA256withECDSA").apply {
            initSign(key)
            update(message)
        }.sign() // ASN.1 DER
        return Base64.encodeToString(sig, Base64.NO_WRAP)
    }

    override fun verify(publicKeySpki: String, message: ByteArray, signature: String): Boolean = try {
        val pub = KeyFactory.getInstance("EC").generatePublic(
            X509EncodedKeySpec(Base64.decode(publicKeySpki, Base64.NO_WRAP)),
        )
        Signature.getInstance("SHA256withECDSA").run {
            initVerify(pub)
            update(message)
            verify(Base64.decode(signature, Base64.NO_WRAP))
        }
    } catch (_: Exception) {
        false
    }

    override fun deleteKey() {
        if (keyStore.containsAlias(alias)) keyStore.deleteEntry(alias)
    }

    override fun isHardwareBacked(): Boolean = try {
        ensureKey()
        val key = keyStore.getKey(alias, null) as PrivateKey
        val info = KeyFactory.getInstance(key.algorithm, "AndroidKeyStore").getKeySpec(key, KeyInfo::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            info.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
        } else {
            @Suppress("DEPRECATION")
            info.isInsideSecureHardware
        }
    } catch (_: Exception) {
        false
    }
}
