import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/abrova_trace_config.dart';
import '../services/abrova_trace_logger.dart';

/// Dart-side bridge to the native AbrovaTrace SDKs.
///
/// All calls are no-ops on web. On iOS the native side is backed by
/// PLCrashReporter (real signal + Mach exception capture). On Android the
/// native side polls `ApplicationExitInfo` (API 30+) plus installs an
/// in-process uncaught exception handler.
class AbrovaTraceNativePlugin {
  AbrovaTraceNativePlugin._();

  static const MethodChannel _channel = MethodChannel(
    'ir.abrova.trace/flutter_sdk',
  );

  static bool get _supported => !kIsWeb;

  /// Initialize the native SDK. Installs native crash handlers and drains
  /// any pending native crash report from the previous session (the native
  /// side POSTs it directly).
  static Future<void> init(AbrovaTraceConfig config) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('init', <String, Object?>{
        'apiKey': config.apiKey,
        'environment': config.environment,
        'release': config.release,
        'debug': config.debug,
        'enabled': config.enabled,
        'captureUncaughtExceptions': config.captureUncaughtErrors,
        'captureSignalCrashes': true,
        'captureAnr': config.captureAnr,
        'anrTimeoutMs': config.anrTimeout.inMilliseconds,
        'maxBreadcrumbs': config.maxBreadcrumbs,
        'httpTimeoutSeconds': config.timeout,
        'enableOfflineStorage': config.enableOfflineStorage,
        'sampleRate': config.sampleRate,
        'apiUrl': config.apiUrl,
      });
    } on PlatformException catch (e) {
      AbrovaTraceLogger.warning('Native init failed', e);
    } on MissingPluginException {
      // Plugin not embedded in host app (e.g. tests). Silent.
    }
  }

  /// Returns any pending native crash reports that the native side has
  /// staged but not yet handed back to Dart. In 2.0.0 the native side
  /// POSTs the crash itself and returns an empty list here; this method
  /// is kept as the long-term hook so a future SDK can let Dart own the
  /// send.
  static Future<List<Map<String, dynamic>>> drainPendingCrashReports() async {
    if (!_supported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'drainPendingCrashReports',
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(growable: false);
    } on PlatformException catch (e) {
      AbrovaTraceLogger.warning('drainPendingCrashReports failed', e);
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Whether the app's process ended in a native crash after [sinceMs] (ms since epoch): Android 11+ from the
  /// process exit reasons, iOS from a crash report of the previous run. False when unknown (older Android, web, an
  /// older native side).
  static Future<bool> lastExitCrashed(int sinceMs) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('lastExitCrashed', <String, Object?>{'sinceMs': sinceMs}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setUserId(String? userId) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setUserId', <String, Object?>{
        'userId': userId,
      });
    } on PlatformException {
      // Silent — context propagation failure is not fatal.
    } on MissingPluginException {
      // Plugin not embedded (e.g. tests).
    }
  }

  static Future<void> addBreadcrumb(
    String message, {
    String type = 'info',
    Map<String, dynamic>? data,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('addBreadcrumb', <String, Object?>{
        'message': message,
        'type': type,
        'data': data ?? const <String, dynamic>{},
      });
    } on PlatformException {
      // Breadcrumb sync failure is not fatal.
    } on MissingPluginException {
      // Plugin not embedded (e.g. tests).
    }
  }

  static Future<void> close() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('close');
    } on PlatformException {
      // Best-effort close.
    } on MissingPluginException {
      // Plugin not embedded (e.g. tests).
    }
  }
}
