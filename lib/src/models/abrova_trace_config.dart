import '../constants/abrova_trace_constants.dart';
import '../services/abrova_trace_logger.dart';

/// Configuration options for AbrovaTrace SDK
class AbrovaTraceConfig {
  /// API Key from Abrova Console (ab_live_xxx or ab_test_xxx)
  final String apiKey;

  /// Custom API URL for self-hosted AbrovaTrace instances
  /// Defaults to the official AbrovaTrace cloud service
  final String apiUrl;

  /// Environment name (e.g., 'production', 'staging', 'development')
  final String environment;

  /// Release version
  final String? release;

  /// Whether to capture uncaught errors automatically
  final bool captureUncaughtErrors;

  /// Whether AbrovaTrace is enabled
  final bool enabled;

  /// Enable debug logging
  /// When true, SDK logs are sent to dart:developer and can be viewed in DevTools
  final bool debug;

  /// Request timeout in seconds
  final int timeout;

  /// Maximum number of breadcrumbs to keep (default: 20)
  final int maxBreadcrumbs;

  /// Sample rate for error capture (0.0 to 1.0, default: 1.0)
  /// 1.0 means all errors are captured, 0.5 means 50% of errors
  final double sampleRate;

  /// Enable offline storage for errors when network is unavailable
  final bool enableOfflineStorage;

  /// Attach device, OS and app context to errors and messages (default: true).
  ///
  /// Collected once at init via `device_info_plus` / `package_info_plus`:
  /// device model and manufacturer, OS name and version, Android API level
  /// and ABIs, total RAM, physical-vs-emulator, locale, time zone, and the
  /// app's version, build number, package / bundle id and name. Never the
  /// device name, advertising / vendor ids, Android ID, serial or IP.
  /// Set to false to send none of it (the SDK version, Dart version and
  /// build mode are still sent).
  final bool collectDeviceInfo;

  /// Release health (default: true): one small session report per app launch, and again when the session crashed,
  /// so Abrova Trace shows crash-free sessions and users per release. A new session starts after 30 minutes in the
  /// background. Sends a random install id made on the device (never a device id), a random session id, the start
  /// time, [release], [environment], the platform and the user id set with `setUserId`. Free.
  final bool enableReleaseHealth;

  /// Report freezes (ANR) on Android and iOS (default: true): the main thread stuck for [anrTimeout]. The watch
  /// starts at the app's first drawn frame, so a slow start is not reported, and nothing is reported while a
  /// debugger is attached. No effect on web and desktop.
  final bool captureAnr;

  /// How long the main thread must be stuck before it counts as a freeze on Android and iOS (default: 5 seconds).
  final Duration anrTimeout;

  /// Custom log handler to receive SDK logs
  ///
  /// Use this to forward logs to your own logging system or display them
  /// in a custom debug console. Works in both debug and release modes.
  ///
  /// Example:
  /// ```dart
  /// AbrovaTraceConfig(
  ///   apiKey: 'your-api-key',
  ///   debug: true,
  ///   logHandler: (level, message, error, stackTrace) {
  ///     print('[$level] $message');
  ///   },
  /// )
  /// ```
  final AbrovaTraceLogCallback? logHandler;

  const AbrovaTraceConfig({
    required this.apiKey,
    String? apiUrl,
    this.environment = 'production',
    this.release,
    this.captureUncaughtErrors = true,
    this.enabled = true,
    this.debug = false,
    this.timeout = 30,
    this.maxBreadcrumbs = 20,
    this.sampleRate = 1.0,
    this.enableOfflineStorage = true,
    this.collectDeviceInfo = true,
    this.enableReleaseHealth = true,
    this.captureAnr = true,
    this.anrTimeout = const Duration(seconds: 5),
    this.logHandler,
  }) : apiUrl = apiUrl ?? AbrovaTraceConstants.apiUrl;

  /// Create a simple configuration with just an API key
  factory AbrovaTraceConfig.simple(String apiKey) {
    return AbrovaTraceConfig(apiKey: apiKey);
  }

  /// Create a copy with modified values
  AbrovaTraceConfig copyWith({
    String? apiKey,
    String? apiUrl,
    String? environment,
    String? release,
    bool? captureUncaughtErrors,
    bool? enabled,
    bool? debug,
    int? timeout,
    int? maxBreadcrumbs,
    double? sampleRate,
    bool? enableOfflineStorage,
    bool? collectDeviceInfo,
    bool? enableReleaseHealth,
    bool? captureAnr,
    Duration? anrTimeout,
    AbrovaTraceLogCallback? logHandler,
  }) {
    return AbrovaTraceConfig(
      apiKey: apiKey ?? this.apiKey,
      apiUrl: apiUrl ?? this.apiUrl,
      environment: environment ?? this.environment,
      release: release ?? this.release,
      captureUncaughtErrors:
          captureUncaughtErrors ?? this.captureUncaughtErrors,
      enabled: enabled ?? this.enabled,
      debug: debug ?? this.debug,
      timeout: timeout ?? this.timeout,
      maxBreadcrumbs: maxBreadcrumbs ?? this.maxBreadcrumbs,
      sampleRate: sampleRate ?? this.sampleRate,
      enableOfflineStorage: enableOfflineStorage ?? this.enableOfflineStorage,
      collectDeviceInfo: collectDeviceInfo ?? this.collectDeviceInfo,
      enableReleaseHealth: enableReleaseHealth ?? this.enableReleaseHealth,
      captureAnr: captureAnr ?? this.captureAnr,
      anrTimeout: anrTimeout ?? this.anrTimeout,
      logHandler: logHandler ?? this.logHandler,
    );
  }

  @override
  String toString() {
    return 'AbrovaTraceConfig(apiKey: ${apiKey.substring(0, 10)}..., environment: $environment, enabled: $enabled, sampleRate: $sampleRate)';
  }
}
