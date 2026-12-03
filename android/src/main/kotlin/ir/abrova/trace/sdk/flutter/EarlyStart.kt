package ir.abrova.trace.sdk.flutter

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import ir.abrova.trace.sdk.AbrovaTrace
import ir.abrova.trace.sdk.AbrovaTraceConfig
import org.json.JSONObject

/**
 * Starts the Android SDK when the app's process starts, before any Dart code runs, with the configuration the app's
 * Dart code gave at its last launch. Without it, a Java/Kotlin crash in the first seconds of a launch (before Dart
 * calls init) is only seen later through Android's exit records, without its stack.
 *
 * The first launch after install has no saved configuration: nothing starts early. When Dart calls init, the SDK
 * takes that configuration (AbrovaTrace.init replaces an earlier one). After an app update the saved release gets the
 * new version and build number; when that cannot be done, nothing starts early (no crash under the wrong release).
 */
internal object EarlyStart {
    private const val PREFS = "ir.abrova.trace.flutter"
    private const val KEY = "last_config"

    /** Kept after each init from Dart, for the next launch. Never throws. */
    fun save(context: Context, config: AbrovaTraceConfig) {
        try {
            val (name, code) = appVersion(context) ?: return
            val json = JSONObject()
                .put("apiKey", config.apiKey)
                .put("environment", config.environment)
                .put("release", config.release ?: JSONObject.NULL)
                .put("debug", config.debug)
                .put("enabled", config.enabled)
                .put("captureUncaughtExceptions", config.captureUncaughtExceptions)
                .put("captureSignalCrashes", config.captureSignalCrashes)
                .put("captureAnr", config.captureAnr)
                .put("anrTimeoutMs", config.anrTimeoutMs)
                .put("maxBreadcrumbs", config.maxBreadcrumbs)
                .put("enableOfflineStorage", config.enableOfflineStorage)
                .put("sampleRate", config.sampleRate.toDouble())
                .put("apiUrl", config.apiUrl)
                .put("versionName", name)
                .put("versionCode", code)
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json.toString()).apply()
        } catch (_: Throwable) {
        }
    }

    /** The saved configuration for this launch, or null (none saved, turned off, or no release for this version). */
    fun load(context: Context): AbrovaTraceConfig? {
        return try {
            val text = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return null
            val j = JSONObject(text)
            if (!j.optBoolean("enabled", true)) return null
            val (name, code) = appVersion(context) ?: return null
            val savedRelease = if (j.isNull("release")) null else j.optString("release")
            val release = releaseFor(savedRelease, j.optString("versionName"), j.optLong("versionCode"), name, code)
            if (savedRelease != null && release == null) return null
            AbrovaTraceConfig(
                apiKey = j.getString("apiKey"),
                environment = j.optString("environment", "production"),
                release = release,
                debug = j.optBoolean("debug", false),
                enabled = true,
                captureUncaughtExceptions = j.optBoolean("captureUncaughtExceptions", true),
                captureSignalCrashes = j.optBoolean("captureSignalCrashes", true),
                captureAnr = j.optBoolean("captureAnr", true),
                anrTimeoutMs = j.optLong("anrTimeoutMs", 5000L),
                maxBreadcrumbs = j.optInt("maxBreadcrumbs", 20),
                enableOfflineStorage = j.optBoolean("enableOfflineStorage", true),
                sampleRate = j.optDouble("sampleRate", 1.0).toFloat(),
                apiUrl = j.optString("apiUrl", "https://trace.abrova.ir"),
                // The Flutter SDK reports the sessions itself (see release_health.dart).
                enableReleaseHealth = false
            )
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * The release for this version of the app: the saved one when the version did not change; after an update, the
     * saved one with the old version and build number replaced ("app@1.2.0+15" → "app@1.3.0+16"); null when the saved
     * release does not contain the old version.
     */
    fun releaseFor(saved: String?, savedName: String, savedCode: Long, name: String, code: Long): String? {
        if (saved == null) return null
        if (savedName == name && savedCode == code) return saved
        if (savedName.isEmpty()) return null
        val withBuild = "$savedName+$savedCode"
        return when {
            saved.contains(withBuild) -> saved.replace(withBuild, "$name+$code")
            savedCode == code && saved.contains(savedName) -> saved.replace(savedName, name)
            else -> null
        }
    }

    private fun appVersion(context: Context): Pair<String, Long>? {
        return try {
            val info = if (Build.VERSION.SDK_INT >= 33) {
                context.packageManager.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
            val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
            Pair(info.versionName ?: "", code)
        } catch (_: Throwable) {
            null
        }
    }
}

/** Runs [EarlyStart] when the process starts (Android creates content providers before the app's code runs). */
class AbrovaTraceEarlyStartProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        try {
            val ctx = context?.applicationContext ?: return true
            val config = EarlyStart.load(ctx) ?: return true
            AbrovaTrace.init(ctx, config)
        } catch (_: Throwable) {
            // Never stop the app from starting.
        }
        return true
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
}
