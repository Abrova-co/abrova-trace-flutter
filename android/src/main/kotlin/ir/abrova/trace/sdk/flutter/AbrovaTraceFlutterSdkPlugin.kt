package ir.abrova.trace.sdk.flutter

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import ir.abrova.trace.sdk.AbrovaTrace
import ir.abrova.trace.sdk.AbrovaTraceConfig
import ir.abrova.trace.sdk.models.BreadcrumbType
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter plugin entry point bridging Dart -> Android AbrovaTrace SDK.
 * The native SDK is pulled from Maven Central
 * (`ir.abrova.trace:abrova-trace-android-sdk`) — see build.gradle.
 */
class AbrovaTraceFlutterSdkPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var channel: MethodChannel
    private lateinit var applicationContext: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> handleInit(call, result)
            "drainPendingCrashReports" -> result.success(emptyList<Map<String, Any?>>())
            "lastExitCrashed" -> result.success(lastExitCrashed(call.argument<Number>("sinceMs")?.toLong() ?: 0L))
            "setUserId" -> handleSetUserId(call, result)
            "addBreadcrumb" -> handleAddBreadcrumb(call, result)
            "captureException" -> handleCaptureException(call, result)
            "close" -> {
                AbrovaTrace.close()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Release health: whether the app's main process last ended in a crash (Java or native) after [sinceMs].
     * Android 11+ keeps the exit reasons; older versions answer false. An ANR or a kill by the system is not a crash.
     */
    private fun lastExitCrashed(sinceMs: Long): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        return try {
            val am = applicationContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val last = am.getHistoricalProcessExitReasons(applicationContext.packageName, 0, 10)
                .filter { it.processName == applicationContext.packageName }
                .maxByOrNull { it.timestamp } ?: return false
            last.timestamp >= sinceMs &&
                (last.reason == ApplicationExitInfo.REASON_CRASH || last.reason == ApplicationExitInfo.REASON_CRASH_NATIVE)
        } catch (e: Exception) {
            false
        }
    }

    private fun handleInit(call: MethodCall, result: MethodChannel.Result) {
        val apiKey = call.argument<String>("apiKey")
        if (apiKey.isNullOrBlank()) {
            result.error("invalid_args", "apiKey required", null)
            return
        }

        val config = AbrovaTraceConfig(
            apiKey = apiKey,
            environment = call.argument<String>("environment") ?: "production",
            release = call.argument<String>("release"),
            debug = call.argument<Boolean>("debug") ?: false,
            enabled = call.argument<Boolean>("enabled") ?: true,
            captureUncaughtExceptions = call.argument<Boolean>("captureUncaughtExceptions") ?: true,
            captureSignalCrashes = call.argument<Boolean>("captureSignalCrashes") ?: true,
            captureAnr = call.argument<Boolean>("captureAnr") ?: true,
            anrTimeoutMs = call.argument<Number>("anrTimeoutMs")?.toLong() ?: 5000L,
            maxBreadcrumbs = call.argument<Int>("maxBreadcrumbs") ?: 20,
            enableOfflineStorage = call.argument<Boolean>("enableOfflineStorage") ?: true,
            sampleRate = (call.argument<Double>("sampleRate") ?: 1.0).toFloat(),
            apiUrl = call.argument<String>("apiUrl") ?: "https://trace.abrova.ir",
            // The Flutter SDK reports the sessions itself (see release_health.dart): the native SDK must not as well.
            enableReleaseHealth = false
        )

        // Kept for the next launch, so the Android SDK starts there before Dart (see EarlyStart). When it already
        // started early this launch, init takes this configuration instead of the saved one.
        EarlyStart.save(applicationContext, config)
        AbrovaTrace.init(applicationContext, config)
        result.success(null)
    }

    private fun handleSetUserId(call: MethodCall, result: MethodChannel.Result) {
        AbrovaTrace.setUserId(call.argument<String>("userId"))
        result.success(null)
    }

    private fun handleAddBreadcrumb(call: MethodCall, result: MethodChannel.Result) {
        val message = call.argument<String>("message") ?: ""
        val typeRaw = call.argument<String>("type") ?: "info"
        val data = call.argument<Map<String, Any?>>("data") ?: emptyMap()
        val type = runCatching {
            BreadcrumbType.valueOf(typeRaw.uppercase())
        }.getOrDefault(BreadcrumbType.INFO)
        AbrovaTrace.addBreadcrumb(message, type, data)
        result.success(null)
    }

    private fun handleCaptureException(call: MethodCall, result: MethodChannel.Result) {
        val message = call.argument<String>("message") ?: "Dart error"
        val stackTrace = call.argument<String>("stackTrace") ?: ""
        val extra = call.argument<Map<String, Any?>>("extra") ?: emptyMap()
        val tags = call.argument<Map<String, String>>("tags") ?: emptyMap()

        val throwable = RuntimeException("$message\n$stackTrace")
        AbrovaTrace.captureException(throwable, message, extra, tags) { ok, _ ->
            result.success(ok)
        }
    }

    companion object {
        private const val CHANNEL_NAME = "ir.abrova.trace/flutter_sdk"
    }
}
