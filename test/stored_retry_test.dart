import 'dart:convert';
import 'dart:io';

import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Errors kept on the device while it had no connection are sent while the app keeps running, not only at its next
/// start: on a timer, and after the next error that goes through.
void main() {
  late HttpServer server;
  late Directory dir;
  late List<Map<String, dynamic>> posts;
  late int status;
  FlutterExceptionHandler? testHandler;
  final defaultInterval = AbrovaTrace.storedRetryInterval;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('abrova_trace_retry_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
    OfflineStorageService.resetForTesting();
    posts = [];
    status = 503;
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.uri.path == '/api/errors') posts.add(jsonDecode(body) as Map<String, dynamic>);
      req.response.statusCode = req.uri.path == '/api/errors' ? status : 202;
      req.response.write('{}');
      await req.response.close();
    });
    testHandler = FlutterError.onError;
    FlutterError.onError = (_) {};
  });

  tearDown(() async {
    if (AbrovaTrace.isInitialized()) await AbrovaTrace.close();
    AbrovaTrace.storedRetryInterval = defaultInterval;
    FlutterError.onError = testHandler;
    OfflineStorageService.resetForTesting();
    await server.close(force: true);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> start() => AbrovaTrace.init(AbrovaTraceConfig(
        apiKey: 'ab_live_test',
        apiUrl: 'http://127.0.0.1:${server.port}',
        environment: 'test',
        collectDeviceInfo: false,
      ));

  Future<void> until(Future<bool> Function() done, {int tries = 80}) async {
    for (var i = 0; i < tries && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<int> kept() => OfflineStorageService.getStoredErrorCount();

  test('a kept error is sent while the app runs, without a restart', () async {
    AbrovaTrace.storedRetryInterval = const Duration(milliseconds: 200);
    await start();
    await AbrovaTrace.captureException(Exception('video could not connect'), level: MessageLevel.warning);
    await until(() async => await kept() == 1);
    expect(await kept(), 1, reason: 'the server could not take it: kept');

    status = 201; // the connection is back
    await until(() async => await kept() == 0);
    expect(await kept(), 0);
    final sent = posts.where((p) => p['message'] == 'Exception: video could not connect').toList();
    expect(sent.length, greaterThanOrEqualTo(2));
    expect(sent.last['event_id'], sent.first['event_id'], reason: 'the same event, counted once by the server');
    expect(sent.last['timestamp'], sent.first['timestamp'], reason: 'it keeps the time it happened');
  });

  test('a kept error goes out right after the next error that goes through', () async {
    AbrovaTrace.storedRetryInterval = const Duration(hours: 1); // no timer in this test
    await start();
    await AbrovaTrace.captureException(Exception('first, while offline'));
    await until(() async => await kept() == 1);
    expect(await kept(), 1);

    status = 201;
    await AbrovaTrace.captureException(Exception('second, online'));
    await until(() async => await kept() == 0);
    expect(await kept(), 0);
    expect(posts.where((p) => p['message'] == 'Exception: first, while offline').length, 2);
  });

  test('a kept error the server refuses for good is dropped; one it asks to try later stays', () async {
    AbrovaTrace.storedRetryInterval = const Duration(milliseconds: 200);
    await start();
    await AbrovaTrace.captureException(Exception('kept'));
    await until(() async => await kept() == 1);

    await Future<void>.delayed(const Duration(milliseconds: 700)); // still 503: still kept
    expect(await kept(), 1);

    status = 400;
    await until(() async => await kept() == 0);
    expect(await kept(), 0);
  });
}
