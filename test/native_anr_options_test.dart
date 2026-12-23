import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';
import 'package:abrova_trace_flutter_sdk/src/platform/abrova_trace_native_plugin.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ir.abrova.trace/flutter_sdk');
  late Map<Object?, Object?> sent;

  setUp(() {
    sent = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'init') sent = call.arguments as Map<Object?, Object?>;
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('the freeze watch is on with a 5 second timeout by default', () async {
    await AbrovaTraceNativePlugin.init(const AbrovaTraceConfig(apiKey: 'ab_test_0123456789'));
    expect(sent['captureAnr'], true);
    expect(sent['anrTimeoutMs'], 5000);
  });

  test('the app can turn the freeze watch off or change its timeout', () async {
    await AbrovaTraceNativePlugin.init(const AbrovaTraceConfig(apiKey: 'ab_test_0123456789', captureAnr: false));
    expect(sent['captureAnr'], false);

    await AbrovaTraceNativePlugin.init(
        const AbrovaTraceConfig(apiKey: 'ab_test_0123456789', anrTimeout: Duration(seconds: 8)));
    expect(sent['captureAnr'], true);
    expect(sent['anrTimeoutMs'], 8000);
  });

  test('copyWith keeps and changes the freeze options', () {
    const base = AbrovaTraceConfig(apiKey: 'ab_test_0123456789', captureAnr: false);
    expect(base.copyWith(debug: true).captureAnr, false);
    expect(base.copyWith(anrTimeout: const Duration(seconds: 3)).anrTimeout, const Duration(seconds: 3));
  });
}
