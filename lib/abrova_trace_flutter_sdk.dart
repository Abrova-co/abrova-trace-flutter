// lib/abrova_trace_flutter.dart

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:http/http.dart' as http;
import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';

// Platform-specific imports
import 'src/platform/platform_handler.dart';
import 'src/platform/abrova_trace_native_plugin.dart';
import 'src/constants/abrova_trace_constants.dart';
import 'src/services/abrova_trace_logger.dart';
import 'src/services/device_context_service.dart';
import 'src/services/session/release_health.dart';
import 'src/trusted_roots.dart';
import 'src/network/request_headers.dart';
// Log service is imported via export above

export 'src/models/abrova_trace_error.dart';
export 'src/models/abrova_trace_config.dart';
export 'src/models/performance_span.dart';
export 'src/models/log_entry.dart';
export 'src/tools/abrova_trace_navigator_observer.dart';
export 'src/tools/abrova_trace_gesture_tracker.dart';
export 'src/services/abrova_trace_breadcrumbs.dart';
export 'src/models/breadcrumb.dart' show BreadcrumbType;
export 'src/models/message_level.dart';
export 'src/network/abrova_trace_http_client.dart';
export 'src/performance/performance_http_client.dart';
export 'src/performance/performance_tracker.dart';
export 'src/services/offline_storage_service.dart';
export 'src/services/log_service.dart';
export 'src/services/abrova_trace_logger.dart'
    show AbrovaTraceLogLevel, AbrovaTraceLogCallback;

/// Main AbrovaTrace client for error tracking
class AbrovaTrace {
  static AbrovaTrace? _instance;
  static AbrovaTrace get instance =>
      _instance ??
      (throw StateError(
        'AbrovaTrace not initialized. Call AbrovaTrace.init() first.',
      ));

  late final AbrovaTraceConfig _config;
  late final PlatformHandler _platformHandler;
  final http.Client _httpClient = http.Client();
  final Map<String, DateTime> _lastErrorTimes = {};
  bool _isInitialized = false;
  String? _userId;

  // Session ID for tracking user sessions
  final String _sessionId = _generateSessionId();

  // Extra context data
  final Map<String, dynamic> _extraContext = {};

  // Tags for categorization
  final Map<String, String> _tags = {};

  // Log service for app logging
  LogService? _logService;

  // Release health: sessions and crashes per release (null when off or before start)
  ReleaseHealth? _releaseHealth;
  _ReleaseHealthLifecycle? _lifecycle;

  // Errors kept on the device while it had no connection: sent at init, after the next error that goes through, and
  // every [storedRetryInterval] while some are kept (an app that runs for days must not wait for its next start).
  Timer? _storedRetry;
  bool _sendingStored = false;
  bool _mayHaveStored = false;

  /// How often kept errors are tried again while the app runs. Tests make it short.
  @visibleForTesting
  static Duration storedRetryInterval = const Duration(minutes: 1);

  /// The release-health session id when it runs (so errors name the session they happened in), else this run's id.
  String get _currentSessionId => _releaseHealth?.sessionId ?? _sessionId;

  // Random instance for sample rate
  static final Random _random = Random();

  static String _generateSessionId() {
    final random = Random();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  AbrovaTrace._();

  /// Initialize AbrovaTrace with configuration
  static Future<void> init(AbrovaTraceConfig config) async {
    trustAbrovaRoots();
    _instance?._restoreFlutterHandler();
    _instance = AbrovaTrace._();
    await _instance!._initialize(config);
  }

  /// Initialize AbrovaTrace with runZonedGuarded to catch async errors
  /// This is the recommended way to initialize for better error catching
  ///
  /// IMPORTANT: Call this BEFORE WidgetsFlutterBinding.ensureInitialized()
  /// to avoid zone mismatch warnings
  static Future<void> initWithZone(
    AbrovaTraceConfig config,
    Future<void> Function() app,
  ) async {
    // Initialize AbrovaTrace first (WITHOUT crash detection)
    trustAbrovaRoots();
    _instance?._restoreFlutterHandler();
    _instance = AbrovaTrace._();
    await _instance!._initializeWithoutCrashDetection(config);

    // Run the app inside the error zone
    await runZonedGuarded(
      () async {
        // Run user's app initialization
        await app();

        // After WidgetsFlutterBinding is up, initialize the native plugin
        // (installs PLCrashReporter on iOS, ApplicationExitInfo polling on
        // Android) and drain any crash report left by the previous session.
        // The binding is up now, so the device/app lookups can run.
        _instance!._startDeviceContext();
        if (!kIsWeb) {
          await AbrovaTraceNativePlugin.init(_instance!._config);
          await _instance!._drainNativeCrashesFromPreviousSession();
        }
        await _instance!._startReleaseHealth();

        // Offline storage needs the binding too (it asks the platform for a
        // folder), so it is set up here, and errors kept from an earlier
        // session are sent now.
        if (_instance!._config.enableOfflineStorage && !kIsWeb) {
          await OfflineStorageService.initialize();
          unawaited(_instance!._sendStoredErrors());
        }
      },
      (error, stackTrace) {
        // Catch async errors that aren't caught by Flutter's error handler. An uncaught error crashes the session.
        unawaited(_instance?._releaseHealth?.markCrashed());
        captureException(
          error,
          stackTrace: stackTrace,
          extra: {
            'error_type': 'async_zone_error',
            'caught_by': 'runZonedGuarded',
          },
        );
      },
    );
  }

  Future<void> _initialize(AbrovaTraceConfig config) async {
    _config = config;
    _platformHandler = PlatformHandler.create();
    OfflineStorageService.useKey(config.apiKey);

    // Configure logger
    AbrovaTraceLogger.setEnabled(_config.debug);
    if (_config.logHandler != null) {
      AbrovaTraceLogger.setLogHandler(_config.logHandler);
    }

    // Configure breadcrumbs max limit
    AbrovaTraceBreadcrumbs.setMaxBreadcrumbs(_config.maxBreadcrumbs);

    // Initialize offline storage if enabled
    if (_config.enableOfflineStorage && !kIsWeb) {
      await OfflineStorageService.initialize();
    }

    // Set up automatic error catching
    if (_config.captureUncaughtErrors) {
      _setupErrorHandling();
    }

    // Collect device/app context once, in the background.
    _startDeviceContext();

    // Initialize the native plugin and drain any previous-session crashes.
    if (!kIsWeb) {
      await AbrovaTraceNativePlugin.init(_config);
      await _drainNativeCrashesFromPreviousSession();
    }

    _isInitialized = true;
    await _startReleaseHealth();

    // Add system breadcrumb
    AbrovaTraceBreadcrumbs.addSystem(
      'AbrovaTrace SDK initialized',
      data: {
        'sdk_version': AbrovaTraceConstants.sdkVersion,
        'environment': _config.environment,
        'platform': _platformHandler.getPlatform(),
      },
    );

    // Try to send any stored offline errors
    if (_config.enableOfflineStorage && !kIsWeb) {
      _mayHaveStored = true;
      _sendStoredErrors();
    }

    AbrovaTraceLogger.info('Initialized for ${_platformHandler.getPlatform()}');
  }

  /// Initialize without crash detection (for initWithZone)
  /// Crash detection will be done AFTER WidgetsFlutterBinding is initialized
  Future<void> _initializeWithoutCrashDetection(AbrovaTraceConfig config) async {
    _config = config;
    _platformHandler = PlatformHandler.create();
    OfflineStorageService.useKey(config.apiKey);

    // Configure logger
    AbrovaTraceLogger.setEnabled(_config.debug);
    if (_config.logHandler != null) {
      AbrovaTraceLogger.setLogHandler(_config.logHandler);
    }

    // Configure breadcrumbs max limit
    AbrovaTraceBreadcrumbs.setMaxBreadcrumbs(_config.maxBreadcrumbs);

    // Offline storage is not touched here: it needs the Flutter binding, which the app's own code sets up inside
    // the zone. initWithZone sets it up after the app has started (and it sets itself up on first use before that).

    // Set up automatic error catching
    if (_config.captureUncaughtErrors) {
      _setupErrorHandling();
    }

    _isInitialized = true;

    // Add system breadcrumb
    AbrovaTraceBreadcrumbs.addSystem(
      'AbrovaTrace SDK initialized',
      data: {
        'sdk_version': AbrovaTraceConstants.sdkVersion,
        'environment': _config.environment,
        'platform': _platformHandler.getPlatform(),
      },
    );

    AbrovaTraceLogger.info('Initialized for ${_platformHandler.getPlatform()}');
  }

  void _startDeviceContext() {
    try {
      DeviceContextService.start(
        collectDeviceInfo: _config.collectDeviceInfo,
        platform: _platformHandler.getPlatform(),
      );
    } catch (e) {
      AbrovaTraceLogger.debug('Device context not started: $e');
    }
  }

  /// [extra] plus the cached device / app / SDK context (bounded wait).
  Future<Map<String, dynamic>> _withContext(Map<String, dynamic>? extra) async {
    try {
      final context = await DeviceContextService.snapshot();
      return DeviceContextService.mergeInto(extra, context);
    } catch (e) {
      AbrovaTraceLogger.debug('Device context unavailable: $e');
      return <String, dynamic>{...?extra};
    }
  }

  /// Starts release health (one session per launch, see [AbrovaTraceConfig.enableReleaseHealth]). Needs the Flutter
  /// binding, which both init paths have here. Never throws.
  Future<void> _startReleaseHealth() async {
    if (!_config.enabled || !_config.enableReleaseHealth || _releaseHealth != null) return;
    try {
      final health = ReleaseHealth(
        apiUrl: _config.apiUrl,
        apiKey: _config.apiKey,
        platform: _platformHandler.getPlatform(),
        environment: _config.environment,
        release: _config.release,
        userAgent: _platformHandler.getUserAgent(_config.release),
        userId: () => _userId,
        timeout: Duration(seconds: _config.timeout),
        nativeCrashCheck: kIsWeb ? null : AbrovaTraceNativePlugin.lastExitCrashed,
      );
      _releaseHealth = health;
      _lifecycle = _ReleaseHealthLifecycle(health);
      WidgetsBinding.instance.addObserver(_lifecycle!);
      await health.start();
    } catch (e) {
      AbrovaTraceLogger.warning('Release health not started', e);
    }
  }

  /// Drain native crash reports left by the previous session.
  ///
  /// On iOS PLCrashReporter writes a `.plcrash` file on crash; the native
  /// SDK parses it on next init and POSTs the report directly. On Android
  /// the native SDK reads `ApplicationExitInfo` records and POSTs them.
  /// Both paths happen inside the native plugin; this method exists as the
  /// hook for any *additional* crash payloads the native side wants Dart
  /// to forward (currently empty list).
  Future<void> _drainNativeCrashesFromPreviousSession() async {
    try {
      final reports =
          await AbrovaTraceNativePlugin.drainPendingCrashReports();
      for (final report in reports) {
        final error = AbrovaTraceError(
          message: (report['message'] as String?) ??
              'Native crash from previous session',
          stackTrace: report['stack_trace'] as String? ?? '',
          platform: _platformHandler.getPlatform(),
          environment: _config.environment,
          release: _config.release,
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            (report['timestamp'] as int?) ??
                DateTime.now().millisecondsSinceEpoch,
          ),
          extra: Map<String, dynamic>.from(
            (report['extra'] as Map?) ?? const {},
          ),
        );
        AbrovaTraceLogger.info('Forwarding native crash from previous session');
        await _captureError(error);
      }
    } catch (e) {
      AbrovaTraceLogger.warning('Error draining native crash reports', e);
    }
  }

  /// Set user ID for analytics
  static void setUserId(String userId) {
    if (_instance != null) {
      _instance!._userId = userId;
      AbrovaTraceBreadcrumbs.addSystem('User ID set', data: {'user_id': userId});
      if (!kIsWeb) {
        // Best-effort propagation to native side so a native crash report
        // is tagged with the same user.
        unawaited(AbrovaTraceNativePlugin.setUserId(userId));
      }
    }
  }

  /// Get current user ID
  static String? getUserId() => _instance?._userId;

  /// Get current session ID
  static String? getSessionId() => _instance?._currentSessionId;

  // === Extra Context Methods ===

  /// Set extra context data
  static void setExtra(String key, dynamic value) {
    _instance?._extraContext[key] = value;
  }

  /// Set multiple extra context values
  static void setExtras(Map<String, dynamic> extras) {
    _instance?._extraContext.addAll(extras);
  }

  /// Get extra context value
  static dynamic getExtra(String key) => _instance?._extraContext[key];

  /// Get all extra context
  static Map<String, dynamic>? getExtras() => _instance?._extraContext;

  /// Clear extra context
  static void clearExtras() {
    _instance?._extraContext.clear();
  }

  // === Tags Methods ===

  /// Set a tag
  static void setTag(String key, String value) {
    _instance?._tags[key] = value;
  }

  /// Set multiple tags
  static void setTags(Map<String, String> tags) {
    _instance?._tags.addAll(tags);
  }

  /// Get tag value
  static String? getTag(String key) => _instance?._tags[key];

  /// Get all tags
  static Map<String, String>? getTags() => _instance?._tags;

  /// Clear all tags
  static void clearTags() {
    _instance?._tags.clear();
  }

  /// Check if SDK is initialized
  static bool isInitialized() => _instance?._isInitialized ?? false;

  /// Get the current platform (flutter_android, flutter_ios, flutter_web, etc.)
  static String? getPlatform() => _instance?._platformHandler.getPlatform();

  // === Error Tracking Methods ===

  /// Manually capture an exception
  ///
  /// [exception] - The exception to capture
  /// [stackTrace] - Optional stack trace
  /// [message] - Optional custom message
  /// [extra] - Additional context data
  /// [tags] - Tags for categorization
  /// [callback] - Callback with success status
  /// [level] - Optional severity. [MessageLevel.warning] reports it as a warning (listed under Warnings, not
  ///   Errors). Without it the report is an error, as before.
  static Future<void> captureException(
    dynamic exception, {
    StackTrace? stackTrace,
    String? message,
    Map<String, dynamic>? extra,
    Map<String, String>? tags,
    void Function(bool success)? callback,
    MessageLevel? level,
  }) async {
    if (!instance._isInitialized) {
      callback?.call(false);
      return;
    }

    // Apply sample rate
    if (instance._config.sampleRate < 1.0 &&
        _random.nextDouble() > instance._config.sampleRate) {
      AbrovaTraceLogger.debug('Error dropped due to sample rate');
      callback?.call(false);
      return;
    }

    // Add error breadcrumb
    AbrovaTraceBreadcrumbs.addError(
      'Exception: ${exception.runtimeType}',
      data: {'message': exception.toString()},
    );

    // Merge extra context
    final Map<String, dynamic> enhancedExtra = {
      ...instance._extraContext,
      'breadcrumbs': AbrovaTraceBreadcrumbs.getBreadcrumbsJson(),
      'user_id': instance._userId,
      'session_id': instance._currentSessionId,
    };

    // The app's own title must not hide what was thrown.
    if (message != null) {
      enhancedExtra['exception_type'] = exception.runtimeType.toString();
      enhancedExtra['exception_message'] = exception.toString();
    }

    // Append user-provided extra data if available
    if (extra != null) {
      enhancedExtra.addAll(extra);
    }

    // Merge tags
    final Map<String, String> mergedTags = {...instance._tags};
    if (tags != null) {
      mergedTags.addAll(tags);
    }

    final success = await instance._captureError(
      AbrovaTraceError(
        message: message ?? exception.toString(),
        stackTrace: (stackTrace ?? StackTrace.current).toString(),
        platform: instance._platformHandler.getPlatform(),
        environment: instance._config.environment,
        release: instance._config.release,
        timestamp: DateTime.now(),
        extra: enhancedExtra,
        tags: mergedTags,
        level: level?.value,
        kind: level == MessageLevel.warning ? 'warning' : null,
      ),
    );

    callback?.call(success);
  }

  /// Manually capture a message
  ///
  /// [message] - The message to capture
  /// [level] - Message severity level
  /// [extra] - Additional context data
  /// [tags] - Tags for categorization
  /// [includeBreadcrumbs] - Whether to include breadcrumbs
  /// [callback] - Callback with success status
  static Future<void> captureMessage(
    String message, {
    MessageLevel level = MessageLevel.info,
    Map<String, dynamic>? extra,
    Map<String, String>? tags,
    bool includeBreadcrumbs = true,
    void Function(bool success)? callback,
  }) async {
    if (!instance._isInitialized) {
      callback?.call(false);
      return;
    }

    // Merge extra context
    final Map<String, dynamic> enhancedExtra = {
      ...instance._extraContext,
      'user_id': instance._userId,
      'session_id': instance._currentSessionId,
    };

    if (includeBreadcrumbs) {
      enhancedExtra['breadcrumbs'] = AbrovaTraceBreadcrumbs.getBreadcrumbsJson();
    }

    if (extra != null) {
      enhancedExtra.addAll(extra);
    }

    // Merge tags
    final Map<String, String> mergedTags = {...instance._tags};
    if (tags != null) {
      mergedTags.addAll(tags);
    }

    // Also add this message as a breadcrumb for future errors
    AbrovaTraceBreadcrumbs.add(message, type: BreadcrumbType.info, data: extra);

    final success = await instance._sendMessage(
      message: message,
      level: level.value,
      extra: enhancedExtra,
      tags: mergedTags,
    );

    callback?.call(success);
  }

  Future<bool> _sendMessage({
    required String message,
    required String level,
    Map<String, dynamic>? extra,
    Map<String, String>? tags,
  }) async {
    if (!_config.enabled) return false;

    try {
      // Extract breadcrumbs from extra to root level (backend expects them at root)
      List<Map<String, dynamic>>? breadcrumbs;
      Map<String, dynamic>? cleanExtra;
      if (extra != null) {
        cleanExtra = Map<String, dynamic>.from(extra);
        if (cleanExtra.containsKey('breadcrumbs')) {
          final rawBreadcrumbs = cleanExtra.remove('breadcrumbs');
          if (rawBreadcrumbs is List) {
            breadcrumbs = rawBreadcrumbs
                .map((b) => b is Map<String, dynamic>
                    ? b
                    : Map<String, dynamic>.from(b as Map))
                .toList();
          }
        }
      }

      cleanExtra = await _withContext(cleanExtra);

      final payload = {
        'message': message,
        'level': level,
        'platform': _platformHandler.getPlatform(),
        'environment': _config.environment,
        'release': _config.release,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'user_id': _userId,
        if (breadcrumbs != null) 'breadcrumbs': breadcrumbs,
        if (cleanExtra.isNotEmpty) 'extra': cleanExtra,
        if (tags != null && tags.isNotEmpty) 'tags': tags,
      };

      final url = '${_config.apiUrl}/api/messages';
      AbrovaTraceLogger.debug('Sending message to $url - $message (level: $level)');

      final response = await _httpClient
          .post(
            Uri.parse(url),
            headers: traceHeaders(_config.apiKey, _platformHandler.getUserAgent(_config.release)),
            body: jsonEncode(payload),
          )
          .timeout(Duration(seconds: _config.timeout));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        AbrovaTraceLogger.debug(
          'Message sent successfully (${response.statusCode})',
        );
      } else {
        AbrovaTraceLogger.warning(
          'Server responded with ${response.statusCode}: ${response.body}',
        );
      }

      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      AbrovaTraceLogger.error('Failed to send message', e);
      return false;
    }
  }

  // === Performance Tracking Methods ===

  /// Report a performance span to AbrovaTrace APM
  ///
  /// [span] - The performance span to report
  /// [callback] - Optional callback with success status
  static Future<void> reportPerformanceSpan(
    PerformanceSpan span, {
    void Function(bool success)? callback,
  }) async {
    if (!instance._isInitialized) {
      callback?.call(false);
      return;
    }

    try {
      final response = await instance._httpClient
          .post(
            Uri.parse('${instance._config.apiUrl}/api/performance/spans'),
            headers: traceHeaders(instance._config.apiKey, instance._platformHandler.getUserAgent(instance._config.release)),
            body: jsonEncode(span.toJson()),
          )
          .timeout(Duration(seconds: instance._config.timeout));

      final success = response.statusCode >= 200 && response.statusCode < 300;
      if (success) {
        AbrovaTraceLogger.debug('Performance span sent: ${span.operation}');
      } else {
        AbrovaTraceLogger.warning('Failed to send span: ${response.statusCode}');
      }
      callback?.call(success);
    } catch (e) {
      AbrovaTraceLogger.error('Failed to send performance span', e);
      callback?.call(false);
    }
  }

  /// Report multiple performance spans in a batch
  ///
  /// [spans] - Array of performance spans to report
  /// [callback] - Optional callback with success status
  static Future<void> reportPerformanceSpanBatch(
    List<PerformanceSpan> spans, {
    void Function(bool success)? callback,
  }) async {
    if (!instance._isInitialized || spans.isEmpty) {
      callback?.call(spans.isEmpty);
      return;
    }

    try {
      final response = await instance._httpClient
          .post(
            Uri.parse(
              '${instance._config.apiUrl}/api/performance/spans/batch',
            ),
            headers: traceHeaders(instance._config.apiKey, instance._platformHandler.getUserAgent(instance._config.release)),
            body: jsonEncode({'spans': spans.map((s) => s.toJson()).toList()}),
          )
          .timeout(Duration(seconds: instance._config.timeout));

      final success = response.statusCode >= 200 && response.statusCode < 300;
      if (success) {
        AbrovaTraceLogger.debug(
          'Performance span batch sent: ${spans.length} spans',
        );
      } else {
        AbrovaTraceLogger.warning(
          'Failed to send span batch: ${response.statusCode}',
        );
      }
      callback?.call(success);
    } catch (e) {
      AbrovaTraceLogger.error('Failed to send performance span batch', e);
      callback?.call(false);
    }
  }

  /// Create a performance HTTP client with tracking enabled
  ///
  /// Usage:
  /// ```dart
  /// final client = AbrovaTrace.createPerformanceClient();
  /// final response = await client.get(Uri.parse('https://api.example.com/data'));
  /// ```
  static PerformanceHttpClient createPerformanceClient({
    http.Client? inner,
    bool addBreadcrumbs = true,
    Set<String>? excludedHosts,
    double minDurationMs = 0,
  }) {
    return PerformanceHttpClient(
      apiKey: instance._config.apiKey,
      apiUrl: instance._config.apiUrl,
      environment: instance._config.environment,
      releaseVersion: instance._config.release,
      platform: instance._platformHandler.getPlatform(),
      inner: inner,
      addBreadcrumbs: addBreadcrumbs,
      excludedHosts: excludedHosts,
      minDurationMs: minDurationMs,
    );
  }

  /// Track an async operation with automatic timing
  ///
  /// Usage:
  /// ```dart
  /// final result = await AbrovaTrace.trackOperation(
  ///   'fetchUserProfile',
  ///   () async => await api.fetchProfile(),
  /// );
  /// ```
  static Future<T> trackOperation<T>(
    String operation,
    Future<T> Function() block, {
    String operationType = 'custom',
  }) async {
    return PerformanceTracker.track(
      operation: operation,
      apiKey: instance._config.apiKey,
      apiUrl: instance._config.apiUrl,
      operationType: operationType,
      environment: instance._config.environment,
      releaseVersion: instance._config.release,
      platform: instance._platformHandler.getPlatform(),
      block: block,
    );
  }

  // === Breadcrumb Methods ===

  /// Add a breadcrumb
  static void addBreadcrumb(
    String message, {
    BreadcrumbType type = BreadcrumbType.info,
    Map<String, dynamic>? data,
  }) {
    AbrovaTraceBreadcrumbs.add(message, type: type, data: data);
  }

  /// Add a navigation breadcrumb
  static void addNavigationBreadcrumb(String? from, String to) {
    AbrovaTraceBreadcrumbs.addNavigation(from ?? 'unknown', to);
  }

  /// Add a user action breadcrumb
  static void addUserBreadcrumb(String action, {Map<String, dynamic>? data}) {
    AbrovaTraceBreadcrumbs.addUser(action, data: data);
  }

  /// Add an HTTP request breadcrumb
  static void addHttpBreadcrumb(
    String method,
    String url, {
    int? statusCode,
    int? durationMs,
  }) {
    AbrovaTraceBreadcrumbs.addHttp(method, url, statusCode);
  }

  /// Clear all breadcrumbs
  static void clearBreadcrumbs() {
    AbrovaTraceBreadcrumbs.clear();
  }

  /// Auto-capture user taps as breadcrumbs across all platforms
  /// (web, android, ios, macos, windows, linux). Call once after init.
  ///
  /// When an error fires, the issue detail will show the widget the user
  /// tapped just before — usually enough to reproduce without a perfect
  /// stack trace.
  static void enableGestureBreadcrumbs() {
    AbrovaTraceGestureTracker.enable();
  }

  /// Stop auto-capturing taps. The tracker is idempotent so re-enabling later
  /// is safe.
  static void disableGestureBreadcrumbs() {
    AbrovaTraceGestureTracker.disable();
  }

  // === Private Methods ===

  // The app's FlutterError handler from before the SDK's own, and the SDK's own.
  FlutterExceptionHandler? _previousFlutterHandler;
  FlutterExceptionHandler? _flutterHandler;

  /// Gives FlutterError back to the handler that was there before, unless the app has set another one since.
  void _restoreFlutterHandler() {
    if (_flutterHandler != null && FlutterError.onError == _flutterHandler) {
      FlutterError.onError = _previousFlutterHandler;
    }
    _flutterHandler = null;
  }

  void _setupErrorHandling() {
    // Flutter error handling. The handler that was there (Flutter's own, which prints the error, or the app's) still
    // runs after this one.
    final previous = FlutterError.onError;
    _previousFlutterHandler = previous;
    _flutterHandler = (FlutterErrorDetails details) {
      try {
        _onFlutterError(details);
      } finally {
        previous?.call(details);
      }
    };
    FlutterError.onError = _flutterHandler;

    // Platform-specific error handling
    _platformHandler.setupErrorHandling((error) {
      // On devices this is an uncaught error of the app's isolate: the session crashed. On the web it is any error of
      // the page (scripts that are not the app's too), which is not counted as a crash.
      if (!kIsWeb) unawaited(_releaseHealth?.markCrashed());
      // Override empty/unhelpful messages
      String message = error.message;
      if (message.isEmpty || message == 'Uncaught' || message.trim().isEmpty) {
        message = 'Platform Error (${error.platform})';
      }

      // Add navigation context and breadcrumbs to platform errors too
      final enhancedExtra = Map<String, dynamic>.from(error.extra ?? {});
      enhancedExtra.addAll(AbrovaTraceNavigatorObserver.getNavigationContext());
      enhancedExtra['breadcrumbs'] = AbrovaTraceBreadcrumbs.getBreadcrumbsJson();
      enhancedExtra['user_id'] = _userId;
      enhancedExtra['session_id'] = _currentSessionId;

      final enhancedError = AbrovaTraceError(
        message: message,
        stackTrace: error.stackTrace,
        platform: error.platform,
        environment: _config.environment,
        release: _config.release,
        timestamp: error.timestamp,
        extra: enhancedExtra,
      );

      _captureError(enhancedError);
    });
  }

  void _onFlutterError(FlutterErrorDetails details) {
    // An uncaught error of the app's Dart code crashes the session, as in Crashlytics' fatal Flutter errors; errors
    // the framework marks silent (an image that failed to load, …) do not.
    if (!details.silent) unawaited(_releaseHealth?.markCrashed());
    String message = details.exception.toString();
    String stackTrace = details.stack?.toString() ?? '';

    // Handle cases where exception toString() returns "Uncaught"
    if (message.isEmpty || message == 'Uncaught' || message.trim().isEmpty) {
      message = 'Flutter Error: ${details.exception.runtimeType}';
      if (details.context != null) {
        message += ' in ${details.context}';
      }
    }

    // Enhanced context extraction
    Map<String, dynamic> extraInfo = {
      'context': details.context?.toString(),
      'library': details.library,
      'exception_type': details.exception.runtimeType.toString(),
      'breadcrumbs': AbrovaTraceBreadcrumbs.getBreadcrumbsJson(),
      'user_id': _userId,
      'session_id': _currentSessionId,
      'is_fatal': details.exception.runtimeType.toString().contains('Fatal'),
    };

    // Check if this is a PlatformException (from native code)
    if (details.exception.runtimeType.toString() == 'PlatformException') {
      extraInfo['is_platform_exception'] = true;
      extraInfo['platform_error'] = true;
      try {
        // Try to extract PlatformException details using dynamic access
        final dynamic exception = details.exception;
        extraInfo['platform_code'] = exception.code?.toString() ?? 'unknown';
        extraInfo['platform_message'] =
            exception.message?.toString() ?? 'No message';
        extraInfo['platform_details'] =
            exception.details?.toString() ?? 'No details';
      } catch (e) {
        extraInfo['platform_extraction_error'] = e.toString();
      }
    }

    // Add navigation context
    extraInfo.addAll(AbrovaTraceNavigatorObserver.getNavigationContext());

    // Get widget tree information
    if (details.informationCollector != null) {
      try {
        final info = details.informationCollector!().join('\n');
        extraInfo['widget_tree'] = info;

        // Extract widget names from the tree
        final widgetNames = RegExp(r'([A-Z][a-zA-Z0-9_]*)\(')
            .allMatches(info)
            .map((m) => m.group(1))
            .where((name) => name != null)
            .toSet()
            .toList();
        if (widgetNames.isNotEmpty) {
          extraInfo['widgets_involved'] = widgetNames;
        }
      } catch (e) {
        extraInfo['widget_info_error'] = e.toString();
      }
    }

    // Enhanced stack trace with breadcrumbs
    if (stackTrace.isEmpty) {
      stackTrace =
          'No stack trace available\n'
          'Context: ${details.context?.toString() ?? 'Unknown'}\n'
          'Library: ${details.library ?? 'Unknown'}\n'
          'Current Route: ${AbrovaTraceNavigatorObserver.currentRoute ?? 'Unknown'}';
      // REMOVED: Recent Breadcrumbs from here - they're already in extra
    }

    _captureError(
      AbrovaTraceError(
        message: message,
        stackTrace: stackTrace,
        platform: _platformHandler.getPlatform(),
        environment: _config.environment,
        release: _config.release,
        timestamp: DateTime.now(),
        extra: extraInfo,
      ),
    );
  }

  Future<bool> _captureError(AbrovaTraceError error) async {
    if (!_config.enabled) return false;

    // Simple rate limiting - don't send the same error more than once per minute
    // (the same message from another place in the code is another error)
    final errorKey = '${error.message}_${error.platform}_${error.stackTrace.hashCode}';
    final now = DateTime.now();

    if (_lastErrorTimes.containsKey(errorKey)) {
      final lastTime = _lastErrorTimes[errorKey]!;
      if (now.difference(lastTime).inMinutes < 1) {
        AbrovaTraceLogger.debug('Rate limiting - skipping duplicate error');
        return false;
      }
    }

    _lastErrorTimes[errorKey] = now;

    // Clean up old entries (keep only last 50 errors)
    if (_lastErrorTimes.length > 50) {
      final sortedEntries = _lastErrorTimes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      _lastErrorTimes.clear();
      _lastErrorTimes.addAll(Map.fromEntries(sortedEntries.take(25)));
    }

    // Attach device / app / SDK context (cached; waits at most 500 ms once).
    error = AbrovaTraceError(
      message: error.message,
      stackTrace: error.stackTrace,
      platform: error.platform,
      environment: error.environment,
      release: error.release,
      timestamp: error.timestamp,
      extra: await _withContext(error.extra),
      tags: error.tags,
      url: error.url,
      level: error.level,
      kind: error.kind,
    );

    try {
      final payload = error.toJson();

      AbrovaTraceLogger.debug('Capturing error - ${error.message}');

      final response = await _httpClient
          .post(
            Uri.parse('${_config.apiUrl}/api/errors'),
            headers: traceHeaders(_config.apiKey, _platformHandler.getUserAgent(_config.release)),
            body: jsonEncode(payload),
          )
          .timeout(Duration(seconds: _config.timeout));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        AbrovaTraceLogger.debug(
          'Error sent successfully (${response.statusCode})',
        );
        // The connection is back: the errors kept while it was away go now too.
        if (_mayHaveStored) unawaited(_sendStoredErrors());
      } else {
        AbrovaTraceLogger.warning(
          'Server responded with ${response.statusCode}: ${response.body}',
        );
      }

      // Handle specific response codes
      if (response.statusCode == 409) {
        // Duplicate error - this is expected and OK
        AbrovaTraceLogger.debug('Duplicate error detected (expected behavior)');
        return true;
      } else if (response.statusCode >= 400) {
        AbrovaTraceLogger.warning(
          'Server error ${response.statusCode}: ${response.body}',
        );
        // A busy or failing server is asked again later; any other refusal would be refused again.
        if (_tryLater(response.statusCode)) await _keepForLater(error);
        return false;
      }

      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      AbrovaTraceLogger.error('Failed to send error', e);

      await _keepForLater(error);
      return false;
    }
  }

  static bool _tryLater(int status) => status == 408 || status == 429 || status >= 500;

  Future<void> _keepForLater(AbrovaTraceError error) async {
    if (!_config.enableOfflineStorage || kIsWeb) return;
    await OfflineStorageService.storeError(error);
    _mayHaveStored = true;
    _keepRetrying();
    AbrovaTraceLogger.debug('Error stored offline for later sending');
  }

  /// Tries the kept errors again every [storedRetryInterval] until none is left.
  void _keepRetrying() {
    if (_storedRetry != null || !_isInitialized) return;
    _storedRetry = Timer.periodic(storedRetryInterval, (_) => unawaited(_sendStoredErrors()));
  }

  void _stopRetrying() {
    _storedRetry?.cancel();
    _storedRetry = null;
  }

  /// Send stored offline errors. One pass at a time; stops at the first network failure and tries again later.
  Future<void> _sendStoredErrors() async {
    if (!_config.enableOfflineStorage || kIsWeb) return;
    if (_sendingStored) return;
    _sendingStored = true;
    try {
      await _sendStoredErrorsOnce();
    } finally {
      _sendingStored = false;
    }
    // Some are still kept (no connection, or the server asked to try later): keep trying while the app runs.
    final left = await OfflineStorageService.hasStoredErrors().catchError((_) => true);
    _mayHaveStored = left;
    if (left) {
      _keepRetrying();
    } else {
      _stopRetrying();
    }
  }

  Future<void> _sendStoredErrorsOnce() async {
    try {
      final storedErrors = await OfflineStorageService.getStoredErrors();
      if (storedErrors.isEmpty) return;

      AbrovaTraceLogger.info(
        'Sending ${storedErrors.length} stored offline errors',
      );

      for (var i = storedErrors.length - 1; i >= 0; i--) {
        try {
          final payload = storedErrors[i];

          final response = await _httpClient
              .post(
                Uri.parse('${_config.apiUrl}/api/errors'),
                headers: traceHeaders(_config.apiKey, _platformHandler.getUserAgent(_config.release)),
                body: jsonEncode(payload),
              )
              .timeout(Duration(seconds: _config.timeout));

          final status = response.statusCode;
          // Sent, or refused for good (it would be refused again). Kept when
          // the server asks to try later (408, 429) or has a problem (5xx).
          final refused = status >= 400 && !_tryLater(status);
          if (status >= 200 && status < 300 || refused) {
            await OfflineStorageService.removeError(i);
            AbrovaTraceLogger.debug(
              refused
                  ? 'Stored error refused by the server ($status), dropped'
                  : 'Stored error sent successfully',
            );
          }
        } catch (e) {
          // Network still unavailable, stop trying
          AbrovaTraceLogger.debug(
            'Failed to send stored error, will retry later',
          );
          break;
        }
      }
    } catch (e) {
      AbrovaTraceLogger.warning('Error sending stored errors', e);
    }
  }

  /// Close the client and clean up resources
  static Future<void> close() async {
    AbrovaTraceBreadcrumbs.addSystem('AbrovaTrace SDK closed');
    _instance?._stopRetrying();

    // Flush any pending logs
    await _instance?._logService?.flush();
    _instance?._logService?.dispose();

    if (!kIsWeb) {
      await AbrovaTraceNativePlugin.close();
    }

    final lifecycle = _instance?._lifecycle;
    if (lifecycle != null) WidgetsBinding.instance.removeObserver(lifecycle);
    await _instance?._releaseHealth?.flush();

    _instance?._restoreFlutterHandler();
    _instance?._httpClient.close();
    _instance?._platformHandler.dispose();
    _instance = null;
  }

  // === Logging Methods ===

  /// Initialize the log service for app logging
  ///
  /// [sourceId] - Identifier for this log source (e.g., "my-flutter-app")
  /// [sourceName] - Human-readable name for this source
  /// [batchSize] - Number of logs to batch before sending (default: 50)
  /// [flushInterval] - How often to flush logs (default: 5 seconds)
  static void enableLogging({
    String? sourceId,
    String? sourceName,
    int batchSize = 50,
    Duration flushInterval = const Duration(seconds: 5),
  }) {
    if (!instance._isInitialized) return;

    instance._logService = LogService(
      apiKey: instance._config.apiKey,
      apiUrl: instance._config.apiUrl,
      sourceId: sourceId,
      sourceName: sourceName,
      platform: instance._platformHandler.getPlatform(),
      environment: instance._config.environment,
      release: instance._config.release,
      batchSize: batchSize,
      flushInterval: flushInterval,
    );

    AbrovaTraceLogger.info('Logging enabled with sourceId: $sourceId');
  }

  /// Log a message with the specified level
  ///
  /// [message] - The log message
  /// [level] - Log level (trace, debug, info, warn, error, fatal)
  /// [metadata] - Additional metadata to attach to the log
  static void log(
    String message, {
    LogLevel level = LogLevel.info,
    Map<String, dynamic>? metadata,
  }) {
    if (!instance._isInitialized) return;

    // Auto-enable logging if not already enabled
    if (instance._logService == null) {
      enableLogging();
    }

    instance._logService?.log(
      message,
      level: level,
      metadata: metadata,
      userId: instance._userId,
    );
  }

  /// Log a trace-level message
  static void trace(String message, {Map<String, dynamic>? metadata}) {
    log(message, level: LogLevel.trace, metadata: metadata);
  }

  /// Log a debug-level message
  static void debug(String message, {Map<String, dynamic>? metadata}) {
    log(message, level: LogLevel.debug, metadata: metadata);
  }

  /// Log an info-level message
  static void info(String message, {Map<String, dynamic>? metadata}) {
    log(message, level: LogLevel.info, metadata: metadata);
  }

  /// Log a warning-level message
  static void warn(String message, {Map<String, dynamic>? metadata}) {
    log(message, level: LogLevel.warn, metadata: metadata);
  }

  /// Log an error-level message (for non-exception errors)
  static void logError(String message, {Map<String, dynamic>? metadata}) {
    log(message, level: LogLevel.error, metadata: metadata);
  }

  /// Log a fatal-level message
  static void fatal(String message, {Map<String, dynamic>? metadata}) {
    log(message, level: LogLevel.fatal, metadata: metadata);
  }

  /// Flush all pending logs immediately
  static Future<bool> flushLogs() async {
    if (!instance._isInitialized || instance._logService == null) {
      return true;
    }
    return instance._logService!.flush();
  }

  /// Get the number of logs currently buffered
  static int get pendingLogCount => instance._logService?.bufferSize ?? 0;
}

/// Tells release health when the app goes to the background and comes back (a new session after 30 minutes away).
class _ReleaseHealthLifecycle with WidgetsBindingObserver {
  _ReleaseHealthLifecycle(this._health);
  final ReleaseHealth _health;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _health.paused();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_health.resumed());
    }
  }
}
