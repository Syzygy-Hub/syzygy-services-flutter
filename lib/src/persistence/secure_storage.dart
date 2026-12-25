import 'dart:async';
import 'dart:convert';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

/// Access to the platform's secure store, implemented by the app (for example
/// with `flutter_secure_storage`; see the README).
///
/// Every method must throw when the operation fails.
abstract class SecureStoreAdapter {
  /// Returns the value stored under [key], or `null`.
  Future<String?> read(String key);

  /// Stores [value] under [key].
  Future<void> write(String key, String value);

  /// Removes [key]; does nothing when absent.
  Future<void> delete(String key);
}

const _indexKey = 'syzygy.secure.index';
const _deviceIdKey = 'syzygy.device.uuid';

/// [StorageProvider] over a [SecureStoreAdapter].
///
/// Without an adapter, values are kept **in memory only** and lost on restart:
/// one warning is logged and nothing is written unprotected.
///
/// The keys written are listed under `syzygy.secure.index`, so [clear] removes
/// only those (and never the device ID).
class SecureStorageProvider implements StorageProvider {
  final SecureStoreAdapter? _adapter;
  final LoggerProtocol? _logger;
  final _memory = <String, String>{};
  Future<void> _tail = Future<void>.value();

  /// Creates a [SecureStorageProvider].
  SecureStorageProvider({SecureStoreAdapter? adapter, LoggerProtocol? logger})
      : _adapter = adapter,
        _logger = logger {
    if (adapter == null) {
      _warn('SecureStorageProvider: no SecureStoreAdapter; values are kept in '
          'memory only and will be lost when the app closes.');
    }
  }

  void _warn(String message) {
    final logger = _logger;
    if (logger != null) {
      logger.warning(message);
    } else {
      // The warning must be visible even when no logger is configured.
      // ignore: avoid_print
      print(message);
    }
  }

  /// Runs operations one at a time so the index stays consistent.
  Future<R> _locked<R>(Future<R> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<R> _guard<R>(String what, Future<R> Function() operation) async {
    try {
      return await operation();
    } catch (e) {
      throw SyzygyStorageError(
        code: SyzygyErrorCode.unknown,
        message: 'Secure store $what failed',
        underlyingError: e,
      );
    }
  }

  static void _checkKey(String key) {
    if (key == _indexKey) {
      throw ArgumentError.value(key, 'key', 'Reserved storage key');
    }
  }

  @override
  Future<T?> get<T>(StorageKey<T> key) => _locked(() async {
        _checkKey(key.identifier);
        final adapter = _adapter;
        final raw = adapter == null
            ? _memory[key.identifier]
            : await _guard("read of '${key.identifier}'",
                () => adapter.read(key.identifier));
        return raw == null ? key.defaultValue : key.decode(raw);
      });

  @override
  Future<void> set<T>(T value, StorageKey<T> key) => _locked(() async {
        _checkKey(key.identifier);
        final encoded = key.encode(value);
        final adapter = _adapter;
        if (adapter == null) {
          _memory[key.identifier] = encoded;
          return;
        }
        // Index first, so a stored value can never be missed by clear().
        final index = await _readIndex(adapter);
        if (index.add(key.identifier)) await _writeIndex(adapter, index);
        await _guard("write of '${key.identifier}'",
            () => adapter.write(key.identifier, encoded));
      });

  @override
  Future<void> remove<T>(StorageKey<T> key) => _locked(() async {
        _checkKey(key.identifier);
        final adapter = _adapter;
        if (adapter == null) {
          _memory.remove(key.identifier);
          return;
        }
        await _guard("delete of '${key.identifier}'",
            () => adapter.delete(key.identifier));
        final index = await _readIndex(adapter);
        if (index.remove(key.identifier)) await _writeIndex(adapter, index);
      });

  @override
  Future<void> clear() => _locked(() async {
        final adapter = _adapter;
        if (adapter == null) {
          _memory.removeWhere((key, _) => key != _deviceIdKey);
          return;
        }
        final index = await _readIndex(adapter);
        try {
          for (final key in index.toList()) {
            if (key == _deviceIdKey) continue;
            await _guard("delete of '$key'", () => adapter.delete(key));
            index.remove(key);
          }
        } finally {
          await _writeIndex(adapter, index);
        }
      });

  Future<Set<String>> _readIndex(SecureStoreAdapter adapter) async {
    final raw = await _guard('index read', () => adapter.read(_indexKey));
    if (raw == null) return <String>{};
    try {
      final json = jsonDecode(raw);
      if (json is List) return json.whereType<String>().toSet();
    } on FormatException {
      // Reported below.
    }
    _warn('SecureStorageProvider: unreadable key index; starting a new one.');
    return <String>{};
  }

  Future<void> _writeIndex(SecureStoreAdapter adapter, Set<String> index) =>
      _guard(
        'index write',
        () => index.isEmpty
            ? adapter.delete(_indexKey)
            : adapter.write(_indexKey, jsonEncode(index.toList())),
      );
}
