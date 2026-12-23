import 'package:flutter/foundation.dart' show kIsWeb;

/// The headers of every request the SDK sends to Trace.
///
/// In a browser the User-Agent is left out: the browser sends its own, a page
/// can't set it, and Safari and Firefox refuse the whole request when a page
/// tries. On Android, iOS and computers the SDK's User-Agent is sent as before.
Map<String, String> traceHeaders(String apiKey, String userAgent, {bool web = kIsWeb}) => {
      'Content-Type': 'application/json',
      'X-API-Key': apiKey,
      if (!web) 'User-Agent': userAgent,
    };
