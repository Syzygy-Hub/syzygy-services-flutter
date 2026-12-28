[![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?style=flat&logo=flutter&logoColor=white)](https://flutter.dev) [![Dart](https://img.shields.io/badge/Dart-%3E%3D3.0-0175C2?style=flat&logo=dart&logoColor=white)](https://dart.dev) [![CI](https://img.shields.io/github/actions/workflow/status/Syzygy-Hub/syzygy-services-flutter/ci.yml?label=ci&style=flat)](https://github.com/Syzygy-Hub/syzygy-services-flutter/actions/workflows/ci.yml) [![Version](https://img.shields.io/badge/version-3.5.7-D85A30?style=flat)](https://github.com/Syzygy-Hub/syzygy-services-flutter/releases) [![License](https://img.shields.io/badge/License-MIT-green?style=flat)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-dark-1200.png">
  <img src="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-light-1200.png" alt="Syzygy" width="600">
</picture>

# syzygy-services-flutter

Concrete I/O service implementations for the Syzygy Flutter ecosystem — networking, persistence, auth, file management, push notifications, device services, remote config, analytics, crash reporting, and WebSocket.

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

Everything that reads the time accepts a Foundation `timeProvider`; the system
clock is the default.

## Online/offline

This package has no native detector. Report states from your own, or poll.

```dart
void connectivity() {
  // Your detector (for example connectivity_plus) calls report.
  final reported = ReportedConnectivityProvider()
    ..report(ConnectivityState.connected);

  // Or ask a URL of yours every 30 s (at least 1 s). Any HTTP status is online.
  final polling = PollingConnectivityProvider(
    urlConnectivityCheck('https://api.example.com/health'),
  );
  polling.stateStream.listen((state) {/* current state, then changes */});
  polling.refresh(); // check now

  reported.dispose();
  polling.dispose();
}
```

On the web give `urlConnectivityCheck` your own `HttpTransport`.

## Installation

```yaml
dependencies:
  syzygy_services_flutter: ^3.5.7
```

## Requirements

- Dart SDK `>=3.0.0`
- A pure Dart package. The built-in HTTP transport, WebSocket, file and device
  services use `dart:io`, so they do not run on the web.

## Dependencies

- [`syzygy_foundation_flutter`](https://pub.dev/packages/syzygy_foundation_flutter) `^3.5.0`

## Usage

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

### HTTP rules

- `maxRetries` (default 3, so up to 4 attempts) applies to GET, HEAD, PUT,
  DELETE and requests with an `Idempotency-Key` header, on transport errors,
  timeouts and statuses 408, 429, 500, 502, 503 and 504.
- A numeric `Retry-After` replaces the backoff, capped at 8 s.
- `NetworkRequest.timeoutSeconds` covers each attempt, including the body.
- Token refresh is never redirected; a 3xx keeps the token and throws.
- Redirects lose `Authorization`, `Cookie` and other credential headers when the
  origin changes.

## Secure storage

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

## Biometrics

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

**Limits.** Biometrics here are a yes/no check inside the app. They do not
encrypt or bind the stored token, and a rooted, jailbroken or modified app can
bypass them, so your server must verify anything sensitive. Which biometrics
count is decided by your adapter.

## Certificate pinning and your own HTTP client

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
runs on. Browser clients follow redirects themselves.

## WebSocket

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

## Push Notifications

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

## Device and remote config

```dart
Future<void> deviceAndConfig(StorageProvider storage) async {
  final device = IoDeviceProvider(storage, appVersion: '1.4.0');
  print(await device.deviceId);

  final config = NetworkRemoteConfigProvider(
    client: HttpNetworkClient(),
    configUrl: 'https://example.com/config.json',
    defaults: const {'limit': 10},
  );
  await config.fetch();
  print(config.getInt('limit'));
}
```

## Testing

```dart
import 'package:syzygy_services_flutter/testing.dart';

Future<void> doubles() async {
  final push = InMemoryPushProvider(token: 'test-token');
  await push.requestPermission();
  push.handleNotification({'title': 'Test', 'body': 'body'});
}
```

Sensitive keys (tokens, passwords, cookies, e-mail, user IDs and the like) are
printed as `<redacted>`. `ConsoleAnalyticsProvider` prints nothing in release
builds.

## Ecosystem

`syzygy-services-flutter` is the I/O layer of the Syzygy Flutter ecosystem. It depends only on `syzygy_foundation_flutter` from pub.dev and never on syzygy-core. Each module exposes an abstract class (protocol) alongside a concrete implementation, making it easy to swap implementations in tests or production.

| Repository | Layer | Description |
|------------|-------|-------------|
| [syzygy-foundation-flutter](https://github.com/Syzygy-Hub/syzygy-foundation-flutter) | Foundation | Primitives, extensions, and base utilities |
| **syzygy-services-flutter** | **Services** | **Concrete I/O service implementations** |
| [syzygy-core-flutter](https://github.com/Syzygy-Hub/syzygy-core-flutter) | Core | Business logic and domain layer |

## License

MIT. Copyright (c) 2026 [Ayush Kumar Sethi](https://github.com/aks5686). See [LICENSE](LICENSE).
