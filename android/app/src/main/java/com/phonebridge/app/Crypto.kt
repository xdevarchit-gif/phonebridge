package com.phonebridge.app

import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** AES-256-GCM with a key derived from the pairing code (HKDF-SHA256). Matches CryptoKit on the Mac. */
object Crypto {
    private val random = SecureRandom()

    fun normalize(code: String): String = code.uppercase().filter { it.isLetterOrDigit() }

    private fun hmac(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return mac.doFinal(data)
    }

    fun deriveKey(code: String): SecretKey {
        val prk = hmac("PhoneBridge-v1".toByteArray(), normalize(code).toByteArray())
        val okm = hmac(prk, "session".toByteArray() + byteArrayOf(1))
        return SecretKeySpec(okm, "AES")
    }

    fun seal(key: SecretKey, plain: ByteArray): ByteArray {
        val nonce = ByteArray(12).also { random.nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(128, nonce))
        return nonce + cipher.doFinal(plain)
    }

    fun open(key: SecretKey, data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
        return cipher.doFinal(data, 12, data.size - 12)
    }
}
