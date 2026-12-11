package com.alsaeeda.mediq.mediq_ai

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Native Android Keystore bridge for MEDIQ AI v4.0.0 (LocalKeyVaultService).
 *
 * - Hardware-backed AES-256-GCM wrapping key lives exclusively inside AndroidKeyStore.
 * - The wrapped 32-byte data-encryption master key is stored in noBackupFilesDir
 *   (isolated from mediq_knowledge.db and excluded from Android cloud/auto backup).
 * - Survives app restarts and device reboots while never exposing plaintext key material on disk.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.alsaeeda.mediq/keystore"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val DEFAULT_ALIAS = "mediq_ai_v4_aes256_master_key"
        private const val GCM_TAG_BITS = 128
        private const val GCM_IV_BYTES = 12
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                val alias = call.argument<String>("alias") ?: DEFAULT_ALIAS
                when (call.method) {
                    "getOrCreateMasterKey" -> {
                        val createIfMissing = call.argument<Boolean>("createIfMissing") ?: true
                        try {
                            val keyBytes = getOrCreateMasterKey(alias, createIfMissing)
                            if (keyBytes != null) {
                                result.success(Base64.encodeToString(keyBytes, Base64.NO_WRAP))
                            } else {
                                result.success(null)
                            }
                        } catch (e: Exception) {
                            result.error("KEYSTORE_ERROR", e.message, null)
                        }
                    }
                    "hasKey" -> {
                        result.success(wrappedKeyFile(alias).exists())
                    }
                    "deleteKey" -> {
                        try {
                            val f = wrappedKeyFile(alias)
                            if (f.exists()) f.delete()
                            val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
                            if (ks.containsAlias(alias)) {
                                ks.deleteEntry(alias)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("KEYSTORE_DELETE_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun wrappedKeyFile(alias: String): File {
        val safeAlias = alias.replace(Regex("[^a-zA-Z0-9_\\-]"), "_")
        val vaultDir = File(applicationContext.noBackupFilesDir, "mediq_keystore_vault")
        if (!vaultDir.exists()) vaultDir.mkdirs()
        return File(vaultDir, "${safeAlias}_wrapped.bin")
    }

    private fun getOrCreateWrappingKey(alias: String): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = ks.getKey(alias, null) as? SecretKey
        if (existing != null) return existing

        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            ANDROID_KEYSTORE
        )
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun getOrCreateMasterKey(alias: String, createIfMissing: Boolean): ByteArray? {
        val file = wrappedKeyFile(alias)
        val wrappingKey = getOrCreateWrappingKey(alias)

        if (file.exists()) {
            val blob = file.readBytes()
            if (blob.size <= GCM_IV_BYTES + 16) return null
            val iv = blob.copyOfRange(0, GCM_IV_BYTES)
            val cipherBytes = blob.copyOfRange(GCM_IV_BYTES, blob.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, wrappingKey, GCMParameterSpec(GCM_TAG_BITS, iv))
            return cipher.doFinal(cipherBytes)
        }

        if (!createIfMissing) return null

        val rawMasterKey = ByteArray(32)
        SecureRandom().nextBytes(rawMasterKey)

        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey)
        val iv = cipher.iv
        val encrypted = cipher.doFinal(rawMasterKey)

        val combined = ByteArray(iv.size + encrypted.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(encrypted, 0, combined, iv.size, encrypted.size)

        val tmp = File("${file.absolutePath}.tmp")
        tmp.writeBytes(combined)
        tmp.renameTo(file)

        return rawMasterKey
    }
}
