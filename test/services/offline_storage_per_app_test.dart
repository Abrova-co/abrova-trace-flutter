import 'dart:convert';
import 'dart:io';

import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Unsent errors belong to one app and one project. On a computer the documents folder is shared by every app of
/// the user, so an error kept there by one app was sent by the next app to start, with that app's key, into that
/// app's project. Now they live in the app's own support folder, in a file per project key.
void main() {
  late Directory documents;
  late Directory supportA;
  late Directory supportB;
  late Directory support;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    documents = Directory.systemTemp.createTempSync('abrova_trace_docs_');
    supportA = Directory.systemTemp.createTempSync('abrova_trace_support_a_');
    supportB = Directory.systemTemp.createTempSync('abrova_trace_support_b_');
    support = supportA;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => switch (call.method) {
        'getApplicationDocumentsDirectory' => documents.path,
        'getApplicationSupportDirectory' => support.path,
        _ => null,
      },
    );
    OfflineStorageService.resetForTesting();
  });

  tearDown(() {
    OfflineStorageService.resetForTesting();
    for (final d in [documents, supportA, supportB]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  AbrovaTraceError anError(String message, {String? release}) => AbrovaTraceError(
        message: message,
        stackTrace: 'at main',
        platform: 'flutter_macos',
        environment: 'production',
        release: release,
        timestamp: DateTime.now(),
      );

  File oldDocumentsFile() => File('${documents.path}/abrova_trace_offline_errors.json');

  test('errors are kept in the app support folder, never in the shared documents folder', () async {
    OfflineStorageService.useKey('ab_live_app_one');
    await OfflineStorageService.storeError(anError('kept'));

    expect(documents.listSync(), isEmpty);
    final files = supportA.listSync().whereType<File>().toList();
    expect(files, hasLength(1));
    expect(files.single.path, endsWith(OfflineStorageService.fileNameFor('ab_live_app_one')));
    // The key itself is not written into the file name.
    expect(files.single.path, isNot(contains('ab_live_app_one')));
  });

  test('two apps on one computer (own support folders) never see each other\'s errors', () async {
    OfflineStorageService.useKey('ab_live_app_one');
    await OfflineStorageService.storeError(anError('app one error', release: 'one@1.0.0'));

    // The other app starts: its own support folder, its own key.
    OfflineStorageService.resetForTesting();
    support = supportB;
    OfflineStorageService.useKey('ab_live_app_two');
    expect(await OfflineStorageService.getStoredErrors(), isEmpty);

    // Back in the first app, its error is still waiting.
    OfflineStorageService.resetForTesting();
    support = supportA;
    OfflineStorageService.useKey('ab_live_app_one');
    final stored = await OfflineStorageService.getStoredErrors();
    expect(stored.single['message'], 'app one error');
  });

  test('two keys in the same folder keep separate files (same app, project key changed)', () async {
    OfflineStorageService.useKey('ab_live_one');
    await OfflineStorageService.storeError(anError('for one'));

    OfflineStorageService.useKey('ab_live_two');
    expect(await OfflineStorageService.getStoredErrors(), isEmpty);
    await OfflineStorageService.storeError(anError('for two'));

    OfflineStorageService.useKey('ab_live_one');
    final stored = await OfflineStorageService.getStoredErrors();
    expect(stored.map((e) => e['message']), ['for one']);
  });

  test('computer: the old shared documents file is left alone (its errors may belong to another app)', () async {
    OfflineStorageService.isPhoneForTesting = false;
    final old = jsonEncode([anError('another app', release: 'other@1.0.0').toJson()]);
    oldDocumentsFile().writeAsStringSync(old);

    OfflineStorageService.useKey('ab_live_app_two');
    expect(await OfflineStorageService.getStoredErrors(), isEmpty);
    expect(oldDocumentsFile().readAsStringSync(), old);
  });

  test('phone: errors an older version kept in documents (the app\'s own folder there) are moved once', () async {
    OfflineStorageService.isPhoneForTesting = true;
    oldDocumentsFile().writeAsStringSync(jsonEncode([anError('from 0.3.6').toJson()]));

    OfflineStorageService.useKey('ab_live_app');
    final stored = await OfflineStorageService.getStoredErrors();
    expect(stored.single['message'], 'from 0.3.6');
    expect(oldDocumentsFile().existsSync(), isFalse);

    // Sent and removed: it does not come back on the next start.
    await OfflineStorageService.removeError(0);
    OfflineStorageService.resetForTesting();
    OfflineStorageService.isPhoneForTesting = true;
    OfflineStorageService.useKey('ab_live_app');
    expect(await OfflineStorageService.getStoredErrors(), isEmpty);
  });

  test('a missing support folder is created', () async {
    supportA.deleteSync(recursive: true);
    OfflineStorageService.useKey('ab_live_app');
    await OfflineStorageService.storeError(anError('kept'));
    expect(await OfflineStorageService.getStoredErrors(), hasLength(1));
  });
}
