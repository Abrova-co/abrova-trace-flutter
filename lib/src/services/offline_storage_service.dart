// lib/src/services/offline_storage_service.dart
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/abrova_trace_error.dart';

/// Service for storing errors offline when network is unavailable.
///
/// Errors are kept in the app's own support folder, in a file named after the project key, so an app never reads
/// another app's errors (on a computer the documents folder is shared by all the user's apps) and never sends
/// errors that belong to another project.
class OfflineStorageService {
  static const String _fileName = 'abrova_trace_offline_errors.json';
  static const int _maxStoredErrors = 100;

  static File? _file;
  static String? _apiKey;

  /// Tests set this to act as a phone (true) or a computer (false); null asks the platform.
  @visibleForTesting
  static bool? isPhoneForTesting;
  static bool _isInitialized = false;
  static Future<void>? _initializing;

  /// File changes run one after another: two errors stored at once would otherwise both read the same list and the
  /// second write would drop the first.
  static Future<void> _tail = Future.value();

  static Future<T> _serial<T>(Future<T> Function() change) {
    final run = _tail.then((_) => change());
    _tail = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Forgets the storage file (tests).
  @visibleForTesting
  static void resetForTesting() {
    _file = null;
    _apiKey = null;
    isPhoneForTesting = null;
    _isInitialized = false;
    _initializing = null;
    _tail = Future.value();
  }

  /// Sets the project key whose errors this storage keeps. Called by AbrovaTrace before storage is used; a new key
  /// opens that key's own file.
  static void useKey(String apiKey) {
    if (_apiKey == apiKey) return;
    _apiKey = apiKey;
    _file = null;
    _isInitialized = false;
    _initializing = null;
  }

  /// The file name for a key: a short hash, never the key itself.
  @visibleForTesting
  static String fileNameFor(String? apiKey) {
    if (apiKey == null || apiKey.isEmpty) return _fileName;
    final hash = sha256.convert(utf8.encode(apiKey)).toString().substring(0, 16);
    return 'abrova_trace_offline_errors_$hash.json';
  }

  /// Initialize the offline storage. Needs the Flutter binding (it asks the platform for the app's folder).
  /// Callers at the same time share one attempt; after a failed attempt the next call tries again. Every other
  /// method calls this first, so storage sets itself up on first use.
  static Future<void> initialize() {
    if (_isInitialized || kIsWeb) return Future.value();
    return _initializing ??= _open().whenComplete(() => _initializing = null);
  }

  static Future<void> _open() async {
    try {
      final directory = await getApplicationSupportDirectory();
      await directory.create(recursive: true);
      final file = File('${directory.path}/${fileNameFor(_apiKey)}');
      await _moveOldPhoneFile(file);
      _file = file;
      _isInitialized = true;
    } catch (e) {
      debugPrint('AbrovaTrace: Failed to initialize offline storage: $e');
    }
  }

  /// Versions up to 0.3.6 kept the file in the documents folder. On a phone that folder belongs to the app alone,
  /// so its errors are moved into the new file once. On a computer it is shared by all the user's apps and the
  /// errors in it may belong to another app, so it is left alone.
  static Future<void> _moveOldPhoneFile(File target) async {
    if (!(isPhoneForTesting ?? (Platform.isAndroid || Platform.isIOS))) return;
    try {
      final old = File('${(await getApplicationDocumentsDirectory()).path}/$_fileName');
      if (!await old.exists()) return;
      if (!await target.exists()) {
        await old.copy(target.path);
      }
      await old.delete();
    } catch (e) {
      debugPrint('AbrovaTrace: Failed to move offline errors: $e');
    }
  }

  /// Store an error for later sending
  static Future<void> storeError(AbrovaTraceError error) async {
    await initialize();
    if (!_isInitialized || _file == null || kIsWeb) return;

    await _serial(() async {
      try {
        final errors = await _readErrors();
        errors.add(error.toJson());

        // Keep only the most recent errors
        if (errors.length > _maxStoredErrors) {
          errors.removeRange(0, errors.length - _maxStoredErrors);
        }

        await _file!.writeAsString(jsonEncode(errors));
      } catch (e) {
        debugPrint('AbrovaTrace: Failed to store offline error: $e');
      }
    });
  }

  /// Get all stored errors
  static Future<List<Map<String, dynamic>>> getStoredErrors() async {
    await initialize();
    if (!_isInitialized || _file == null || kIsWeb) return [];
    return await _readErrors();
  }

  /// Clear all stored errors
  static Future<void> clearStoredErrors() async {
    if (!_isInitialized || _file == null || kIsWeb) return;

    await _serial(() async {
      try {
        if (await _file!.exists()) {
          await _file!.writeAsString('[]');
        }
      } catch (e) {
        debugPrint('AbrovaTrace: Failed to clear offline errors: $e');
      }
    });
  }

  /// Remove a specific error after it's been sent
  static Future<void> removeError(int index) async {
    if (!_isInitialized || _file == null || kIsWeb) return;

    await _serial(() async {
      try {
        final errors = await _readErrors();
        if (index >= 0 && index < errors.length) {
          errors.removeAt(index);
          await _file!.writeAsString(jsonEncode(errors));
        }
      } catch (e) {
        debugPrint('AbrovaTrace: Failed to remove offline error: $e');
      }
    });
  }

  /// Check if there are stored errors
  static Future<bool> hasStoredErrors() async {
    if (!_isInitialized || _file == null || kIsWeb) return false;

    try {
      final errors = await _readErrors();
      return errors.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  /// Get the count of stored errors
  static Future<int> getStoredErrorCount() async {
    if (!_isInitialized || _file == null || kIsWeb) return 0;

    try {
      final errors = await _readErrors();
      return errors.length;
    } catch (e) {
      return 0;
    }
  }

  static Future<List<Map<String, dynamic>>> _readErrors() async {
    try {
      if (_file == null || !await _file!.exists()) {
        return [];
      }

      final content = await _file!.readAsString();
      if (content.isEmpty) return [];

      final List<dynamic> jsonList = jsonDecode(content);
      return jsonList.cast<Map<String, dynamic>>();
    } catch (e) {
      debugPrint('AbrovaTrace: Failed to read offline errors: $e');
      return [];
    }
  }
}
