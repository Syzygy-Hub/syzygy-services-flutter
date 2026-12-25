import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/config_values.dart';
import '../remoteconfig/remote_config_provider.dart';

/// In-memory [RemoteConfigProvider] useful for tests and offline scenarios.
///
/// [defaults] provide fallback values. [fetch] merges an optional
/// [remoteValues] map (supplied at construction) on top of defaults.
class InMemoryRemoteConfigProvider
    with ConfigValues
    implements RemoteConfigProvider {
  final Map<String, Object?> _defaults;
  final Map<String, Object?> _remote;
  SyzygyTimestamp? _lastFetchTime;

  /// Creates an [InMemoryRemoteConfigProvider].
  ///
  /// [defaults] are used as fallback values.
  /// [remoteValues] simulates values returned by the remote source.
  InMemoryRemoteConfigProvider({
    Map<String, Object?> defaults = const {},
    Map<String, Object?> remoteValues = const {},
  })  : _defaults = Map.of(defaults),
        _remote = Map.of(remoteValues) {
    values.addAll(_defaults);
  }

  @override
  Future<void> fetch() async {
    await Future<void>.delayed(Duration.zero); // async boundary
    replaceValues(_defaults, _remote);
    _lastFetchTime = SyzygyTimestamp.now();
  }

  @override
  SyzygyTimestamp? get lastFetchTime => _lastFetchTime;
}
