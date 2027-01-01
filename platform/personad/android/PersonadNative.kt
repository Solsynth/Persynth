package dev.solsynth.pet.personad

import personadmobile.Personadmobile

/**
 * Thin wrapper around the gomobile-bound Go runtime.
 *
 * `personadmobile.aar` is produced by `scripts/build-personad-mobile.sh android`
 * in LightBeam. Generated Java package is `personadmobile` and the binding
 * class is `Personadmobile` with static methods:
 *   start(String configPath), stop(), statusJSON(), runtimeJSON(),
 *   registerProvider(String name, String url, String token),
 *   unregisterProvider(String name).
 */
object PersonadNative {
    @Volatile
    private var started = false

    fun start(configPath: String): Boolean {
        if (started) return true
        return try {
            Personadmobile.start(configPath)
            started = true
            true
        } catch (error: Exception) {
            android.util.Log.e("PersonadNative", "personad start failed", error)
            false
        }
    }

    fun stop() {
        if (!started) return
        try {
            Personadmobile.stop()
        } catch (_: Exception) {
        }
        started = false
    }

    fun runtimeJson(): String? = try {
        Personadmobile.runtimeJSON().takeIf { it.isNotBlank() }
    } catch (_: Exception) {
        null
    }

    fun statusJson(): String = try {
        Personadmobile.statusJSON()
    } catch (_: Exception) {
        """{"running":false}"""
    }

    fun registerProvider(name: String, url: String, token: String): Boolean = try {
        Personadmobile.registerProvider(name, url, token)
        true
    } catch (error: Exception) {
        android.util.Log.w("PersonadNative", "registerProvider failed: $error")
        false
    }

    fun unregisterProvider(name: String) {
        try {
            Personadmobile.unregisterProvider(name)
        } catch (_: Exception) {
        }
    }
}
