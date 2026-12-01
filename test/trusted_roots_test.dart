import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:abrova_trace_flutter_sdk/src/trusted_roots_io.dart';

void main() {
  test('every root certificate loads, also twice', () {
    expect(abrovaRoots, hasLength(4));
    final context = SecurityContext(withTrustedRoots: false);
    for (final pem in [...abrovaRoots, ...abrovaRoots]) {
      context.setTrustedCertificatesBytes(utf8.encode(pem));
    }
    addAbrovaRoots(SecurityContext(withTrustedRoots: true));
    trustAbrovaRoots();
  });
}
