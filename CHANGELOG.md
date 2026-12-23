# Changelog

## 0.4.3 - 2026-12-24

- Errors kept on the device while it could not reach the server are sent while the app runs: they are tried again every minute until none is left, and right after the next error that goes through, not only at the next start. Reports the server refuses for good are dropped and the others kept, as before; each keeps its event id and the time it happened.
- Uses the Android and iOS Trace SDKs 0.4.2, which do the same for errors kept by the native side.

## 0.4.2 - 2026-12-24

- Android and iOS: no false freeze (ANR) reports while the app starts. The freeze watch begins once the app has drawn its first frame. Loading a debug build (several seconds) or a cold start on a slow phone was reported as a freeze. Freezes while the app is on screen are reported as before; nothing is reported while a debugger is attached.
- New options `captureAnr` (default `true`) and `anrTimeout` (default 5 seconds, at least 1 second) in `AbrovaTraceConfig` turn the freeze watch on Android and iOS off or change how long the main thread must be stuck. No effect on web and desktop.
- Uses the Android and iOS Trace SDKs 0.4.1.

## 0.4.1 - 2026-12-23

- Web: logs, errors and sessions now reach Abrova Trace from Safari (every browser on iPhone and iPad) and Firefox. In a browser the SDK no longer sets the `User-Agent` header, which those browsers refused; the browser sends its own. Android, iOS and desktop send the SDK's `User-Agent` as before. Nothing to change in your code.

## 0.4.0 - 2026-12-22

- Every error says what it is, so Abrova Trace can list it under Crashes, Freezes, Errors or Warnings: uncaught Flutter, async and isolate errors are crashes, errors you capture are errors.
- `captureException` takes an optional `level`. `AbrovaTrace.captureException(e, stackTrace: stackTrace, level: MessageLevel.warning)` reports a warning. Without `level` nothing changes.
- Errors kept while offline keep what they are when they are sent later. Errors kept by an earlier version are sent as before.
- Uses the Android and iOS Trace SDKs 0.4.0, so native crashes and freezes say what they are too.

## 0.3.7 - 2026-12-11

- Errors waiting to be sent are kept in the app's own folder, in a file for each project key. On a computer they were kept in the user's Documents folder, which every app shares, so another app built with this SDK could send them to its own project. Now an app only ever sends its own errors, to its own project.
- Phones: errors an earlier version kept are moved to the new place on the first start and sent as before. Computers: the old file in Documents is left alone, because its errors may belong to another app.

## 0.3.6 - 2026-12-04

- Breadcrumbs, log lines and messages carry their time in UTC. On a device whose clock is set to another time zone they were sent as local time without a zone, so the dashboard showed them hours away from the error.

## 0.3.5 - 2026-12-04

- Android: Java and Kotlin crashes in the first seconds of a launch keep their stack. The Android SDK now starts when the app's process starts, with the configuration your Dart code gave at its last launch (the first launch after install starts it from Dart, as before). After an app update the saved release takes the new version and build number.
- Native SDK Android 0.3.3.

## 0.3.4 - 2026-12-01

- Windows and Linux: more reliable connections on newly installed computers.

## 0.3.3 - 2026-11-30

- An uncaught async error (`initWithZone`) has its own message as the title (it was "Uncaught async error", and what was thrown was lost).
- `captureException` with a `message` also sends what was thrown (`exception_type`, `exception_message`).
- Native SDKs Android 0.3.2 and iOS 0.3.2: logging from any thread, readable native crashes in release builds, and a wrong key never stops the app. Android release apps no longer stop at launch with Android Gradle Plugin 9 (the Flutter template's; "WorkDatabase").

## 0.3.2 - 2026-11-30

- Errors caught automatically name their session (`session_id`), so they count in "users affected".
- The app's own `FlutterError.onError` handler (or Flutter's, which prints the error) still runs. `close()` gives it back.
- Errors with the same message from different places in the code are both sent; only the same error is held back for a
  minute.
- An error the server could not take (408, 429, 5xx) is kept and sent later, also one caught by the native side
  (native SDKs Android 0.3.1 and iOS 0.3.1).

## 0.3.1 - 2026-11-14

- Uses native SDKs Android 0.3.0 and iOS 0.3.0. They can report sessions themselves; in a Flutter app the Flutter SDK
  does it, so each launch is still counted once.

## 0.3.0 - 2026-11-14

- Release health: the SDK reports one session per app launch (and a new one after 30 minutes in the background), and
  reports it as crashed after an uncaught error or a native crash (Android 11+ and iOS, at the next launch). Abrova
  Trace shows crash-free sessions and users per release. On by default; `enableReleaseHealth: false` turns it off.
  Sessions are free. Only a random install id made on the device is sent, never a device id.
- Errors now name the session they happened in (`session_id`), the same one release health reports.

## 0.2.8 - 2026-10-30

- iOS: Swift Package Manager support. Flutter apps with Swift Package Manager on (the default in current Flutter) get the native iOS SDK from Abrova Center through it; apps on CocoaPods work as before.

## 0.2.7 - 2026-10-28

- Uses native SDKs Android 0.2.4 and iOS 0.2.5: a native abort on Android is reported once (before, it could also arrive a second time as a JVM crash), and one hang on iOS is one ANR report (before, one was sent every few seconds while the app stayed frozen).

## 0.2.6 - 2026-10-27

- Installs with the `pubspec.yaml` line only. Android and iOS need no setup: remove the Abrova Maven repository from `android/build.gradle` and the `AbrovaTrace` line from `ios/Podfile` if you added them for an earlier version.
- Fix: `initWithZone()` no longer prints "Failed to initialize offline storage: Binding has not yet been initialized" at start. Offline storage now sets itself up once the app has started.
- Fix: errors stored offline at the same moment are all kept (before, one could be lost).

## 0.2.5 - 2026-10-06

- Uses native SDKs Android 0.2.3 and iOS 0.2.4: crashes on the Android main thread are reported, app launch on iOS never waits for a crash report, and crash reports are kept when the server or network fails.
- Android: one hang is one ANR report, and no false ANR reports after a crash.
- A report that is sent again is counted once: every error carries an `event_id` that stays the same on each attempt.
- With `initWithZone()`, errors kept while offline are sent on the next start.
- Minimum Android version is API 19.

## 0.2.2 - 2026-10-05

First public release.

- Automatic capture of uncaught Flutter and async Dart errors.
- Native crash capture on Android and iOS, reported on the next app start.
- Manual `captureException` and `captureMessage`, with user id, tags and extra data.
- Breadcrumbs: manual, navigation (`AbrovaTraceNavigatorObserver`), taps and HTTP requests.
- Batched app logging with levels from trace to fatal.
- Performance monitoring: HTTP request tracing for the `http` package and `trackOperation` for your own code.
- Device, OS and app details attached to events, and offline storage of errors on Android and iOS.
