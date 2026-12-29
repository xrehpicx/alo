package com.yapdictate.android.core

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Files that only Yap on this phone can read. The key is made in Android's keystore and never leaves
 * it, so a copy of the files is worth nothing anywhere else.
 */
internal class Vault(private val key: () -> SecretKey = ::phoneKey) {

    /** What's in [file], or null if there's no such file. Throws [Unreadable] if it isn't what was written there. */
    fun read(file: File): ByteArray? {
        if (!file.exists()) return null
        // More than is ever written can't be what was written.
        val bytes = try { readBytesBounded(file, MAX_BYTES) } catch (e: FileTooLargeException) { throw Unreadable() }
        if (bytes.size < IV_BYTES + TAG_BITS / 8) throw Unreadable()
        return try {
            cipher(Cipher.DECRYPT_MODE, file, GCMParameterSpec(TAG_BITS, bytes, 0, IV_BYTES)).doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES)
        } catch (e: GeneralSecurityException) {
            throw Unreadable()
        }
    }

    /** All of it or none: what was there before stays until the new one is complete. Throws [FileTooLargeException] if [read] wouldn't take it. */
    fun write(file: File, plain: ByteArray) {
        val cipher = cipher(Cipher.ENCRYPT_MODE, file, null)
        check(writeBytesBounded(file, cipher.iv + cipher.doFinal(plain), MAX_BYTES)) { "couldn't replace ${file.name}" }
    }

    class Unreadable : Exception("not readable")

    private fun cipher(mode: Int, file: File, iv: GCMParameterSpec?): Cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
        if (iv == null) init(mode, key()) else init(mode, key(), iv)
        // One person's file can't be passed off as another's.
        updateAAD(file.name.toByteArray())
    }

    companion object {
        /** The most any of them may be. The largest are all your notes, and one chat of 2,000 messages. */
        const val MAX_BYTES = 16 * 1024 * 1024
        private const val IV_BYTES = 12
        private const val TAG_BITS = 128
        private const val ALIAS = "yap-people"

        /** One at a time: two that find no key would each make one, and only the last would be kept. */
        @Synchronized
        private fun phoneKey(): SecretKey {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
                init(
                    KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256)
                        .build()
                )
                generateKey()
            }
        }
    }
}
