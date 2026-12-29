// Internal only — not exported from the package.
// The one redaction list shared by HTTP logging, analytics and crash reporting.

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

const String kRedacted = '<redacted>';

// Lowercase, with `-` and `_` removed.
const _sensitiveKeys = {
  'authorization',
  'proxyauthorization',
  'cookie',
  'setcookie',
  'xapikey',
  'apikey',
  'token',
  'accesstoken',
  'refreshtoken',
  'idtoken',
  'password',
  'secret',
  'clientsecret',
  'email',
  'userid',
  'uid',
  'traits',
  'sessionid',
  'passwd',
  'pwd',
  'passcode',
  'pin',
  'otp',
  'apisecret',
  'apitoken',
  'authtoken',
  'sessiontoken',
  'bearertoken',
  'privatetoken',
  'privatekey',
  'secretkey',
  'secretaccesskey',
  'accesskey',
  'csrftoken',
  'xcsrftoken',
  'xauthtoken',
  'devicetoken',
  'pushtoken',
  'fcmtoken',
  'codeverifier',
  'clientassertion',
  'assertion',
  'xgoogapikey',
  'subscriptionkey',
  'ocpapimsubscriptionkey',
  'signature',
  'xamzsignature',
  'xamzsecuritytoken',
  'xamzcredential',
  'cardnumber',
  'creditcard',
  'cvv',
  'cvc',
  'ssn',
};

// Sensitive as URL query parameters only: too common as other names.
const _sensitiveQueryKeys = {'key', 'sig'};

final _separators = RegExp('[-_]');
final _urlEnd = RegExp('[\\s"\'<>]');
final _schemeChar = RegExp('[a-zA-Z0-9+.-]');
final _letter = RegExp('[a-zA-Z]');
final _nameStart = RegExp('[;?]');
final _authorityEnd = RegExp('[/?#]');

String _normalise(String key) => key.toLowerCase().replaceAll(_separators, '');

bool isSensitiveKey(String key) => _sensitiveKeys.contains(_normalise(key));

String redact(String key, String value) =>
    isSensitiveKey(key) ? kRedacted : redactText(value);

/// Redacts every URL embedded in [text], in linear time.
///
/// A regular expression for `scheme://rest` rescans long runs of letters from
/// every position, so this looks for each `://` and reads outwards from it.
String redactText(String text) {
  final out = StringBuffer();
  var copied = 0;
  for (var colon = text.indexOf('://');
      colon >= 0;
      colon = text.indexOf('://', colon + 3)) {
    if (colon < copied) continue; // Inside the previous URL.
    var start = -1; // The first letter of the scheme.
    for (var i = colon - 1; i >= copied && _schemeChar.hasMatch(text[i]); i--) {
      if (_letter.hasMatch(text[i])) start = i;
    }
    if (start < 0) continue;
    final end = _endOfUrl(text, colon + 3);
    if (end == colon + 3) continue;
    out
      ..write(text.substring(copied, start))
      ..write(redactUrl(text.substring(start, end)));
    copied = end;
  }
  if (copied == 0) return text;
  out.write(text.substring(copied));
  return out.toString();
}

/// Where the URL whose rest starts at [from] ends. A `<redacted>` left by an
/// earlier pass belongs to it, although `<` otherwise ends a URL.
int _endOfUrl(String text, int from) {
  var next = from;
  while (true) {
    final end = text.indexOf(_urlEnd, next);
    if (end < 0) return text.length;
    if (!text.startsWith(kRedacted, end)) return end;
    next = end + kRedacted.length;
  }
}

/// Redacts userinfo, the fragment and sensitive query values of [url], in
/// linear time.
String redactUrl(String url) {
  var rest = _hideUserInfo(url);
  var fragment = '';
  var query = '';
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    fragment = hash < rest.length - 1 ? '#$kRedacted' : '#';
    rest = rest.substring(0, hash);
  }
  final question = rest.indexOf('?');
  if (question >= 0) {
    query = '?${rest.substring(question + 1).split('&').map(_pair).join('&')}';
    rest = rest.substring(0, question);
  }
  return '$rest$query$fragment';
}

/// Hides everything before the last `@` of the authority, which runs from `://`
/// to the first `/`, `?` or `#`.
String _hideUserInfo(String url) {
  final scheme = url.indexOf('://');
  if (scheme < 0) return url;
  final start = scheme + 3;
  var end = url.indexOf(_authorityEnd, start);
  if (end < 0) end = url.length;
  final at = url.substring(start, end).lastIndexOf('@');
  if (at < 0) return url;
  return '${url.substring(0, start)}$kRedacted${url.substring(start + at)}';
}

/// Redacts one `&`-separated part of a query. A name also starts after `;` or a
/// further `?`; a hidden value runs to the end of the part.
String _pair(String pair) {
  var start = 0;
  while (true) {
    final next = pair.indexOf(_nameStart, start);
    final end = next < 0 ? pair.length : next;
    final part = pair.substring(start, end);
    final equals = part.indexOf('=');
    if (equals >= 0 && _isSensitiveParameter(part.substring(0, equals))) {
      return '${pair.substring(0, start + equals + 1)}$kRedacted';
    }
    if (next < 0) return pair;
    start = next + 1;
  }
}

bool _isSensitiveParameter(String name) {
  String decoded;
  try {
    decoded = Uri.decodeQueryComponent(name);
  } catch (_) {
    decoded = name;
  }
  return isSensitiveKey(decoded) ||
      _sensitiveQueryKeys.contains(_normalise(decoded));
}

/// What to give a logger for [error]: the error itself, or its redacted text
/// when it, or an error under it, holds something to hide.
Object redactError(Object error) {
  Object? current = error;
  // Bounded, in case errors wrap each other in a circle.
  for (var depth = 0; current != null && depth < 8; depth++) {
    final text = '$current';
    final message = current is SyzygyError ? current.message : '';
    if (redactText(text) != text || redactText(message) != message) {
      return redactText('$error');
    }
    current = current is SyzygyError ? current.underlyingError : null;
  }
  return error;
}

Map<String, String> redactMap(Map<String, String> map) =>
    map.map((key, value) => MapEntry(key, redact(key, value)));

/// [redactProperties] for values that stay [AnalyticsValue]s.
Map<String, AnalyticsValue> redactValues(
  Map<String, AnalyticsValue> properties,
) =>
    properties.map(
      (key, value) => MapEntry(
        key,
        isSensitiveKey(key)
            ? const AnalyticsValue.string(kRedacted)
            : _redactAnalytics(value),
      ),
    );

AnalyticsValue _redactAnalytics(AnalyticsValue value) => switch (value) {
      AnalyticsString(:final value) => AnalyticsValue.string(redactText(value)),
      AnalyticsList(:final value) =>
        AnalyticsValue.list(value.map(_redactAnalytics).toList()),
      AnalyticsObject(:final value) =>
        AnalyticsValue.object(redactValues(value)),
      _ => value,
    };

/// Redacts analytics properties, including nested objects and lists.
Map<String, Object?> redactProperties(Map<String, AnalyticsValue> properties) =>
    properties.map(
      (key, value) => MapEntry(
        key,
        isSensitiveKey(key) ? kRedacted : _redactValue(value),
      ),
    );

Object? _redactValue(AnalyticsValue value) => switch (value) {
      AnalyticsString(:final value) => redactText(value),
      AnalyticsList(:final value) => value.map(_redactValue).toList(),
      AnalyticsObject(:final value) => redactProperties(value),
      _ => value.value,
    };
