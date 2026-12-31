import 'dart:convert';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/config_values.dart';
import '../internal/redaction_policy.dart';

/// Abstract contract for remote configuration.
///
/// Implementations should fetch values from a remote source and merge them
/// with [defaults].
abstract class RemoteConfigProvider {
  /// Returns the value for [key] cast to [T], or `null` if absent.
  T? getValue<T>(String key);

  /// Returns a [String] value for [key], or `null` if absent or wrong type.
  String? getString(String key);

  /// Returns an [int] value for [key], or `null` if absent or wrong type.
  int? getInt(String key);

  /// Returns a [bool] value for [key], or `null` if absent or wrong type.
  bool? getBool(String key);

  /// Returns a [double] value for [key], or `null` if absent or wrong type.
  double? getDouble(String key);

  /// Fetches fresh configuration from the remote source, merging with
  /// [defaults].
  Future<void> fetch();

  /// The timestamp of the most recent successful [fetch], or `null` if never
  /// fetched.
  SyzygyTimestamp? get lastFetchTime;
}

/// [RemoteConfigProvider] backed by a real HTTP endpoint with cache TTL.
///
/// [fetch] hits [configUrl] only when the cache is empty or stale (older than
/// [cacheTtlSeconds] seconds). Successful responses are merged on top of
/// [defaults] and cached until the TTL expires.
///
/// The endpoint must return a JSON object whose top-level keys become config
/// values.
class NetworkRemoteConfigProvider
    with ConfigValues
    implements RemoteConfigProvider {
  final NetworkClientProtocol _client;

  /// URL that returns a JSON object of key→value pairs.
  final String configUrl;

  /// Number of seconds a successful fetch is considered fresh.
  /// Defaults to 3600 (1 hour).
  final int cacheTtlSeconds;

  final Map<String, Object?> _defaults;
  final TimeProvider _timeProvider;
  SyzygyTimestamp? _lastFetchTime;

  /// Optional logger. When non-null, fetch failures and recoveries are logged.
  final LoggerProtocol? _logger;

  /// Creates a [NetworkRemoteConfigProvider].
  ///
  /// [client] is the HTTP client used to fetch remote config.
  /// [configUrl] is the endpoint returning a JSON config object.
  /// [cacheTtlSeconds] controls how long a cached result is reused (default 3600).
  /// [defaults] provide fallback values used before and between fetches.
  /// [logger] receives warnings on fetch failure and info on recovery.
  NetworkRemoteConfigProvider({
    required NetworkClientProtocol client,
    required this.configUrl,
    this.cacheTtlSeconds = 3600,
    Map<String, Object?> defaults = const {},
    LoggerProtocol? logger,
    TimeProvider timeProvider = const SystemTimeProvider(),
  })  : _client = client,
        _timeProvider = timeProvider,
        _defaults = Map.of(defaults),
        _logger = logger {
    values.addAll(_defaults);
  }

  bool get _isCacheStale {
    final last = _lastFetchTime;
    if (last == null) return true;
    final age = _timeProvider.since(last).inMilliseconds ~/ 1000;
    return age >= cacheTtlSeconds;
  }

  /// Fetches remote config from [configUrl] if the cache is stale or empty.
  ///
  /// Returns immediately without hitting the network when the cache is still
  /// fresh (within [cacheTtlSeconds]).
  @override
  Future<void> fetch() async {
    if (!_isCacheStale) return;

    try {
      final response = await _client.execute(
        NetworkRequest(url: configUrl, method: NetworkMethod.get),
      );

      if (!response.isSuccess) {
        _logger?.warning(
          'RemoteConfigProvider: fetch failed — HTTP ${response.statusCode}',
        );
        return;
      }

      final body = jsonDecode(utf8.decode(response.data));
      if (body is Map<String, dynamic>) {
        replaceValues(_defaults, body);
        final wasStale = _lastFetchTime == null;
        _lastFetchTime = _timeProvider.now();
        if (!wasStale) {
          _logger?.info('RemoteConfigProvider: fetch recovered');
        }
      }
    } catch (e) {
      // Only Syzygy errors are printed: others can include the URL.
      final reason = e is SyzygyError ? e.message : '${e.runtimeType}';
      _logger?.warning(
          'RemoteConfigProvider: fetch failed — ${redactErrorText(reason)}');
    }
  }

  @override
  SyzygyTimestamp? get lastFetchTime => _lastFetchTime;
}
