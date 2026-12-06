package ir.dpb.core

import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

object DpbCrypto {
    private val random = SecureRandom()
    /** Crockford base32: no I, L, O, U. 20 symbols = 100 bits. */
    private const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

    fun sha256Hex(text: String): String =
        java.security.MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
            .joinToString("") { "%02x".format(it) }

    fun randomBytes(n: Int) = ByteArray(n).also { random.nextBytes(it) }

    fun newPairingCode(): String = (1..20).map { ALPHABET[random.nextInt(32)] }.joinToString("")

    fun normalizeCode(code: String): String = code.uppercase()
        .replace("O", "0").replace("I", "1").replace("L", "1")
        .filter { it in ALPHABET }

    private fun hmac(key: ByteArray, data: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(data) }

    /** RFC 5869 HKDF-SHA256, single output block (32 bytes). */
    fun hkdf(ikm: ByteArray, salt: ByteArray, info: String): ByteArray {
        val prk = hmac(salt, ikm)
        return hmac(prk, info.toByteArray() + byteArrayOf(1))
    }

    private fun ikm(code: String) = normalizeCode(code).toByteArray()
    fun sessionKey(code: String, serverNonce: ByteArray, clientNonce: ByteArray, direction: String) =
        hkdf(ikm(code), serverNonce + clientNonce, "DPB1 $direction")
    fun bleKey(code: String) = hkdf(ikm(code), "DPB1".toByteArray(), "DPB1 ble")

    private fun gcm(mode: Int, key: ByteArray, nonce: ByteArray, data: ByteArray): ByteArray =
        Cipher.getInstance("AES/GCM/NoPadding").run {
            init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce)); doFinal(data)
        }

    fun counterNonce(counter: Long) = ByteArray(12).also {
        for (i in 0 until 8) it[11 - i] = (counter ushr (8 * i)).toByte()
    }

    fun seal(key: ByteArray, counter: Long, plain: ByteArray) = gcm(Cipher.ENCRYPT_MODE, key, counterNonce(counter), plain)
    fun open(key: ByteArray, counter: Long, sealed: ByteArray) = gcm(Cipher.DECRYPT_MODE, key, counterNonce(counter), sealed)

    /** BLE packet: 12 random nonce bytes, then ciphertext and tag. */
    fun sealPacket(key: ByteArray, plain: ByteArray): ByteArray {
        val nonce = randomBytes(12)
        return nonce + gcm(Cipher.ENCRYPT_MODE, key, nonce, plain)
    }
    fun openPacket(key: ByteArray, packet: ByteArray): ByteArray =
        gcm(Cipher.DECRYPT_MODE, key, packet.copyOfRange(0, 12), packet.copyOfRange(12, packet.size))
}
