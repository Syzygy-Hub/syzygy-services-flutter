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
};

final _separators = RegExp('[-_]');
final _embeddedUrl = RegExp('[a-zA-Z][a-zA-Z0-9+.-]*://[^\\s"\'<>]+');

bool isSensitiveKey(String key) =>
    _sensitiveKeys.contains(key.toLowerCase().replaceAll(_separators, ''));

String redact(String key, String value) =>
    isSensitiveKey(key) ? kRedacted : redactText(value);

/// Redacts every URL embedded in [text].
String redactText(String text) =>
    text.replaceAllMapped(_embeddedUrl, (m) => redactUrl(m[0]!));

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
  return isSensitiveKey(decoded) ? '$name=$kRedacted' : pair;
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
