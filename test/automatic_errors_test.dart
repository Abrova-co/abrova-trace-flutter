import 'dart:convert';
import 'dart:io';

import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Errors the SDK catches by itself, against a real HTTP server.
void main() {
  late HttpServer server;
  late Directory dir;
  late List<Map<String, dynamic>> errors;
  late int status;
  late List<FlutterErrorDetails> seenByApp;
  FlutterExceptionHandler? testHandler;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // the test binding answers 400 to every request otherwise
    dir = Directory.systemTemp.createTempSync('abrova_trace_auto_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
    OfflineStorageService.resetForTesting();
    errors = [];
    status = 201;
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.uri.path == '/api/errors') errors.add(jsonDecode(body) as Map<String, dynamic>);
      req.response.statusCode = req.uri.path == '/api/errors' ? status : 202;
      req.response.write('{}');
      await req.response.close();
    });
    seenByApp = [];
    testHandler = FlutterError.onError;
    FlutterError.onError = seenByApp.add;
  });

  tearDown(() async {
    if (AbrovaTrace.isInitialized()) await AbrovaTrace.close();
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

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  void flutterError(String message, [StackTrace? stack]) =>
      FlutterError.onError!(FlutterErrorDetails(exception: Exception(message), stack: stack ?? StackTrace.current));

  test('an automatic Flutter error names its session', () async {
    await start();
    flutterError('automatic');
    await until(() => errors.isNotEmpty);
    expect(AbrovaTrace.getSessionId(), isNotNull);
    expect((errors.single['extra'] as Map)['session_id'], AbrovaTrace.getSessionId());
  });

  test("the app's own FlutterError handler still runs, once per error", () async {
    await start();
    flutterError('seen by the app');
    expect(seenByApp, hasLength(1));
  });

  test('init twice does not chain the SDK to itself', () async {
    await start();
    await AbrovaTrace.close();
    await start();
    flutterError('twice');
    await until(() => errors.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(seenByApp, hasLength(1));
    expect(errors, hasLength(1));
  });

  test('after close the app has its own handler back', () async {
    await start();
    await AbrovaTrace.close();
    flutterError('after close');
    expect(seenByApp, hasLength(1));
    expect(errors, isEmpty);
  });

  test('a handler set after the SDK is left alone by close', () async {
    await start();
    final mine = <FlutterErrorDetails>[];
    FlutterError.onError = mine.add;
    await AbrovaTrace.close();
    flutterError('mine');
    expect(mine, hasLength(1));
  });

  test('same message from two places: both are sent; the same error again within a minute is not', () async {
    await start();
    final one = StackTrace.fromString('#0      one (package:app/a.dart:1:1)');
    final two = StackTrace.fromString('#0      two (package:app/b.dart:2:2)');
    flutterError('Null check operator used on a null value', one);
    flutterError('Null check operator used on a null value', two);
    flutterError('Null check operator used on a null value', one);
    await until(() => errors.length >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(errors, hasLength(2));
  });

  test("a title of the app's own does not hide what was thrown", () async {
    await start();
    await AbrovaTrace.captureException(StateError('what happened'), message: 'my title');
    await until(() => errors.isNotEmpty);
    expect(errors.single['message'], 'my title');
    expect((errors.single['extra'] as Map)['exception_message'], contains('what happened'));
  });

  for (final code in [500, 503, 429, 408]) {
    test('answer $code: the error is kept and sent later with the same event id', () async {
      status = code;
      await start();
      expect(await AbrovaTrace.captureException(Exception('kept')).then((_) => true), isTrue);
      await until(() => errors.isNotEmpty);
      final kept = await OfflineStorageService.getStoredErrors();
      expect(kept, hasLength(1));
      final id = errors.single['event_id'];
      await AbrovaTrace.close();
      status = 201;
      await start();
      await until(() => errors.length >= 2);
      expect(errors.last['event_id'], id);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await OfflineStorageService.getStoredErrors(), isEmpty);
    });
  }

  for (final code in [400, 401, 409]) {
    test('answer $code: refused for good, not kept', () async {
      status = code;
      await start();
      await AbrovaTrace.captureException(Exception('refused'));
      await until(() => errors.isNotEmpty);
      expect(await OfflineStorageService.getStoredErrors(), isEmpty);
    });
  }
}
