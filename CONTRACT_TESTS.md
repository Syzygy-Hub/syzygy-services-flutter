# Syzygy Services — Contract Tests Reference

Behaviour this repository tests, by test file. Only tests that exist are listed.
The shared cross-platform cases are in the Hub's
`engineering/conformance/services.json`; their IDs are noted here.

## Auth — `test/auth/`
- `refresh-form`, plus JSON encoding, `client_id` and extra parameters
- `refresh-keeps-token`, rotated refresh token, numeric and string `expires_in`
- `refresh-401` (400 and 401); `refresh-503`, `refresh-offline`, 403, 408, 429,
  non-2xx and unreadable bodies keep the token
- `refresh-single-flight`, `refresh-signout`, `authenticate` during a refresh
- Refresh not configured changes nothing
- A 3xx from refresh is not followed and keeps the token
- Restore, the 3.0.0 stored shape, calls made before restore, write order,
  failed writes
- `jwt-base64url`, biometric adapter

## Networking — `test/networking/`
- `retry-get`, `retry-post`, `retry-post-key`, `retry-zero`, `retry-501`,
  `http-422`, retried statuses, backoff bounds, `Retry-After`
- Dispose and cancellation
- `authz-allowed`, `authz-other`, `authz-http`, `authz-wildcard`,
  `authz-suffix`, `authz-401`, expired and changed tokens, redirects
- Local server: request format, redirects, timeouts, dropped body, app
  `HttpClient` left open, refresh request
- Log redaction

## WebSocket — `test/websocket/` (local server)
- Text and binary, failed and timed-out handshake, send while disconnected
- `ws-disconnect`, reconnect and its limit, concurrent and replaced `connect()`,
  handshake headers, dispose
- In-memory double

## Persistence — `test/persistence/`
- Typed round trip, decode failure, `clear()` scope, missing adapter, adapter
  failures

## Push — `test/pushnotifications/`
- `push-apns`, `push-fcm`, `push-cold-tap`, flat and malformed payloads,
  permission, token and its persistence, listeners

## Remote config — `test/remoteconfig/`
- `config-types`, cache TTL, failed and non-object fetch, removed and null keys

## Analytics, crash reporting — `test/analytics/`, `test/crashreporting/`
- `redact-keys` behaviour (nested properties, console output), session IDs,
  breadcrumb buffer

## Device and files — `test/deviceservices/`, `test/filemanagement/`
- Stable device ID, app version, file operations
