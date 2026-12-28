import 'dart:convert';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

/// Returns whether the JWT [token] is expired according to its `exp` claim.
///
/// The payload is base64url, with or without padding. A token that is not a
/// readable JWT, or has no `exp`, is not considered expired.
bool jwtIsExpired(
  String token, {
  TimeProvider timeProvider = const SystemTimeProvider(),
}) {
  final parts = token.split('.');
  if (parts.length < 2) return false;
  try {
    final json = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    if (json is! Map) return false;
    final raw = json['exp'];
    final exp = raw is num ? raw : num.tryParse('$raw');
    if (exp == null || !exp.isFinite) return false;
    return timeProvider.now().millisecondsSinceEpoch >= exp * 1000;
  } on FormatException {
    return false;
  }
}

/// `expiresAt` decides when present, otherwise the JWT `exp` claim.
bool isTokenExpired(AuthToken token, TimeProvider timeProvider) {
  final expiresAt = token.expiresAt;
  return expiresAt != null
      ? expiresAt < timeProvider.now()
      : jwtIsExpired(token.accessToken, timeProvider: timeProvider);
}
