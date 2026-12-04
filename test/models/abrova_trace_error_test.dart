import 'package:flutter_test/flutter_test.dart';
import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';

void main() {
  group('AbrovaTraceError', () {
    test('creates error with required fields', () {
      final now = DateTime.now();
      final error = AbrovaTraceError(
        message: 'Test error',
        stackTrace: 'stack trace here',
        platform: 'flutter_ios',
        environment: 'production',
        timestamp: now,
      );

      expect(error.message, 'Test error');
      expect(error.stackTrace, 'stack trace here');
      expect(error.platform, 'flutter_ios');
      expect(error.environment, 'production');
      expect(error.timestamp, now);
      expect(error.release, isNull);
      expect(error.extra, isNull);
      expect(error.tags, isNull);
      expect(error.url, isNull);
    });

    test('creates error with all optional fields', () {
      final now = DateTime.now();
      final error = AbrovaTraceError(
        message: 'Full error',
        stackTrace: 'stack',
        platform: 'flutter_android',
        environment: 'staging',
        timestamp: now,
        release: '1.0.0',
        extra: {'key': 'value'},
        tags: {'tag1': 'val1'},
        url: 'https://example.com/page',
      );

      expect(error.release, '1.0.0');
      expect(error.extra, {'key': 'value'});
      expect(error.tags, {'tag1': 'val1'});
      expect(error.url, 'https://example.com/page');
    });

    group('toJson', () {
      test('includes required fields', () {
        final now = DateTime(2024, 1, 15, 10, 30, 0);
        final error = AbrovaTraceError(
          message: 'Test error',
          stackTrace: 'stack trace',
          platform: 'flutter_ios',
          environment: 'production',
          timestamp: now,
        );

        final json = error.toJson();

        expect(json['message'], 'Test error');
        expect(json['stack_trace'], 'stack trace');
        expect(json['platform'], 'flutter_ios');
        expect(json['environment'], 'production');
        expect(json['timestamp'], now.toUtc().toIso8601String()); // always UTC, whatever the device's zone
      });

      test('includes release_version when set', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_ios',
          environment: 'prod',
          timestamp: DateTime.now(),
          release: '2.0.0',
        );

        final json = error.toJson();
        expect(json['release_version'], '2.0.0');
      });

      test('does not include release_version when null', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_ios',
          environment: 'prod',
          timestamp: DateTime.now(),
        );

        final json = error.toJson();
        expect(json.containsKey('release_version'), isFalse);
      });

      test('includes tags when present', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_ios',
          environment: 'prod',
          timestamp: DateTime.now(),
          tags: {'severity': 'high', 'module': 'auth'},
        );

        final json = error.toJson();
        expect(json['tags'], {'severity': 'high', 'module': 'auth'});
      });

      test('does not include tags when empty', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_ios',
          environment: 'prod',
          timestamp: DateTime.now(),
          tags: {},
        );

        final json = error.toJson();
        expect(json.containsKey('tags'), isFalse);
      });

      test('extracts breadcrumbs from extra to root level', () {
        final breadcrumbs = [
          {'message': 'crumb1', 'type': 'info'},
          {'message': 'crumb2', 'type': 'error'},
        ];
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_ios',
          environment: 'prod',
          timestamp: DateTime.now(),
          extra: {'breadcrumbs': breadcrumbs, 'other_key': 'other_value'},
        );

        final json = error.toJson();
        expect(json['breadcrumbs'], breadcrumbs);
        expect((json['extra'] as Map)['other_key'], 'other_value');
        expect((json['extra'] as Map).containsKey('breadcrumbs'), isFalse);
      });

      test('extracts url from extra to root level when url field is null', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_web',
          environment: 'prod',
          timestamp: DateTime.now(),
          extra: {'url': 'https://app.example.com/dashboard', 'other': 'data'},
        );

        final json = error.toJson();
        expect(json['url'], 'https://app.example.com/dashboard');
        expect((json['extra'] as Map).containsKey('url'), isFalse);
      });

      test('keeps url field over extra url', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_web',
          environment: 'prod',
          timestamp: DateTime.now(),
          url: 'https://main-url.com',
          extra: {'url': 'https://extra-url.com'},
        );

        final json = error.toJson();
        expect(json['url'], 'https://main-url.com');
      });

      test('omits extra when empty after extraction', () {
        final error = AbrovaTraceError(
          message: 'err',
          stackTrace: 'st',
          platform: 'flutter_ios',
          environment: 'prod',
          timestamp: DateTime.now(),
          extra: {
            'breadcrumbs': [
              {'message': 'crumb'},
            ],
          },
        );

        final json = error.toJson();
        expect(json.containsKey('extra'), isFalse);
        expect(json['breadcrumbs'], isNotNull);
      });
    });

    test('toString returns formatted string', () {
      final error = AbrovaTraceError(
        message: 'Test',
        stackTrace: 'st',
        platform: 'flutter_ios',
        environment: 'production',
        timestamp: DateTime.now(),
      );

      expect(
        error.toString(),
        'AbrovaTraceError(message: Test, platform: flutter_ios, environment: production)',
      );
    });
  });

  group('event id', () {
    AbrovaTraceError make() => AbrovaTraceError(
      message: 'boom',
      stackTrace: 'stack',
      platform: 'flutter',
      environment: 'production',
      timestamp: DateTime.utc(2026, 1, 1),
    );

    test('every error has its own id, sent as event_id', () {
      final first = make();
      final second = make();

      expect(first.eventId, isNot(second.eventId));
      expect(first.toJson()['event_id'], first.eventId);
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(first.eventId),
        isTrue,
      );
    });

    test('the same error keeps its id every time it is serialised', () {
      final error = make();
      expect(error.toJson()['event_id'], error.toJson()['event_id']);
    });
  });
}
