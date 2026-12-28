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
    final matches = _urlEnd.allMatches(text, colon + 3).iterator;
    final end = matches.moveNext() ? matches.current.start : text.length;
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

/// Redacts userinfo, the fragment and sensitive query values of [url].
String redactUrl(String url) {
  var rest = url;
  var fragment = '';
  var query = '';
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    if (hash < rest.length - 1) fragment = '#$kRedacted';
    rest = rest.substring(0, hash);
  }
  final question = rest.indexOf('?');
  if (question >= 0) {
    query = '?${rest.substring(question + 1).split('&').map(_pair).join('&')}';
    rest = rest.substring(0, question);
  }
  final scheme = rest.indexOf('://');
  if (scheme >= 0) {
    final start = scheme + 3;
    var end = rest.indexOf('/', start);
    if (end < 0) end = rest.length;
    final at = rest.substring(start, end).lastIndexOf('@');
    if (at >= 0) {
      rest =
          '${rest.substring(0, start)}$kRedacted${rest.substring(start + at)}';
    }
  }
  return '$rest$query$fragment';
}

String _pair(String pair) {
  final equals = pair.indexOf('=');
  if (equals < 0) return pair;
  final name = pair.substring(0, equals);
  String decoded;
  try {
    decoded = Uri.decodeQueryComponent(name);
  } catch (_) {
    decoded = name;
  }
  return isSensitiveKey(decoded) ||
          _sensitiveQueryKeys.contains(_normalise(decoded))
      ? '$name=$kRedacted'
      : pair;
}

Map<String, String> redactMap(Map<String, String> map) =>
    map.map((key, value) => MapEntry(key, redact(key, value)));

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
