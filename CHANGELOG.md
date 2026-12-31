# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [3.5.7] - 2026-12-31

### Changed
- Requires Foundation 3.5.7.
- Minimum Dart raised to 3.9.

### Added
- `ReportedConnectivityProvider`, `PollingConnectivityProvider` and `urlConnectivityCheck`
- A Foundation `timeProvider` wherever the time is read: token expiry, remote config age, breadcrumbs, screen views and elapsed time in network logs
- More keys are redacted (and dropped as headers on cross-origin redirects), for example `pin`, `otp`, `private_key` and `cvv`; `key` and `sig` in URL queries

### Fixed
- `refresh()` refuses an endpoint that is not `https`, `localhost` included; the token is kept
- `IoDeviceProvider.isSimulator` is true on the iOS simulator and the Android emulator
- `refresh()` returns after the new token is written, and a rejection after the old one is removed
- A failed token write is logged without the error's text
- Redacting long text takes linear time, and gives the same output as the other platforms: `;` also starts a query name, and an empty `#` is kept
- Error messages given to the logger, and event names, are redacted too
- A `refresh()` made after a new sign-in does not join a refresh started for the old token
- Logged text that starts with a URL is first redacted as one URL, so a hidden value with spaces or quotes no longer shows its rest; so is a message after a type name in error text and stack traces
- An existing `<redacted>` in a URL inside text is left as it is
- `InMemoryAnalyticsProvider` stores redacted event names, properties and screen names; `InMemoryCrashReporter` and `ConsoleCrashReporter` store redacted crash data, metadata and breadcrumbs

### Documentation
- What the biometric check does not protect

## [3.5.0] - 2026-12-25

### Added
- `AuthenticatedNetworkClient`: bearer token for allowed https hosts, one refresh and resend on 401
- `TokenRefreshConfig`; single-flight `refresh()`; `restore()` and `flush()` on `TokenAuthProvider`
- `SecureStoreAdapter` and `SecureStorageProvider`
- `BiometricAuthenticator`
- The push device token is persisted when a `StorageProvider` is given
- `HttpTransport` / `IoHttpTransport` to use any HTTP client
- `AdapterPushProvider` and `PushPlatformAdapter`: payload parsing, tap routing, no Firebase
- WebSocket handshake headers, heartbeat and connection state stream
- `package:syzygy_services_flutter/testing.dart`

### Changed
- **Breaking:** depends on Foundation 3.5.0 (async storage, `AnalyticsValue`, its WebSocket contract)
- **Breaking:** token refresh is an OAuth `refresh_token` grant
- **Breaking:** every non-2xx response throws `HttpNetworkError`
- **Breaking:** `maxRetries` counts retries; POST and PATCH are not repeated without an `Idempotency-Key`
- **Breaking:** test doubles moved to `testing.dart`
- **Breaking:** `DeviceProvider.deviceId` is a `Future`; `appVersion` is the app's
- **Breaking:** push API redesigned
- `dispose()` no longer closes an `HttpClient` you passed in
- Remote config holds exactly the defaults plus the latest response after a fetch
- Token refresh never follows a redirect
- One redaction list for logged headers, URLs, analytics, crash reports and breadcrumbs

### Fixed
- The refresh token and expiry were lost on refresh
- Going offline during a refresh signed the user out
- A sign-out during a refresh could be undone
- A response body that stalled could outlive the timeout
- WebSocket races between `connect()`, `disconnect()` and reconnection
- `getDouble` returns whole numbers; `getInt` accepts whole numbers only

### Migration from 3.0.0

1. Auth: `TokenAuthProvider(storage, networkClient: c, refreshEndpoint: url)` is now
   `TokenAuthProvider(storage: storage, refreshClient: c, refreshConfig: TokenRefreshConfig(endpoint: url))`.
   - Your endpoint must accept `grant_type=refresh_token` (form, or `encoding: TokenRequestEncoding.json`)
     and answer with `access_token`, optionally `refresh_token` and `expires_in`.
   - Without a config, `refresh()` throws `TokenRefreshNotConfiguredError` instead of returning the old token.
   - `NetworkUnavailableAuthError` is removed: see `TokenRefreshNotConfiguredError` and `FoundationAuthError`.
   - Only HTTP 400 and 401 sign the user out.
2. Storage: the default is `SecureStorageProvider`; pass `SecureStorageProvider(adapter: ...)` to persist.
   The keys `auth.accessToken` and `auth.refreshToken` are unchanged (`auth.expiresAt` is new), so a token
   saved by your own 3.0.0 provider is read if your adapter can see the same entries.
   `setSecure`, `getSecure` and `removeSecure` are removed.
3. Test doubles (`InMemory...`, `Console...`, `RecordingBackoffClock`): also import
   `package:syzygy_services_flutter/testing.dart`.
4. HTTP: replace `if (response.isClientError)` checks with `on HttpNetworkError catch (e)`.
   The code for a 5xx is now `server_error_<status>`, not `server_error`. `maxRetries: 1` used to mean one
   attempt; use `0`. `close()` is now `dispose()`.
5. WebSocket: `sendBytes` is now `sendBinary`; `binaryMessages` is removed, so filter `messages` for
   `WebSocketBinaryMessage`; `WebSocketProvider` and `WebSocketConnectionState` come from Foundation;
   streams close on `dispose()`, not `disconnect()`; a failed `connect()` throws instead of retrying.
6. Push: `unregisterToken()` is `unregister()`; `onNotification` is `addReceivedListener`;
   `handleNotification` takes the raw map; `title` and `body` are nullable, `data` is
   `Map<String, String>`; the `NotificationPayload.alert/deepLink/silent/badge` factories are removed.
7. Device: `await device.deviceId`, and pass `appVersion:` to `IoDeviceProvider`.
8. Remote config: `NetworkRemoteConfigProvider` accepts any `NetworkClientProtocol`.

---

## [3.0.0] - 2026-10-06

### Changed
- CI migrated from inline workflow to Syzygy-Hub reusable workflow (`flutter-ci.yml`)
- Foundation dependency constraint updated to `>=3.0.0`

### Fixed
- Biometric TODO comments re-tagged to `TODO(Foundation-future)`
- `IoDeviceProvider` DI violation fixed — now takes abstract `StorageProvider`
- `appVersion` now returns dynamic package version
- Fake HTTP client boilerplate extracted to `test/helpers/fake_http_client.dart`

---

## [1.2.0] - 2026-09-19

### Fixed
- `WebSocketProvider`: `_scheduleReconnect()` guards `_disposed` flag before and after delay — no reconnect after disposal
- `WebSocketProvider`: `StreamSubscription` stored and cancelled on disconnect/dispose — no more leaked subscriptions
- Header redaction is now case-insensitive and covers `authorization`, `cookie`, `x-api-key`, `proxy-authorization`

### Changed
- `TokenAuthProvider` depends only on Foundation `StorageProvider` abstract type — concrete dependencies removed
- `TokenAuthProvider` secure storage injection documented — caller must inject a secure-backed implementation
- `RemoteConfigProvider`: logs warn on fetch failure, info on recovery
- `flutter_lints` updated to ^6.0.0
- `verbose()` dispatches as `debug` until Foundation adds `LogLevel.verbose` — documented in CHANGELOG
- Canonical backoff policy: 500ms base, 2.0× multiplier, full jitter, 8 000ms cap, max 3 retries
- Foundation dependency updated to ^1.2.0

## [1.1.0] - 2026-09-13

### Added

- **DeviceServices** — `IoDeviceProvider.deviceId` now persists via `StorageProvider` under key `syzygy.device.uuid`; UUID is never regenerated once stored
- **Persistence** — `InMemoryStorageProvider.get<T>()` and `getSecure<T>()` now throw `StateError` with a descriptive message (key name, stored type, requested type) on type mismatch instead of silently returning null
- **NetworkClient** — `HttpNetworkClient` accepts an optional `LoggerProtocol? logger` parameter; logs request (method, URL, safe headers, body size), response (status, elapsed ms, body size), and errors; null logger incurs zero overhead
- **Analytics** — `InMemoryAnalyticsProvider` and `ConsoleAnalyticsProvider` inject `session_id` into every tracked event's properties; `reset()` generates a fresh session UUID
- **CrashReporting** — `CrashReporter` abstract class gains `leaveBreadcrumb(String, {Map<String,String>?})` and `clearBreadcrumbs()`; new `InMemoryCrashReporter` stores the last 20 breadcrumbs in a circular buffer and includes a snapshot in each crash report; `Breadcrumb` value type added
- Networking retry integration tests with mock HttpClient call counting
- Auth real token-refresh flow wired to NetworkClient with auto-refresh on expired JWT
- RemoteConfig cache TTL support (cacheTtlSeconds, default 3600)
- WebSocket binary send integration tests (Uint8List send/receive, mixed text+binary)
- PushNotifications FCM/APNs integration documentation and NotificationPayload factory helpers
- Contract compliance tests verifying all service implementations satisfy Foundation contracts
- `WebSocketProvider.binaryMessages` — `Stream<Uint8List>` aligned with Android's `binaryMessages: Flow<ByteArray>`; `InMemoryWebSocketProvider` and `DartWebSocketProvider` both implement the new typed binary stream
- `BackoffClock` typedef and injectable `backoffClock` parameter on `HttpNetworkClient`; enables deterministic backoff tests without real wall-clock delays, mirroring the Android clock-injection pattern
- PushNotifications section in README covering FCM/APNs integration, factory helpers, and test usage

### Changed

- RetryDelay typedef renamed to BackoffClock; RecordingBackoffClock made public for cross-platform naming consistency

### Fixed

- `dispose()` added to `HttpNetworkClient`, `DartWebSocketProvider`, `InMemoryWebSocketProvider`
- README install snippet version corrected to 1.1.0
- README version badge corrected to 1.1.0
- README banner updated to match cross-repo standard
- README modules table class names updated to v1.1.0 implementations

## [1.0.0] - 2026-09-12

### Added

- NetworkClient abstract class and Dio-backed HTTP client stub
- StorageProvider abstract class and SharedPreferences-backed key-value persistence stub
- AuthProvider abstract class and JWT token storage and refresh stub
- FileProvider abstract class and dart:io File-backed file I/O
- PushProvider abstract class and FCM token registration stub
- DeviceProvider abstract class and Platform/device info stub
- RemoteConfigProvider abstract class and in-memory remote config store
- AnalyticsProvider abstract class and console analytics event logging stub
- CrashReporter abstract class and console crash logging stub
- WebSocketProvider abstract class and dart:io WebSocket stub

[Unreleased]: https://github.com/Syzygy-Hub/syzygy-services-flutter/compare/3.5.7...HEAD
[3.5.7]: https://github.com/Syzygy-Hub/syzygy-services-flutter/compare/3.5.0...3.5.7
[3.5.0]: https://github.com/Syzygy-Hub/syzygy-services-flutter/compare/3.0.0...3.5.0
[3.0.0]: https://github.com/Syzygy-Hub/syzygy-services-flutter/compare/1.2.0...3.0.0
[1.2.0]: https://github.com/Syzygy-Hub/syzygy-services-flutter/compare/1.1.0...1.2.0
[1.1.0]: https://github.com/Syzygy-Hub/syzygy-services-flutter/compare/1.0.0...1.1.0
[1.0.0]: https://github.com/Syzygy-Hub/syzygy-services-flutter/releases/tag/1.0.0
