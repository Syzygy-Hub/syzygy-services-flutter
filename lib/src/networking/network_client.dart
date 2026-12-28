import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/redaction_policy.dart';
import 'http_transport.dart';

// ---------------------------------------------------------------------------
// Canonical backoff policy (all 4 platforms must match).
// delay = random(0, min(cap, base * multiplier^attempt))
// ---------------------------------------------------------------------------

/// Base delay in milliseconds for exponential backoff.
const int kBackoffBaseMs = 500;

/// Multiplier applied per retry attempt.
const double kBackoffMultiplier = 2.0;

/// Maximum delay cap in milliseconds; also caps `Retry-After`.
const int kBackoffCapMs = 8000;

/// Default number of retries (so up to 4 attempts).
const int kMaxRetryAttempts = 3;

const _retryStatuses = {408, 429, 500, 502, 503, 504};
const _redirectStatuses = {301, 302, 303, 307, 308};
const _maxRedirects = 5;
const _idempotentMethods = {
  NetworkMethod.get,
  NetworkMethod.head,
  NetworkMethod.put,
  NetworkMethod.delete,
};

/// Computes a jittered backoff delay for [attempt] (0-based).
Duration backoffDelay(int attempt) {
  final cap = kBackoffCapMs.toDouble();
  final ceiling = min(cap, kBackoffBaseMs * pow(kBackoffMultiplier, attempt));
  final ms = (Random().nextDouble() * ceiling).round();
  return Duration(milliseconds: ms);
}

/// Error raised when an HTTP operation fails.
///
/// For a non-2xx response, [statusCode], [headers] and [body] are set and
/// [message] is `HTTP <status>`. For transport failures [statusCode] is `null`.
class HttpNetworkError implements SyzygyError {
  @override
  final SyzygyErrorCode code;

  @override
  final String message;

  @override
  final SyzygyErrorSeverity severity;

  @override
  final Object? underlyingError;

  /// The HTTP status, or `null` when no response was received.
  final int? statusCode;

  /// The response headers.
  final Map<String, String> headers;

  /// The response body.
  final Uint8List? body;

  /// Creates a [HttpNetworkError] with the given fields.
  const HttpNetworkError({
    required this.code,
    required this.message,
    this.severity = SyzygyErrorSeverity.error,
    this.underlyingError,
    this.statusCode,
    this.headers = const {},
    this.body,
  });

  /// The error for a non-2xx [response].
  factory HttpNetworkError.fromResponse(NetworkResponse response) =>
      HttpNetworkError(
        code: codeForStatus(response.statusCode),
        message: 'HTTP ${response.statusCode}',
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.data,
      );

  /// The error code used for the non-2xx [status].
  static SyzygyErrorCode codeForStatus(int status) => switch (status) {
        401 => SyzygyErrorCode.unauthenticated,
        403 => SyzygyErrorCode.forbidden,
        404 => SyzygyErrorCode.notFound,
        >= 400 && < 500 => SyzygyErrorCode('client_error_$status'),
        >= 500 && < 600 => SyzygyErrorCode('server_error_$status'),
        >= 300 && < 400 => SyzygyErrorCode('redirect_$status'),
        _ => SyzygyErrorCode.unknown,
      };

  @override
  String toString() => 'HttpNetworkError(${code.rawValue}): $message';
}

/// Abstract interceptor for modifying requests before they are sent.
abstract class RequestInterceptor {
  /// Called before [request] is dispatched. Return the (possibly modified)
  /// request to continue or throw to abort.
  Future<NetworkRequest> intercept(NetworkRequest request);
}

/// Signature for the injectable delay used between retry attempts.
///
/// Defaults to [Future.delayed] in production.  Inject a custom
/// implementation in tests to record requested [Duration]s without incurring
/// real wall-clock time — matching the clock-injection pattern used in the
/// Android `OkHttpNetworkClient`.
///
/// ```dart
/// // Record delays without waiting:
/// final recorded = <Duration>[];
/// final client = HttpNetworkClient(
///   backoffClock: (d) async => recorded.add(d),
/// );
/// ```
typedef BackoffClock = Future<void> Function(Duration duration);

/// A request whose redirect is never followed, used for token refresh so that
/// the refresh token is not sent anywhere else. Internal to this package.
class NoRedirectRequest extends NetworkRequest {
  /// Creates a [NoRedirectRequest].
  const NoRedirectRequest({
    required super.url,
    required super.method,
    super.headers,
    super.body,
    super.timeoutSeconds,
  });
}

/// Concrete HTTP client implementing [NetworkClientProtocol].
///
/// - Every non-2xx final response throws [HttpNetworkError].
/// - [maxRetries] retries (3 by default, so up to 4 attempts) on transport
///   errors, timeouts and statuses 408, 429, 500, 502, 503 and 504, only for
///   GET, HEAD, PUT, DELETE or requests with an `Idempotency-Key` header.
/// - [NetworkRequest.timeoutSeconds] covers each attempt, including the body.
/// - Redirects are followed for GET and HEAD (and 303 after POST); credentials
///   are removed when the origin changes.
class HttpNetworkClient implements NetworkClientProtocol {
  final HttpTransport _transport;

  /// Timeout used by the convenience methods ([get], [post], ...).
  final Duration timeout;

  /// Retries after the first attempt. `0` means exactly one attempt.
  final int maxRetries;

  /// Applied in order to every request before it is sent.
  final List<RequestInterceptor> interceptors;

  /// Delay function inserted between retry attempts.
  final BackoffClock backoffClock;

  /// Optional logger. Sensitive headers and URL parts are redacted and bodies
  /// are never logged.
  final LoggerProtocol? logger;

  /// Times the requests in the logs; a [Stopwatch] is used without one.
  final TimeProvider? timeProvider;

  final _disposedSignal = Completer<void>();
  final _inFlight = <void Function()>{};

  /// Creates an [HttpNetworkClient].
  ///
  /// Pass your own `dart:io` [client] (for example one with certificate
  /// pinning) or a [transport] for any other HTTP library. Neither is closed by
  /// [dispose].
  HttpNetworkClient({
    HttpClient? client,
    HttpTransport? transport,
    this.timeout = const Duration(seconds: 30),
    this.maxRetries = kMaxRetryAttempts,
    List<RequestInterceptor>? interceptors,
    BackoffClock? backoffClock,
    this.logger,
    this.timeProvider,
  })  : assert(client == null || transport == null,
            'Pass either client or transport, not both.'),
        _transport = transport ??
            IoHttpTransport(client: client, connectionTimeout: timeout),
        _ownsTransport = transport == null,
        interceptors = interceptors ?? [],
        backoffClock = backoffClock ?? Future<void>.delayed;

  final bool _ownsTransport;

  bool get _disposed => _disposedSignal.isCompleted;

  static HttpNetworkError _cancelled() => const HttpNetworkError(
        code: SyzygyErrorCode.cancelled,
        message: 'Request cancelled: the client was disposed',
        severity: SyzygyErrorSeverity.info,
      );

  @override
  Future<NetworkResponse> execute(NetworkRequest request) async {
    if (_disposed) throw _cancelled();
    var req = request;
    for (final i in interceptors) {
      req = await i.intercept(req);
    }
    req = _protectCredentials(request, req);
    // Decided by the original request: an interceptor may have copied it.
    final follow = request is! NoRedirectRequest;

    final retries = _isRetryable(req) ? max(0, maxRetries) : 0;
    for (var attempt = 0;; attempt++) {
      if (_disposed) throw _cancelled();
      Duration? retryAfter;
      try {
        final response = await _attempt(req, follow);
        if (response.isSuccess) return response;
        final error = HttpNetworkError.fromResponse(response);
        if (attempt >= retries ||
            !_retryStatuses.contains(response.statusCode)) {
          throw error;
        }
        retryAfter = _retryAfter(response.headers);
      } on HttpNetworkError catch (e) {
        final transient = e.statusCode == null &&
            (e.code == SyzygyErrorCode.timeout ||
                e.code == SyzygyErrorCode.networkUnavailable);
        if (!transient || attempt >= retries) rethrow;
      }
      await Future.any([
        backoffClock(retryAfter ?? backoffDelay(attempt)),
        _disposedSignal.future,
      ]);
    }
  }

  static bool _isRetryable(NetworkRequest request) =>
      _idempotentMethods.contains(request.method) ||
      request.headers.keys.any((k) => k.toLowerCase() == 'idempotency-key');

  static Duration? _retryAfter(Map<String, String> headers) {
    final value = _header(headers, 'retry-after');
    final seconds = value == null ? null : double.tryParse(value.trim());
    if (seconds == null || seconds.isNaN || seconds < 0) return null;
    return Duration(
        milliseconds: min(seconds * 1000, kBackoffCapMs.toDouble()).round());
  }

  static String? _header(Map<String, String> headers, String name) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == name) return e.value;
    }
    return null;
  }

  static bool _sameOrigin(Uri a, Uri b) =>
      a.scheme == b.scheme && a.host == b.host && a.port == b.port;

  static Map<String, String> _withoutCredentials(Map<String, String> headers) =>
      {
        for (final e in headers.entries)
          if (!isSensitiveKey(e.key)) e.key: e.value,
      };

  /// Drops the caller's credentials if an interceptor moved the request to
  /// another origin without replacing them.
  static NetworkRequest _protectCredentials(
      NetworkRequest before, NetworkRequest after) {
    if (before.url == after.url) return after;
    final from = Uri.tryParse(before.url);
    final to = Uri.tryParse(after.url);
    if (from != null && to != null && _sameOrigin(from, to)) return after;
    return _copy(after, headers: {
      for (final e in after.headers.entries)
        if (!isSensitiveKey(e.key) || before.headers[e.key] != e.value)
          e.key: e.value,
    });
  }

  static NetworkRequest _copy(
    NetworkRequest request, {
    String? url,
    Map<String, String>? headers,
  }) =>
      NetworkRequest(
        url: url ?? request.url,
        method: request.method,
        headers: headers ?? request.headers,
        body: request.body,
        timeoutSeconds: request.timeoutSeconds,
      );

  /// One attempt, bounded by the request timeout and by [dispose].
  Future<NetworkResponse> _attempt(NetworkRequest request, bool follow) async {
    final abort = Completer<void>();
    final stopped = Completer<NetworkResponse>();
    void stop(HttpNetworkError error) {
      if (stopped.isCompleted) return;
      stopped.completeError(error);
      abort.complete();
    }

    final seconds = request.timeoutSeconds;
    final limit = seconds.isFinite && seconds > 0
        ? Duration(microseconds: (seconds * 1000000).round())
        : timeout;
    final timer = Timer(
      limit,
      () => stop(const HttpNetworkError(
        code: SyzygyErrorCode.timeout,
        message: 'Request timed out',
      )),
    );
    void cancel() => stop(_cancelled());
    _inFlight.add(cancel);

    final method = request.method.value;
    final url = redactUrl(request.url);
    logger?.info('NetworkClient → $method $url', metadata: {
      'headers': redactMap(request.headers).toString(),
      'body_size': '${request.body?.length ?? 0}',
    });
    final elapsed = _startTiming();
    try {
      final response = await Future.any(
          [_exchange(request, abort.future, follow), stopped.future]);
      final metadata = {
        'status': '${response.statusCode}',
        'elapsed_ms': '${elapsed()}',
        'body_size': '${response.data.length}',
      };
      if (response.isSuccess) {
        logger?.info('NetworkClient ← ${response.statusCode} $url',
            metadata: metadata);
      } else {
        logger?.error('NetworkClient ← ERROR $url',
            error: redactError(HttpNetworkError.fromResponse(response)),
            metadata: metadata);
      }
      return response;
    } on SyzygyError catch (e) {
      logger?.error('NetworkClient ← FAILED $url', error: redactError(e));
      rethrow;
    } finally {
      timer.cancel();
      _inFlight.remove(cancel);
    }
  }

  /// Returns a function giving the milliseconds since this call.
  int Function() _startTiming() {
    final clock = timeProvider;
    if (clock == null) {
      final stopwatch = Stopwatch()..start();
      return () => stopwatch.elapsedMilliseconds;
    }
    final start = clock.now();
    return () => clock.since(start).inMilliseconds;
  }

  /// Sends [request] and follows the redirects that are safe to follow.
  Future<NetworkResponse> _exchange(
      NetworkRequest request, Future<void> abort, bool follow) async {
    var current = request;
    for (var hop = 0;; hop++) {
      final NetworkResponse response;
      try {
        response = await _transport.send(current, abort);
      } on SyzygyError {
        rethrow; // Includes cancellation, which is never converted or retried.
      } on FormatException catch (e) {
        throw HttpNetworkError(
          code: SyzygyErrorCode.unknown,
          message: 'Invalid request',
          underlyingError: e,
        );
      } on Exception catch (e) {
        throw HttpNetworkError(
          code: SyzygyErrorCode.networkUnavailable,
          message: 'Network unavailable',
          underlyingError: e,
        );
      }
      final next =
          follow && hop < _maxRedirects ? _redirect(current, response) : null;
      if (next == null) return response;
      current = next;
    }
  }

  static NetworkRequest? _redirect(
      NetworkRequest request, NetworkResponse response) {
    final status = response.statusCode;
    if (!_redirectStatuses.contains(status)) return null;
    final safeMethod = request.method == NetworkMethod.get ||
        request.method == NetworkMethod.head;
    final seeOther = status == 303 && request.method == NetworkMethod.post;
    if (!safeMethod && !seeOther) return null;

    final location = _header(response.headers, 'location');
    final from = Uri.tryParse(request.url);
    final target = location == null ? null : Uri.tryParse(location);
    if (from == null || target == null) return null;
    final to = from.resolveUri(target);
    if (to.scheme != 'http' && to.scheme != 'https') return null;

    var headers = _sameOrigin(from, to)
        ? request.headers
        : _withoutCredentials(request.headers);
    if (seeOther) {
      headers = {
        for (final e in headers.entries)
          if (!e.key.toLowerCase().startsWith('content-')) e.key: e.value,
      };
    }
    return NetworkRequest(
      url: to.toString(),
      method: seeOther ? NetworkMethod.get : request.method,
      headers: headers,
      body: seeOther ? null : request.body,
      timeoutSeconds: request.timeoutSeconds,
    );
  }

  Future<NetworkResponse> _send(
    NetworkMethod method,
    String url,
    Map<String, String>? headers, [
    Object? body,
  ]) {
    final encoded =
        body != null ? Uint8List.fromList(utf8.encode(jsonEncode(body))) : null;
    return execute(NetworkRequest(
      url: url,
      method: method,
      headers: {
        if (encoded != null) 'Content-Type': 'application/json',
        ...?headers,
      },
      body: encoded,
      timeoutSeconds: timeout.inMicroseconds / 1000000,
    ));
  }

  /// Convenience: perform a GET request.
  Future<NetworkResponse> get(String url, {Map<String, String>? headers}) =>
      _send(NetworkMethod.get, url, headers);

  /// Convenience: perform a POST request with an optional JSON [body].
  Future<NetworkResponse> post(String url,
          {Object? body, Map<String, String>? headers}) =>
      _send(NetworkMethod.post, url, headers, body);

  /// Convenience: perform a PUT request.
  Future<NetworkResponse> put(String url,
          {Object? body, Map<String, String>? headers}) =>
      _send(NetworkMethod.put, url, headers, body);

  /// Convenience: perform a DELETE request.
  Future<NetworkResponse> delete(String url, {Map<String, String>? headers}) =>
      _send(NetworkMethod.delete, url, headers);

  /// Convenience: perform a PATCH request.
  Future<NetworkResponse> patch(String url,
          {Object? body, Map<String, String>? headers}) =>
      _send(NetworkMethod.patch, url, headers, body);

  /// Cancels in-flight requests and releases what this client created.
  ///
  /// A `client` or `transport` you passed in is left open. Later calls to
  /// [execute] throw with [SyzygyErrorCode.cancelled]. Safe to call twice.
  @override
  void dispose() {
    if (_disposed) return;
    _disposedSignal.complete();
    for (final cancel in _inFlight.toList()) {
      cancel();
    }
    if (_ownsTransport) _transport.close();
  }
}
