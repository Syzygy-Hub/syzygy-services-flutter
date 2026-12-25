import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../persistence/secure_storage.dart';

/// [StorageProvider] that keeps encoded values in a map.
class InMemoryStorageProvider implements StorageProvider {
  final _values = <String, String>{};

  @override
  Future<T?> get<T>(StorageKey<T> key) async {
    final raw = _values[key.identifier];
    return raw == null ? key.defaultValue : key.decode(raw);
  }

  @override
  Future<void> set<T>(T value, StorageKey<T> key) async {
    _values[key.identifier] = key.encode(value);
  }

  @override
  Future<void> remove<T>(StorageKey<T> key) async {
    _values.remove(key.identifier);
  }

  @override
  Future<void> clear() async => _values.clear();
}

/// [SecureStoreAdapter] backed by a map, to stand in for a real store in tests.
class InMemoryStoreAdapter implements SecureStoreAdapter {
  /// The stored entries.
  final Map<String, String> entries = {};

  @override
  Future<String?> read(String key) async => entries[key];

  @override
  Future<void> write(String key, String value) async => entries[key] = value;

  @override
  Future<void> delete(String key) async => entries.remove(key);
}
