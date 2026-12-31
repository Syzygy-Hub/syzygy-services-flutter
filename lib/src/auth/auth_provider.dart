import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/redaction_policy.dart';
import '../networking/authenticated_client.dart';
import '../networking/network_client.dart';
import '../persistence/secure_storage.dart';
import 'biometric_authenticator.dart';
import 'jwt.dart';
import 'token_refresh_config.dart';

export 'jwt.dart' show jwtIsExpired;

const _accessTokenKey =
    StorageKey<String>('auth.accessToken', StringStorageCodec());
const _refreshTokenKey =
    StorageKey<String>('auth.refreshToken', StringStorageCodec());
const _expiresAtKey = StorageKey<int>('auth.expiresAt', IntStorageCodec());

/// [AuthProvider] that keeps the token in a [StorageProvider] and refreshes it.
///
/// - Storage is asynchronous: [restore] completes when the saved token has been
///   read. [authenticate] and [signOut] called before that win.
/// - State changes immediately; writes happen in call order ([flush] waits for
///   them). A failed write is logged and the in-memory state stays.
/// - [refresh] is single-flight.
class TokenAuthProvider implements AuthProvider {
  final StorageProvider _storage;
  final LoggerProtocol? _logger;
  final BiometricAuthenticator? _biometrics;

  /// How to refresh. Without it [refresh] throws
  /// [TokenRefreshNotConfiguredError].
  final TokenRefreshConfig? refreshConfig;

  /// The clock that token expiry is read from and compared with.
  final TimeProvider timeProvider;

  NetworkClientProtocol? _refreshClient;
  final bool _ownsRefreshClient;

  final _controller = StreamController<AuthState>.broadcast();
  AuthState _state = const Unauthenticated();
  AuthToken? _token;

  /// Bumped by [authenticate] and [signOut]; older results are discarded.
  int _generation = 0;
  Future<AuthToken>? _inFlight;

  Future<void> _writes = Future<void>.value();
  late final Future<void> _restored;
  bool _disposed = false;

  /// Creates a [TokenAuthProvider] and starts restoring the saved token.
  ///
  /// [storage] defaults to a [SecureStorageProvider] without an adapter, which
  /// keeps the token in memory only; pass one with your adapter to persist it.
  /// [refreshClient] is a plain client, never an [AuthenticatedNetworkClient].
  /// The refresh request is never redirected by [HttpNetworkClient]; any other
  /// client or [HttpTransport] you supply must not follow redirects either.
  TokenAuthProvider({
    StorageProvider? storage,
    this.refreshConfig,
    NetworkClientProtocol? refreshClient,
    BiometricAuthenticator? biometrics,
    LoggerProtocol? logger,
    this.timeProvider = const SystemTimeProvider(),
  })  : _storage = storage ?? SecureStorageProvider(logger: logger),
        _refreshClient = refreshClient,
        _ownsRefreshClient = refreshClient == null,
        _biometrics = biometrics,
        _logger = logger {
    if (refreshClient is AuthenticatedNetworkClient) {
      throw ArgumentError.value(refreshClient, 'refreshClient',
          'Token refresh must not use the authenticated client');
    }
    _restored = _restore();
  }

  @override
  Stream<AuthState> get stateStream => _controller.stream;

  @override
  AuthState get state => _state;

  /// Completes when the saved token has been read. Safe to call repeatedly.
  Future<void> restore() => _restored;

  /// Completes when all pending storage writes have finished.
  Future<void> flush() => _writes;

  Future<void> _restore() async {
    try {
      final access = await _storage.get<String>(_accessTokenKey);
      if (access == null || access.isEmpty) return;
      final refreshToken = await _storage.get<String>(_refreshTokenKey);
      final expiresAt = await _storage.get<int>(_expiresAtKey);
      if (_generation != 0 || _disposed) return;
      final token = AuthToken(
        accessToken: access,
        refreshToken: refreshToken,
        expiresAt: expiresAt == null ? null : SyzygyTimestamp(expiresAt),
      );
      _token = token;
      _setState(_stateFor(token));
    } catch (e) {
      _logger?.error('TokenAuthProvider: could not restore the token',
          error: redactError(e));
    }
  }

  @override
  void authenticate(AuthToken token) {
    _generation++;
    _inFlight = null;
    _token = token;
    _setState(_stateFor(token));
    _persist(token);
  }

  @override
  void signOut() {
    _generation++;
    _inFlight = null;
    _clear();
  }

  /// Refreshes the access token; concurrent calls share one request.
  ///
  /// Returns only after the new token has been written to storage (a failed
  /// write is logged and the token is still returned). A rejection is thrown
  /// only after the old token has been removed.
  ///
  /// Throws [TokenRefreshNotConfiguredError] without a config or refresh token
  /// (nothing changes), [FoundationCancelledError] after [signOut], and
  /// [TokenRefreshFailedError] otherwise, also for an endpoint that is not
  /// https. Only HTTP 400 and 401 delete the
  /// stored token. If [authenticate] is called meanwhile, its token is returned.
  @override
  Future<AuthToken> refresh() {
    final running = _inFlight;
    if (running != null) return running;
    final future = _refresh(_generation);
    _inFlight = future;
    void done() {
      if (identical(_inFlight, future)) _inFlight = null;
    }

    future.then((_) => done(), onError: (Object _) => done());
    return future;
  }

  Future<AuthToken> _refresh(int generation) async {
    await _restored;
    if (_disposed) throw const FoundationCancelledError();
    if (generation != _generation) return _superseded();

    final config = refreshConfig;
    final token = _token;
    final refreshToken = token?.refreshToken;
    if (config == null ||
        token == null ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      throw const TokenRefreshNotConfiguredError();
    }
    if (Uri.tryParse(config.endpoint)?.scheme != 'https') {
      throw const TokenRefreshFailedError('Refresh endpoint must use https');
    }
    _setState(const Refreshing());

    final AuthToken next;
    try {
      next = await _requestToken(config, refreshToken);
    } catch (e) {
      if (_disposed) throw const FoundationCancelledError();
      if (generation != _generation) return _superseded();
      final error = _failure(e);
      if (error.statusCode == 400 || error.statusCode == 401) {
        _clear();
        await _writes;
        if (_token != null) {
          // Signed in again while removing: hand over the newer token.
          await _writes;
          return _superseded();
        }
      } else {
        _setState(_stateFor(token));
      }
      throw error;
    }
    if (_disposed) throw const FoundationCancelledError();
    if (generation != _generation) return _superseded();
    _token = next;
    _setState(_stateFor(next));
    _persist(next);
    await _writes;
    // A sign-out or sign-in during the write wins.
    if (generation != _generation) return _superseded();
    return next;
  }

  AuthToken _superseded() {
    final token = _token;
    if (token == null) throw const FoundationCancelledError();
    return token;
  }

  Future<AuthToken> _requestToken(
      TokenRefreshConfig config, String refreshToken) async {
    final clientId = config.clientId;
    final fields = <String, String>{
      ...config.extraParameters,
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      if (clientId != null) 'client_id': clientId,
    };
    final isForm = config.encoding == TokenRequestEncoding.form;
    final body = isForm
        ? fields.entries
            .map((e) => '${Uri.encodeQueryComponent(e.key)}='
                '${Uri.encodeQueryComponent(e.value)}')
            .join('&')
        : jsonEncode(fields);
    final client = _refreshClient ??= HttpNetworkClient(logger: _logger);
    final response = await client.execute(NoRedirectRequest(
      url: config.endpoint,
      method: NetworkMethod.post,
      headers: {
        'Content-Type':
            isForm ? 'application/x-www-form-urlencoded' : 'application/json',
        'Accept': 'application/json',
      },
      body: Uint8List.fromList(utf8.encode(body)),
      timeoutSeconds: config.timeoutSeconds,
    ));
    if (!response.isSuccess) throw HttpNetworkError.fromResponse(response);

    final Object? json;
    try {
      json = jsonDecode(utf8.decode(response.data));
    } on FormatException catch (e) {
      throw TokenRefreshFailedError('Unreadable refresh response',
          code: SyzygyErrorCode.decodingFailed, underlyingError: e);
    }
    final access = json is Map ? json['access_token'] : null;
    if (json is! Map || access is! String || access.isEmpty) {
      throw const TokenRefreshFailedError('Missing access_token in response',
          code: SyzygyErrorCode.decodingFailed);
    }
    final rotated = json['refresh_token'];
    final expiresIn = json['expires_in'];
    final seconds = expiresIn is num
        ? expiresIn
        : (expiresIn is String ? num.tryParse(expiresIn.trim()) : null);
    return AuthToken(
      accessToken: access,
      refreshToken:
          rotated is String && rotated.isNotEmpty ? rotated : refreshToken,
      expiresAt: seconds == null || !seconds.isFinite
          ? null
          : SyzygyTimestamp(timeProvider.now().millisecondsSinceEpoch +
              (seconds * 1000).round()),
    );
  }

  static TokenRefreshFailedError _failure(Object error) {
    if (error is TokenRefreshFailedError) return error;
    if (error is HttpNetworkError) {
      final status = error.statusCode;
      return TokenRefreshFailedError(
        status == null ? error.message : 'Refresh endpoint returned $status',
        code: status == 400 ? SyzygyErrorCode.unauthenticated : error.code,
        statusCode: status,
        underlyingError: error,
      );
    }
    return TokenRefreshFailedError(
      'Token refresh failed',
      code: error is SyzygyError ? error.code : SyzygyErrorCode.unknown,
      underlyingError: error,
    );
  }

  /// Returns the token, refreshing it first when expired.
  ///
  /// Throws [FoundationAuthError] when not signed in.
  Future<AuthToken> executeWithAutoRefresh() async {
    await _restored;
    final token = _token;
    if (token == null) throw const FoundationAuthError();
    if (isTokenExpired(token, timeProvider)) return refresh();
    return token;
  }

  AuthState _stateFor(AuthToken token) => isTokenExpired(token, timeProvider)
      ? AuthExpired(token)
      : Authenticated(token);

  void _clear() {
    _token = null;
    _setState(const Unauthenticated());
    _write(() => _storage.remove<String>(_accessTokenKey));
    _write(() => _storage.remove<String>(_refreshTokenKey));
    _write(() => _storage.remove<int>(_expiresAtKey));
  }

  void _persist(AuthToken token) {
    final refreshToken = token.refreshToken;
    final expiresAt = token.expiresAt;
    _write(() => _storage.set<String>(token.accessToken, _accessTokenKey));
    _write(() => refreshToken == null
        ? _storage.remove<String>(_refreshTokenKey)
        : _storage.set<String>(refreshToken, _refreshTokenKey));
    _write(() => expiresAt == null
        ? _storage.remove<int>(_expiresAtKey)
        : _storage.set<int>(expiresAt.millisecondsSinceEpoch, _expiresAtKey));
  }

  void _write(Future<void> Function() write) {
    _writes = _writes.then((_) => write()).catchError((Object e) {
      // The error itself is left out: it can contain the token.
      _logger?.error('TokenAuthProvider: storage write failed',
          metadata: {'type': '${e.runtimeType}'});
    });
  }

  void _setState(AuthState next) {
    _state = next;
    if (!_controller.isClosed) _controller.add(next);
  }

  @override
  bool canUseBiometric() {
    try {
      return _biometrics?.isAvailable() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Shows the app's biometric prompt and returns its yes or no.
  ///
  /// This check does not encrypt or bind the stored token, and a rooted,
  /// jailbroken or modified app can bypass it: the server must verify anything
  /// sensitive. See [BiometricAuthenticator].
  @override
  Future<bool> authenticateWithBiometric(String reason) async {
    final biometrics = _biometrics;
    if (biometrics == null || !canUseBiometric()) return false;
    try {
      return await biometrics.authenticate(reason);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> refreshToken() async {
    try {
      await refresh();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Closes the state stream and the refresh client this provider created.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_ownsRefreshClient) _refreshClient?.dispose();
    _controller.close();
  }
}

/// Thrown by [TokenAuthProvider.refresh] without a config or refresh token.
class TokenRefreshNotConfiguredError extends SyzygyError {
  /// Creates a [TokenRefreshNotConfiguredError].
  const TokenRefreshNotConfiguredError();

  @override
  SyzygyErrorCode get code => const SyzygyErrorCode('refresh_not_configured');

  @override
  String get message => 'Token refresh is not configured';

  @override
  SyzygyErrorSeverity get severity => SyzygyErrorSeverity.error;

  @override
  Object? get underlyingError => null;
}

/// Thrown when a refresh request fails.
class TokenRefreshFailedError extends SyzygyError {
  /// Human-readable reason for the failure.
  final String reason;

  @override
  final SyzygyErrorCode code;

  /// The HTTP status, when the endpoint answered with an error.
  final int? statusCode;

  @override
  final Object? underlyingError;

  /// Creates a [TokenRefreshFailedError].
  const TokenRefreshFailedError(
    this.reason, {
    this.code = SyzygyErrorCode.unknown,
    this.statusCode,
    this.underlyingError,
  });

  @override
  String get message => reason;

  @override
  SyzygyErrorSeverity get severity => SyzygyErrorSeverity.error;

  @override
  String toString() => 'TokenRefreshFailedError(${code.rawValue}): $reason';
}
