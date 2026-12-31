/// How the refresh request body is encoded.
enum TokenRequestEncoding {
  /// `application/x-www-form-urlencoded` (the default).
  form,

  /// `application/json` with the same fields.
  json,
}

/// How to refresh an access token.
///
/// The request is a POST of `grant_type=refresh_token`, `refresh_token`,
/// `client_id` (when set) and [extraParameters]. The response must contain
/// `access_token`; `refresh_token` and `expires_in` are optional.
class TokenRefreshConfig {
  /// Token endpoint URL. It must be https: the refresh token is not sent to any
  /// other address.
  final String endpoint;

  /// Sent as `client_id` when set.
  final String? clientId;

  /// Additional body fields. They cannot replace the standard ones.
  final Map<String, String> extraParameters;

  /// Body encoding.
  final TokenRequestEncoding encoding;

  /// Timeout of the refresh request.
  final double timeoutSeconds;

  /// Creates a [TokenRefreshConfig].
  const TokenRefreshConfig({
    required this.endpoint,
    this.clientId,
    this.extraParameters = const {},
    this.encoding = TokenRequestEncoding.form,
    this.timeoutSeconds = 30.0,
  });
}
