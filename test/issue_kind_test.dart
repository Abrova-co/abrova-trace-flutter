import 'dart:convert';
import 'dart:io';

import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';
import 'package:abrova_trace_flutter_sdk/src/models/issue_kind.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Each error report says its kind (crash / freeze / error / warning), the same one the server works out from the
/// marks earlier versions sent.
void main() {
  group('issueKindOf matches the server on the shapes SDKs send', () {
    test('crashes', () {
      expect(issueKindOf({'platform': 'android', 'level': 'error', 'extra': {'error_type': 'uncaught_exception'}}), 'crash');
      expect(issueKindOf({'platform': 'flutter_android', 'extra': {'error_type': 'async_zone_error', 'caught_by': 'runZonedGuarded'}}), 'crash');
      expect(issueKindOf({'platform': 'flutter_ios', 'extra': {'error_type': 'isolate_error'}}), 'crash');
      expect(issueKindOf({'platform': 'flutter_ios', 'extra': {'error_type': 'isolate_error_unexpected_format'}}), 'crash');
      expect(issueKindOf({'platform': 'nodejs', 'extra': {'error_type': 'uncaughtException'}}), 'crash');
      expect(issueKindOf({'platform': 'android', 'level': 'fatal', 'extra': {'error_type': 'native_crash'}}), 'crash');
      expect(issueKindOf({'platform': 'flutter_android', 'extra': {'library': 'widgets library', 'widget_tree': '…'}}), 'crash');
      expect(issueKindOf({'platform': 'flutter_web', 'extra': {'library': null}}), 'crash');
      expect(issueKindOf({'platform': 'nextjs', 'extra': {'errorBoundary': true}}), 'crash');
      expect(issueKindOf({'platform': 'nextjs', 'extra': {'crashType': 'abnormal_termination'}}), 'crash');
    });

    test('freezes', () {
      expect(issueKindOf({'platform': 'android', 'extra': {'error_type': 'anr'}}), 'freeze');
      expect(issueKindOf({'platform': 'android', 'extra': {'error_type': 'native_crash', 'exit_reason': 'anr'}}), 'freeze');
      expect(issueKindOf({'platform': 'nextjs', 'extra': {'crashType': 'unresponsive'}}), 'freeze');
      expect(issueKindOf({'platform': 'android', 'extra_data': {'error_type': 'anr'}}), 'freeze');
    });

    test('errors and warnings', () {
      expect(issueKindOf({'platform': 'flutter_android', 'extra': <String, dynamic>{}}), 'error');
      expect(issueKindOf({'platform': 'flutter_android'}), 'error');
      expect(issueKindOf({'platform': 'ios', 'level': 'fatal', 'extra': <String, dynamic>{}}), 'error');
      expect(issueKindOf({'platform': 'flutter_web', 'extra': {'error_type': 'javascript_error'}}), 'error');
      expect(issueKindOf({'platform': 'flutter_web', 'extra': {'error_type': 'unhandled_rejection'}}), 'error');
      expect(issueKindOf({'platform': 'android', 'extra': {'error_type': 'native_crash'}, 'level': 'warning'}), 'crash');
      expect(issueKindOf({'platform': 'android', 'extra': {'library': 'x'}}), 'error'); // not a Flutter platform
      expect(issueKindOf({'platform': 'flutter_android', 'extra': {'error_type': 'x', 'library': 'y'}}), 'error');
      expect(issueKindOf({'platform': 'flutter_android', 'extra': {'error_type': 7}}), 'error');
      expect(issueKindOf({'platform': 'nextjs', 'level': 'warning'}), 'warning');
      expect(issueKindOf({'platform': 'nextjs', 'level': 'warn'}), 'warning');
      expect(issueKindOf({'extra_data': {'level': 'warning'}}), 'warning');
      expect(issueKindOf({'level': 'info'}), 'error');
    });

    test('a kind the report already says wins; an unknown one is ignored', () {
      expect(issueKindOf({'kind': 'freeze', 'extra': {'error_type': 'uncaught_exception'}}), 'freeze');
      expect(issueKindOf({'kind': 'nonsense', 'extra': {'error_type': 'anr'}}), 'freeze');
    });
  });

  group('AbrovaTraceError.toJson', () {
    AbrovaTraceError error({Map<String, dynamic>? extra, String? level, String? kind, String platform = 'flutter_ios'}) =>
        AbrovaTraceError(
          message: 'm',
          stackTrace: 's',
          platform: platform,
          environment: 'test',
          timestamp: DateTime.utc(2026),
          extra: extra,
          level: level,
          kind: kind,
        );

    test('without a level: no level field, kind error', () {
      final json = error().toJson();
      expect(json.containsKey('level'), isFalse);
      expect(json['kind'], 'error');
    });

    test('works the kind out from the marks', () {
      expect(error(extra: {'error_type': 'isolate_error'}).toJson()['kind'], 'crash');
      expect(error(extra: {'library': null, 'context': 'x'}).toJson()['kind'], 'crash');
      expect(error(extra: {'error_type': 'anr'}).toJson()['kind'], 'freeze');
      expect(error(extra: {'error_type': 'javascript_error'}, platform: 'flutter_web').toJson()['kind'], 'error');
    });

    test('a given kind and level are sent', () {
      final json = error(level: 'warning', kind: 'warning').toJson();
      expect(json['level'], 'warning');
      expect(json['kind'], 'warning');
    });

    test('the other fields are unchanged', () {
      final json = error(extra: {'a': 1}).toJson()..remove('kind');
      expect(json.keys.toSet(), {'message', 'stack_trace', 'platform', 'environment', 'timestamp', 'event_id', 'extra'});
    });
  });

  group('sent reports', () {
    late HttpServer server;
    late Directory dir;
    late List<Map<String, dynamic>> errors;
    late int status;
    FlutterExceptionHandler? testHandler;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null;
      dir = Directory.systemTemp.createTempSync('abrova_trace_kind_');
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
      testHandler = FlutterError.onError;
      FlutterError.onError = (_) {};
    });

    tearDown(() async {
      if (AbrovaTrace.isInitialized()) await AbrovaTrace.close();
      FlutterError.onError = testHandler;
      OfflineStorageService.resetForTesting();
      await server.close(force: true);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    AbrovaTraceConfig config() => AbrovaTraceConfig(
          apiKey: 'ab_live_test',
          apiUrl: 'http://127.0.0.1:${server.port}',
          environment: 'test',
          collectDeviceInfo: false,
        );

    Future<void> start() => AbrovaTrace.init(config());

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 60 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    test('an uncaught Flutter error is a crash, with no level', () async {
      await start();
      FlutterError.onError!(FlutterErrorDetails(exception: Exception('broken frame'), stack: StackTrace.current));
      await until(() => errors.isNotEmpty);
      expect(errors.single['kind'], 'crash');
      expect(errors.single.containsKey('level'), isFalse);
      expect(issueKindOf(errors.single..remove('kind')), 'crash'); // what the server works out without it
    });

    test('an uncaught async error (initWithZone) is a crash', () async {
      await AbrovaTrace.initWithZone(config(), () async {
        Future<void>(() => throw StateError('async boom'));
      });
      await until(() => errors.isNotEmpty);
      expect(errors.single['kind'], 'crash');
      expect((errors.single['extra'] as Map)['error_type'], 'async_zone_error');
      expect(errors.single.containsKey('level'), isFalse);
    });

    test('captureException without a level: kind error, no level field', () async {
      await start();
      await AbrovaTrace.captureException(Exception('caught'));
      await until(() => errors.isNotEmpty);
      expect(errors.single['kind'], 'error');
      expect(errors.single.containsKey('level'), isFalse);
      expect(errors.single['message'], 'Exception: caught');
    });

    test('captureException with level warning: kind and level warning', () async {
      await start();
      await AbrovaTrace.captureException(Exception('just a warning'), level: MessageLevel.warning);
      await until(() => errors.isNotEmpty);
      expect(errors.single['kind'], 'warning');
      expect(errors.single['level'], 'warning');
    });

    test('captureException with level error: kind and level error', () async {
      await start();
      await AbrovaTrace.captureException(Exception('an error'), level: MessageLevel.error);
      await until(() => errors.isNotEmpty);
      expect(errors.single['kind'], 'error');
      expect(errors.single['level'], 'error');
    });

    test('a report kept offline keeps its kind and level', () async {
      status = 503;
      await start();
      await AbrovaTrace.captureException(Exception('later'), level: MessageLevel.warning);
      await until(() => errors.isNotEmpty);
      final kept = await OfflineStorageService.getStoredErrors();
      expect(kept.single['kind'], 'warning');
      expect(kept.single['level'], 'warning');
      await AbrovaTrace.close();
      status = 201;
      await start();
      await until(() => errors.length >= 2);
      expect(errors.last['kind'], 'warning');
      expect(errors.last['level'], 'warning');
    });

    test('a report kept by an earlier version (no kind) still loads and is sent as it was', () async {
      final old = {
        'message': 'old crash',
        'stack_trace': '#0 main',
        'platform': 'flutter_android',
        'environment': 'test',
        'timestamp': '2026-12-01T10:00:00.000Z',
        'event_id': '11111111-2222-4333-8444-555555555555',
        'extra': {'error_type': 'isolate_error'},
      };
      File('${dir.path}/${OfflineStorageService.fileNameFor('ab_live_test')}').writeAsStringSync(jsonEncode([old]));
      await start();
      await until(() => errors.isNotEmpty);
      expect(errors.single, old);
      expect(issueKindOf(errors.single), 'crash');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await OfflineStorageService.getStoredErrors(), isEmpty);
    });
  });
}
