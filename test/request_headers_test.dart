import 'dart:io';

import 'package:abrova_trace_flutter_sdk/src/network/request_headers.dart';
import 'package:flutter_test/flutter_test.dart';

/// A browser refuses a request to another site when the page sets a header the
/// server doesn't allow. Safari and Firefox treat User-Agent that way, so on the
/// web the SDK must leave it to the browser.
void main() {
  test('in a browser the User-Agent is left to the browser', () {
    final h = traceHeaders('key', 'AbrovaTrace-SDK/1.0 (web)', web: true);
    expect(h.keys, unorderedEquals(['Content-Type', 'X-API-Key']));
    expect(h['X-API-Key'], 'key');
  });

  test('on phones and computers the SDK sends its User-Agent', () {
    final h = traceHeaders('key', 'AbrovaTrace-SDK/1.0 (android)', web: false);
    expect(h['User-Agent'], 'AbrovaTrace-SDK/1.0 (android)');
    expect(h['Content-Type'], 'application/json');
  });

  test('every request builds its headers with traceHeaders', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('request_headers.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (RegExp(r"""['"]User-Agent['"]\s*:""").hasMatch(lines[i])) offenders.add('${f.path}:${i + 1}');
      }
    }
    expect(offenders, isEmpty, reason: 'set headers through traceHeaders() so the web leaves User-Agent out');
  });
}
