import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../auth/auth_provider.dart';
import '../auth/jwt.dart';
import 'network_client.dart';

/// Adds `Authorization: Bearer <access>` to https requests for allowed hosts.
///
/// - A host is allowed when it equals an entry, or, for `*.example.com`, when it
///   is a subdomain of `example.com` (not `example.com` itself).
/// - An `Authorization` header set by the caller is never overwritten.
/// - An expired token is refreshed before sending.
/// - On a 401 for a request it authorised, the token is refreshed once (or the
///   newer stored token used) and the request resent once, whatever the method.
///
/// Use an [HttpNetworkClient] as `base`: it removes credentials on cross-origin
/// redirects. A different base must do the same, or not follow redirects.
class AuthenticatedNetworkClient implements NetworkClientProtocol {
  final NetworkClientProtocol _base;
  final AuthProvider _auth;
  final List<String> _allowedHosts;
  final TimeProvider _timeProvider;
  bool _disposed = false;

  /// Creates an [AuthenticatedNetworkClient].
  ///
  /// [timeProvider] tells whether a token has expired; it defaults to that of a
  /// [TokenAuthProvider], else the system clock.
  AuthenticatedNetworkClient(
    NetworkClientProtocol base,
    AuthProvider auth,
    Iterable<String> allowedHosts, {
    TimeProvider? timeProvider,
  })  : _base = base,
        _auth = auth,
        _timeProvider = timeProvider ??
            (auth is TokenAuthProvider
                ? auth.timeProvider
                : const SystemTimeProvider()),
        _allowedHosts = [for (final h in allowedHosts) h.toLowerCase()];

  bool _isAllowed(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return false;
    final host = uri.host.toLowerCase();
    return _allowedHosts.any((pattern) {
      if (!pattern.startsWith('*.')) return host == pattern;
      final suffix = pattern.substring(1); // ".example.com"
      return host.length > suffix.length && host.endsWith(suffix);
    });
  }

  @override
  Future<NetworkResponse> execute(NetworkRequest request) async {
    if (_disposed) {
      throw const FoundationCancelledError(message: 'Client disposed');
    }
    final callerAuthorised =
        request.headers.keys.any((k) => k.toLowerCase() == 'authorization');
    if (callerAuthorised || !_isAllowed(request.url)) {
      return _base.execute(request);
    }

    var refreshed = false;
    final auth = _auth;
    if (auth is TokenAuthProvider) await auth.restore();
    var token = _auth.state.token;
    if (_auth.state is Refreshing ||
        (token != null && isTokenExpired(token, _timeProvider))) {
      refreshed = true;
      try {
        token = await _auth.refresh();
      } catch (_) {
        token = _auth.state.token;
      }
    }
    if (token == null) return _base.execute(request);

    final used = token.accessToken;
    final HttpNetworkError unauthorised;
    try {
      return await _sendWith(request, used);
    } on HttpNetworkError catch (e) {
      if (e.statusCode != 401) rethrow;
      unauthorised = e;
    }

    var next = _auth.state.token;
    if (next == null || next.accessToken == used) {
      // Signed out, or already refreshed for this request: nothing newer.
      if (refreshed || _auth.state is Unauthenticated) throw unauthorised;
      try {
        next = await _auth.refresh();
      } catch (_) {
        throw unauthorised;
      }
    }
    return _sendWith(request, next.accessToken);
  }

  Future<NetworkResponse> _sendWith(
      NetworkRequest request, String accessToken) async {
    final response = await _base.execute(NetworkRequest(
      url: request.url,
      method: request.method,
      headers: {...request.headers, 'Authorization': 'Bearer $accessToken'},
      body: request.body,
      timeoutSeconds: request.timeoutSeconds,
    ));
    if (response.statusCode == 401) {
      throw HttpNetworkError.fromResponse(response);
    }
    return response;
  }

  /// Makes later calls throw. The `base` client belongs to you and stays open.
  @override
  void dispose() => _disposed = true;
}
