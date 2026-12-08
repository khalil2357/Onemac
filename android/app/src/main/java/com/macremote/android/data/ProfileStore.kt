package com.macremote.android.data

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.macremote.android.model.PairedMacProfile
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.UUID

class ProfileStore(context: Context) {
    private val json = Json { ignoreUnknownKeys = true }

    private val prefs: SharedPreferences = try {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "mac_remote_secure_prefs",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
    } catch (_: Exception) {
        context.getSharedPreferences("mac_remote_prefs_fallback", Context.MODE_PRIVATE)
    }

    fun getOrCreateDeviceId(): String {
        val existing = prefs.getString(KEY_DEVICE_ID, null)
        if (!existing.isNullOrBlank()) return existing
        val created = UUID.randomUUID().toString()
        prefs.edit().putString(KEY_DEVICE_ID, created).apply()
        return created
    }

    fun listProfiles(): List<PairedMacProfile> {
        val raw = prefs.getString(KEY_PROFILES, null) ?: return emptyList()
        return try {
            json.decodeFromString<List<PairedMacProfile>>(raw)
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun saveProfile(profile: PairedMacProfile) {
        val current = listProfiles().filterNot {
            it.fingerprintSha256.equals(profile.fingerprintSha256, ignoreCase = true)
        } + profile
        prefs.edit().putString(KEY_PROFILES, json.encodeToString(current)).apply()
    }

    fun removeProfile(fingerprintSha256: String) {
        val updated = listProfiles().filterNot {
            it.fingerprintSha256.equals(fingerprintSha256, ignoreCase = true)
        }
        prefs.edit().putString(KEY_PROFILES, json.encodeToString(updated)).apply()
    }

    companion object {
        private const val KEY_DEVICE_ID = "device_id"
        private const val KEY_PROFILES = "paired_profiles"
    }
}
