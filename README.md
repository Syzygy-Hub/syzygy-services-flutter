[![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?style=flat&logo=flutter&logoColor=white)](https://flutter.dev) [![Dart](https://img.shields.io/badge/Dart-%3E%3D3.9-0175C2?style=flat&logo=dart&logoColor=white)](https://dart.dev) [![CI](https://img.shields.io/github/actions/workflow/status/Syzygy-Hub/syzygy-services-flutter/ci.yml?label=ci&style=flat)](https://github.com/Syzygy-Hub/syzygy-services-flutter/actions/workflows/ci.yml) [![Version](https://img.shields.io/badge/version-3.5.7-D85A30?style=flat)](https://github.com/Syzygy-Hub/syzygy-services-flutter/releases) [![License](https://img.shields.io/badge/License-MIT-green?style=flat)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-dark-1200.png">
  <img src="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-light-1200.png" alt="Syzygy" width="600">
</picture>

# syzygy-services-flutter

Concrete I/O service implementations for the Syzygy Flutter ecosystem — networking, persistence, auth, file management, push notifications, device services, remote config, analytics, crash reporting, and WebSocket.

## About

syzygy-services-flutter is the I/O layer for Syzygy Flutter apps: the concrete implementations of Foundation's contracts for networking, storage, authentication, connectivity and WebSockets, plus files, push notifications, device information and remote config. It depends on Foundation only, never on Core. Every service sits behind an interface, so you can swap it in tests or production.

### Ecosystem

Part of the Syzygy cross-platform mobile ecosystem. See the [ecosystem architecture](https://github.com/Syzygy-Hub/.github/blob/main/engineering/architecture/syzygy-ecosystem.md).

## Platforms

| Platform | Min Version | Package Manager | Status |
|---|---|---|---|
| Flutter | Dart 3.9+ | pub.dev | ✅ Supported |

## Requirements

- Dart SDK `>=3.9.0`
- A pure Dart package. The built-in HTTP transport, WebSocket, file and device
  services use `dart:io`, so they do not run on the web.

### Dependencies

- [`syzygy_foundation_flutter`](https://pub.dev/packages/syzygy_foundation_flutter) `^3.5.7`

## Installation

```yaml
dependencies:
  syzygy_services_flutter: ^3.5.7
```

## Architecture

**Module structure:**

- `syzygy_services_flutter.dart` — production code; a folder per module
- `testing.dart` — test doubles

**Depends on:** syzygy-foundation-flutter

**Used by:** apps, such as syzygy-base-flutter

## Modules

| Module | Contract | Implementation (`syzygy_services_flutter.dart`) | Test doubles (`testing.dart`) |
|--------|----------|----------------|--------------|
| `networking` | `NetworkClientProtocol` | `HttpNetworkClient`, `AuthenticatedNetworkClient` | `RecordingBackoffClock` |
| `persistence` | `StorageProvider` | `SecureStorageProvider` | `InMemoryStorageProvider`, `InMemoryStoreAdapter` |
| `auth` | `AuthProvider` | `TokenAuthProvider` | |
| `filemanagement` | `FileProvider` | `IoFileProvider` | |
| `pushnotifications` | `PushProvider` | `AdapterPushProvider` | `InMemoryPushProvider`, `StubPushAdapter` |
| `deviceservices` | `DeviceProvider` | `IoDeviceProvider` | |
| `remoteconfig` | `RemoteConfigProvider` | `NetworkRemoteConfigProvider` | `InMemoryRemoteConfigProvider` |
| `analytics` | `ServicesAnalyticsProvider` | your SDK | `ConsoleAnalyticsProvider`, `InMemoryAnalyticsProvider` |
| `crashreporting` | `CrashReporter` | your SDK | `ConsoleCrashReporter`, `InMemoryCrashReporter` |
| `websocket` | `WebSocketProvider` | `DartWebSocketProvider` | `InMemoryWebSocketProvider` |
| `connectivity` | `ConnectivityProvider` | `ReportedConnectivityProvider`, `PollingConnectivityProvider` | |

### Redaction

Secrets are hidden as `<redacted>` in logged headers and URLs, URLs inside text and error messages, event and screen names, analytics properties and traits, crash metadata and breadcrumbs, by key name (ignoring case, `-` and `_`): passwords, tokens, API keys, cookies, signatures, card and similar fields. In a URL, the userinfo and a non-empty fragment (whole) are hidden, and in query parameters `key` and `sig` are hidden too. Inside text a URL ends at white space, a quote or an angle bracket. Text that starts with a URL is first read as one URL, so a value with spaces or quotes is hidden to its end, with any text after it. The same goes for a message after a type name in error text and stack traces, such as `Exception: https://...`. An existing `<redacted>` is left as it is.

### Clocks

Whatever Services reads the time for (token expiry, remote config age, crash and breadcrumb timestamps, log timing, in-memory doubles) accepts a Foundation `TimeProvider`, for tests and demos; the system clock is the default. Retry back-off is unaffected.

## Usage

### Sign-in and token refresh

```dart
import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';

Future<void> example(SecureStoreAdapter keychain) async {
  final auth = TokenAuthProvider(
    storage: SecureStorageProvider(adapter: keychain),
    refreshConfig: const TokenRefreshConfig(
      endpoint: 'https://auth.example.com/oauth/token',
      clientId: 'my-app',
    ),
  );
  await auth.restore();

  final api = AuthenticatedNetworkClient(
    HttpNetworkClient(),
    auth,
    const ['api.example.com', '*.cdn.example.com'],
  );

  try {
    await api.execute(const NetworkRequest(
      url: 'https://api.example.com/me',
      method: NetworkMethod.get,
    ));
  } on HttpNetworkError catch (e) {
    // Every final non-2xx throws: statusCode, headers and body are set.
    print(e.message); // "HTTP 404"
  }

  auth.authenticate(const AuthToken(accessToken: 'a', refreshToken: 'r'));
  await auth.flush(); // wait for the storage writes
}
```

Tokens are sent over `https` only, in debug builds and to `localhost` too: an `http` request goes out without the token, and `refresh()` refuses an `http` endpoint.

`refresh()` sends `grant_type=refresh_token`. A 400 or 401 signs the user out; any other failure keeps the token. Calls made while a refresh is running share one request. A sign-in or sign-out during it wins: only the calls that joined before the new sign-in get the newer token or `cancelled`. A `refresh()` made after a new sign-in starts its own refresh and does not join the old one. The request never follows a redirect, and `refresh()` returns after the new token has been written to storage, or the rejected one removed.

### HTTP

- `maxRetries` (default 3, so up to 4 attempts) applies to GET, HEAD, PUT,
  DELETE and requests with an `Idempotency-Key` header, on transport errors,
  timeouts and statuses 408, 429, 500, 502, 503 and 504.
- A numeric `Retry-After` replaces the backoff, capped at 8 s.
- `NetworkRequest.timeoutSeconds` covers each attempt, including the body.
- Token refresh is never redirected; a 3xx keeps the token and throws.
- A redirect to another origin drops every header with a sensitive name (see
  [Redaction](#redaction)), not only `Authorization`.

### Certificate pinning

With `dart:io`, trust only your certificate (or your CA) and pass the client in.
It is never closed by this package.

```dart
HttpClient pinnedClient(List<int> pem) {
  final context = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(pem);
  return HttpClient(context: context);
}

void usePinned(List<int> pem) {
  final http = HttpNetworkClient(client: pinnedClient(pem));
  final socket = DartWebSocketProvider(client: pinnedClient(pem));
}
```

To use `package:http` instead, implement `HttpTransport`. Redirects must stay
off so that credentials are never carried to another host. For pinning, give it
an `IOClient(pinnedClient(pem))`.

```dart
class HttpPackageTransport implements HttpTransport {
  HttpPackageTransport(this.client);

  final http.Client client;

  @override
  Future<NetworkResponse> send(
      NetworkRequest request, Future<void> abort) async {
    final outgoing =
        http.Request(request.method.value, Uri.parse(request.url))
          ..followRedirects = false
          ..headers.addAll(request.headers);
    final body = request.body;
    if (body != null) outgoing.bodyBytes = body;
    final response = await http.Response.fromStream(
        await client.send(outgoing));
    return NetworkResponse(
      statusCode: response.statusCode,
      data: response.bodyBytes,
      headers: response.headers,
    );
  }

  @override
  void close() {}
}
```

This version ignores `abort`: the caller still gets the timeout, but the request
runs on. Browser clients follow redirects themselves, so this package cannot
drop headers there.

### Secure storage

Without a `SecureStoreAdapter`, `SecureStorageProvider` (the default for
`TokenAuthProvider`) keeps values in memory only and logs one warning. To
persist them, wrap a keychain library in your app, for example
[`flutter_secure_storage`](https://pub.dev/packages/flutter_secure_storage)
(not a dependency of this package):

```dart
class KeychainAdapter implements SecureStoreAdapter {
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}
```

Configure the library's iOS accessibility and Android backup exclusion as it
documents.

### Biometrics

```dart
// With package:local_auth in your app.
class LocalAuthBiometrics implements BiometricAuthenticator {
  LocalAuthBiometrics._(this._auth, this._available);

  final LocalAuthentication _auth;
  final bool _available;

  static Future<LocalAuthBiometrics> create() async {
    final auth = LocalAuthentication();
    return LocalAuthBiometrics._(auth, await auth.canCheckBiometrics);
  }

  @override
  bool isAvailable() => _available;

  @override
  Future<bool> authenticate(String reason) =>
      _auth.authenticate(localizedReason: reason);
}
```

Pass it as `TokenAuthProvider(biometrics: ...)` and add the platform setup the
library asks for (`NSFaceIDUsageDescription` on iOS).

**Limits:**

- It is a yes/no check inside the app.
- It does not encrypt or bind the stored token.
- A rooted, jailbroken or modified app can bypass it.
- The server must verify anything sensitive.
- Which biometrics count is decided by your adapter.

### Online or offline

This package has no native detector. Report states from your own, or poll.

```dart
void connectivity() {
  // Your detector (for example connectivity_plus) calls report.
  final reported = ReportedConnectivityProvider()
    ..report(ConnectivityState.connected);

  // Or ask a URL of yours, 30 s (at least 1 s) after each check ends.
  // Any HTTP status is online; redirects are not followed.
  final polling = PollingConnectivityProvider(
    urlConnectivityCheck('https://api.example.com/health'),
  );
  polling.stateStream.listen((state) {/* current state, then changes */});
  polling.refresh(); // check now and restart the wait

  reported.dispose();
  polling.dispose();
}
```

### WebSocket

```dart
Future<void> chat() async {
  final socket = DartWebSocketProvider(
    headersProvider: () async => {'Authorization': 'Bearer token'},
    heartbeatInterval: const Duration(seconds: 30), // Duration.zero = off
  );
  socket.messages.listen((message) {
    if (message is WebSocketTextMessage) print(message.text);
  });
  await socket.connect('wss://example.com/live'); // throws if it fails
  await socket.sendText('hello');
  await socket.disconnect(); // streams stay open until dispose()
  socket.dispose();
}
```

### Push notifications

`AdapterPushProvider` handles permission, token, payload parsing and tap
routing. Delivery comes from your app through `PushPlatformAdapter`.

```dart
Future<void> wirePush(PushPlatformAdapter adapter) async {
  final push = AdapterPushProvider(
    adapter: adapter,
    storage: SecureStorageProvider(), // pass your adapter to persist the token
  );
  push.addTokenListener((token) {/* send to your backend */});
  push.addTapListener((payload) {
    final route = payload.route; // data.route, deeplink or url
    if (route != null) {/* navigate */}
  });
  await push.requestPermission();
}
```

### Device and remote config

```dart
Future<void> deviceAndConfig(StorageProvider storage) async {
  final device = IoDeviceProvider(storage, appVersion: '1.4.0');
  print(await device.deviceId);
  print(device.isSimulator); // true on the iOS simulator and Android emulator

  final config = NetworkRemoteConfigProvider(
    client: HttpNetworkClient(),
    configUrl: 'https://example.com/config.json',
    defaults: const {'limit': 10},
  );
  await config.fetch();
  print(config.getInt('limit'));
}
```

### Testing

```dart
import 'package:syzygy_services_flutter/testing.dart';

Future<void> doubles() async {
  final push = InMemoryPushProvider(token: 'test-token');
  await push.requestPermission();
  push.handleNotification({'title': 'Test', 'body': 'body'});
}
```

See [Redaction](#redaction) for what the doubles hide.
`ConsoleAnalyticsProvider` prints nothing in release builds.

## Platform Notes

- Pure Dart: the built-in HTTP transport, WebSocket, file and device services use `dart:io`, so they do not run on the web
- On the web give `urlConnectivityCheck` and `HttpNetworkClient` your own `HttpTransport`. Browser clients follow redirects themselves, so this package cannot drop headers there

### APNs (iOS)

Enable the **Push Notifications** capability in Xcode, then bridge APNs with a
method channel.

```dart
class ApnsPushAdapter implements PushPlatformAdapter {
  static const channel = MethodChannel('app/push');

  @override
  Future<bool> requestPermission() async =>
      await channel.invokeMethod<bool>('requestPermission') ?? false;

  @override
  Future<String?> getToken() => channel.invokeMethod<String>('getToken');

  @override
  Future<void> unregister() => channel.invokeMethod<void>('unregister');
}

void listenForApns(PushProvider push) {
  ApnsPushAdapter.channel.setMethodCallHandler((call) async {
    if (call.method == 'tap') push.handleNotificationTap(call.arguments);
    if (call.method == 'received') push.handleNotification(call.arguments);
  });
}
```

On the Swift side, implement the three methods on the same channel:

- `requestPermission`: `UNUserNotificationCenter.current().requestAuthorization`,
  then `UIApplication.shared.registerForRemoteNotifications()`.
- `getToken`: answer from
  `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`, as a hex
  string. It arrives asynchronously, so hold the `FlutterResult` until then.
- `unregister`: `UIApplication.shared.unregisterForRemoteNotifications()`.

Set `UNUserNotificationCenter.current().delegate` and invoke `tap` with
`userInfo` from `userNotificationCenter(_:didReceive:withCompletionHandler:)`,
and `received` from `userNotificationCenter(_:willPresent:withCompletionHandler:)`.

### FCM (Android and iOS)

Add `firebase_core` and `firebase_messaging` to your app and follow the
FlutterFire setup. This package has no Firebase dependency. On Android 13+ your
app declares `POST_NOTIFICATIONS`.

```dart
class FcmPushAdapter implements PushPlatformAdapter {
  final _messaging = FirebaseMessaging.instance;

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() => _messaging.getToken();

  @override
  Future<void> unregister() => _messaging.deleteToken();
}

Future<void> wireFcm(PushProvider push) async {
  Map<String, Object?> raw(RemoteMessage m) => {
        'notification': {
          'title': m.notification?.title,
          'body': m.notification?.body,
        },
        'data': m.data,
      };
  FirebaseMessaging.instance.onTokenRefresh.listen(push.registerToken);
  FirebaseMessaging.onMessage.listen((m) => push.handleNotification(raw(m)));
  FirebaseMessaging.onMessageOpenedApp
      .listen((m) => push.handleNotificationTap(raw(m)));
  final initial = await FirebaseMessaging.instance.getInitialMessage();
  if (initial != null) push.handleNotificationTap(raw(initial));
}
```

## Contributing

Contributions are welcome. Please follow the [Syzygy engineering standards](https://github.com/Syzygy-Hub/.github/tree/main/engineering/standards) when submitting pull requests.

## Releases

Releases follow a tag-based flow:

1. Create a `release/X.X.X` branch
2. Bump the version in `syzygy.yml`, `pubspec.yaml` and the README badge and install line, and update `CHANGELOG.md`
3. Open a PR to `main` and wait for CI to pass
4. Merge the PR
5. Push the tag: `git tag X.X.X` and `git push origin X.X.X`
6. CI validates the tag, publishes to pub.dev and creates the GitHub Release.

See the [Syzygy Release Standard](https://github.com/Syzygy-Hub/.github/blob/main/engineering/standards/release-standard.md).

## License

MIT, [Ayush Kumar Sethi](https://github.com/aks5686). See [LICENSE](LICENSE).
