/// The kinds of issue an error report can be: the Console lists them as Crashes, Freezes, Errors and Warnings.
const List<String> issueKinds = ['crash', 'freeze', 'error', 'warning'];

/// `extra.error_type` values of uncaught errors that end the app or a part of it.
const Set<String> _crashTypes = {
  'uncaught_exception',
  'uncaughtException',
  'async_zone_error',
  'isolate_error',
  'isolate_error_unexpected_format',
  'native_crash',
};

String _str(Object? value) => value is String ? value : '';

/// The kind of an error report, from the report as it is sent (its JSON body).
///
/// A report that already says its kind keeps it. Otherwise the kind follows from the marks the report carries, the
/// same way reports from earlier versions of this SDK are sorted:
/// - `freeze`: the app stopped answering (`error_type` or `exit_reason` "anr");
/// - `crash`: an uncaught error (`error_type` of an uncaught handler, or a `FlutterError` with its `library` /
///   `widget_tree` fields);
/// - `warning`: reported with level "warning";
/// - `error`: everything else.
String issueKindOf(Map<String, dynamic> report) {
  final kind = report['kind'];
  if (kind is String && issueKinds.contains(kind)) return kind;

  final rawExtra = report['extra'] is Map ? report['extra'] : report['extra_data'];
  final Map extra = rawExtra is Map ? rawExtra : const {};
  final type = _str(extra['error_type']);

  if (type == 'anr' || extra['exit_reason'] == 'anr' || extra['crashType'] == 'unresponsive') return 'freeze';

  if (_crashTypes.contains(type)) return 'crash';
  if (extra['crashType'] == 'abnormal_termination' || extra['errorBoundary'] == true) return 'crash';
  if (type.isEmpty &&
      _str(report['platform']).startsWith('flutter') &&
      (extra.containsKey('library') || extra.containsKey('widget_tree'))) {
    return 'crash';
  }

  final level = _str(report['level']).isNotEmpty ? _str(report['level']) : _str(extra['level']);
  if (level == 'warning' || level == 'warn') return 'warning';
  return 'error';
}
