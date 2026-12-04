import 'package:abrova_trace_flutter_sdk/src/models/abrova_trace_error.dart';
import 'package:abrova_trace_flutter_sdk/src/models/breadcrumb.dart';
import 'package:abrova_trace_flutter_sdk/src/models/log_entry.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every time the SDK sends is UTC ("...Z"): a device in another time zone (a computer on Pacific time) sent its local
/// time without a zone, so Trace read it as UTC and its breadcrumbs showed hours away from the error.
void main() {
  // A local time on this machine (whatever its zone) and the same moment in UTC.
  final local = DateTime(2026, 12, 4, 10, 13, 13, 243);
  final utc = local.toUtc().toIso8601String();

  void sameMoment(Object? sent) {
    expect(sent, isA<String>());
    expect(sent as String, endsWith('Z'));
    expect(sent, utc);
    expect(DateTime.parse(sent).isAtSameMomentAs(local), isTrue);
  }

  test('a breadcrumb', () {
    sameMoment(Breadcrumb(message: 'm', type: BreadcrumbType.info, timestamp: local).toJson()['timestamp']);
  });

  test('a breadcrumb read back from the offline queue keeps its moment', () {
    final again = Breadcrumb.fromJson(Breadcrumb(message: 'm', type: BreadcrumbType.info, timestamp: local).toJson());
    expect(again.timestamp.isAtSameMomentAs(local), isTrue);
  });

  test('an error', () {
    final error = AbrovaTraceError(message: 'm', stackTrace: 's', platform: 'flutter', environment: 'production', timestamp: local);
    sameMoment(error.toJson()['timestamp']);
  });

  test('a log line', () {
    sameMoment(LogEntry(message: 'm', level: LogLevel.info, timestamp: local).toJson()['timestamp']);
  });
}
