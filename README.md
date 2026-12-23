# Abrova Trace for Flutter

Flutter plugin for Abrova Trace: it reports Dart errors, native Android and iOS crashes, messages, logs and performance data from your app to your Abrova Trace project.

## Requirements

- Dart 3.8.1 or later
- Android: minSdk 19 or later
- iOS: 12.0 or later
- Web: Dart errors, messages, logs and performance work; native crash capture is Android and iOS only

## Install

Add the package to `pubspec.yaml`:

```yaml
# pubspec.yaml
dependencies:
  abrova_trace_flutter_sdk:
    hosted: https://center.abrova.ir/api/packages/abrova/pub
    version: ^0.4.3
```

Then run `flutter pub get`. Nothing else is needed: the native Android and iOS SDKs come with the plugin.

If your app uses CocoaPods instead of Swift Package Manager, add these two lines at the top of `ios/Podfile`:

```ruby
source 'https://center.abrova.ir/abrova/specs.git'
source 'https://cdn.cocoapods.org/'
```

## Quick start

Get your API key from the Abrova console, then wrap your app start in `initWithZone`. Call it before `WidgetsFlutterBinding.ensureInitialized()`.

```dart
import 'package:flutter/material.dart';
import 'package:abrova_trace_flutter_sdk/abrova_trace_flutter_sdk.dart';

Future<void> main() async {
  await AbrovaTrace.initWithZone(
    AbrovaTraceConfig(
      apiKey: 'ab_live_your_api_key',
      environment: 'production',
      release: '1.0.0',
    ),
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      runApp(const MyApp());
    },
  );
}
```

Uncaught Flutter and async errors are now reported as they happen, and native Android and iOS crashes on the next app start.

## Usage

Capture an exception:

```dart
try {
  await checkout();
} catch (e, stackTrace) {
  await AbrovaTrace.captureException(e, stackTrace: stackTrace, extra: {'cart_items': 3});
}
```

Report something that is not a real error as a warning (listed under Warnings in Abrova Trace):

```dart
await AbrovaTrace.captureException(e, stackTrace: stackTrace, level: MessageLevel.warning);
```

Capture a message:

```dart
await AbrovaTrace.captureMessage('Checkout finished', level: MessageLevel.info, tags: {'plan': 'pro'});
```

Set the user and tags sent with every event:

```dart
AbrovaTrace.setUserId('user-123');
AbrovaTrace.setTag('app_variant', 'full');
```

Add a breadcrumb, record taps as breadcrumbs, and track navigation (each route change becomes a breadcrumb):

```dart
AbrovaTrace.addBreadcrumb('Opened cart', type: BreadcrumbType.user, data: {'items': 3});
AbrovaTrace.enableGestureBreadcrumbs(); // call once after init

MaterialApp(navigatorObservers: [AbrovaTraceNavigatorObserver()], home: const HomePage());
```

Send logs (batched; levels: `trace`, `debug`, `info`, `warn`, `logError`, `fatal`):

```dart
AbrovaTrace.enableLogging(sourceId: 'my-flutter-app', sourceName: 'My Flutter App');
AbrovaTrace.info('Order created', metadata: {'order_id': 123});
```

Trace HTTP requests made with the `http` package, and time your own operations:

```dart
final client = AbrovaTrace.createPerformanceClient();
final response = await client.get(Uri.parse('https://api.example.com/data'));
final profile = await AbrovaTrace.trackOperation('fetchUserProfile', () => api.fetchProfile());
```

## Release health

The SDK reports one session per app launch, and a new one after 30 minutes in the background. A session that ends
in a crash is reported as crashed: an uncaught error at once, a native crash at the next launch. Abrova Trace then
shows crash-free sessions and crash-free users for each `release`, so set `release` to your app's version.

It sends a random install id made on the device (never a device id), a random session id, the start time, the
release, the environment, the platform and the user id set with `setUserId`. Sessions are free. Turn it off with
`enableReleaseHealth: false`.

## Configuration

Options of `AbrovaTraceConfig`:

| Option | Default | Description |
|--------|---------|-------------|
| `apiKey` | required | API key from the Abrova console (`ab_live_...` or `ab_test_...`) |
| `environment` | `'production'` | Environment name |
| `release` | `null` | Your app version |
| `enabled` | `true` | Set to `false` to send nothing |
| `captureUncaughtErrors` | `true` | Report uncaught errors automatically |
| `sampleRate` | `1.0` | Share of errors to send, from 0.0 to 1.0 |
| `maxBreadcrumbs` | `20` | Number of breadcrumbs kept |
| `enableOfflineStorage` | `true` | Store errors while offline and send them later (Android and iOS) |
| `collectDeviceInfo` | `true` | Attach device, OS and app details to events |
| `enableReleaseHealth` | `true` | Report sessions, so Abrova Trace shows crash-free sessions and users per release |
| `timeout` | `30` | Request timeout in seconds |
| `debug` | `false` | Print SDK debug logs |
| `apiUrl` | `https://trace.abrova.ir` | Abrova Trace API address |

## License

MIT, see [LICENSE](LICENSE).
