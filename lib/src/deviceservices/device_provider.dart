import 'dart:io';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/redaction_policy.dart';
import '../internal/simulator.dart';

const _deviceIdKey =
    StorageKey<String>('syzygy.device.uuid', StringStorageCodec());

/// Abstract contract for accessing device-level metadata.
abstract class DeviceProvider {
  /// A stable, persistent unique identifier for this device.
  Future<String> get deviceId;

  /// Platform identifier — always `'flutter'` for this package.
  String get platform;

  /// The operating system version string (e.g. `'macOS 14.0'`).
  String get osVersion;

  /// The application's version (e.g. `'1.0.0'`), or `'unknown'`.
  String get appVersion;

  /// Whether the app is running inside a simulator / emulator.
  bool get isSimulator;
}

/// [DeviceProvider] backed by [dart:io] and a [StorageProvider].
///
/// The [deviceId] is generated once and persisted via the [StorageProvider].
class IoDeviceProvider implements DeviceProvider {
  final StorageProvider _storage;
  final LoggerProtocol? _logger;
  Future<String>? _deviceId;

  @override
  final String appVersion;

  /// Creates an [IoDeviceProvider]. Pass your app's version as [appVersion].
  IoDeviceProvider(
    this._storage, {
    this.appVersion = 'unknown',
    LoggerProtocol? logger,
  }) : _logger = logger;

  /// Concurrent calls share one lookup. A failed read throws, so that an
  /// existing ID is never replaced; a failed write is logged.
  @override
  Future<String> get deviceId => _deviceId ??= _loadId().then(
        (id) => id,
        onError: (Object e, StackTrace s) {
          _deviceId = null;
          Error.throwWithStackTrace(e, s);
        },
      );

  Future<String> _loadId() async {
    final existing = await _storage.get<String>(_deviceIdKey);
    if (existing != null) return existing;
    final id = SyzygyID.generate<IoDeviceProvider>().rawValue;
    try {
      await _storage.set<String>(id, _deviceIdKey);
    } catch (e) {
      _logger?.error('IoDeviceProvider: could not save the device ID',
          error: redactError(e));
    }
    return id;
  }

  @override
  String get platform => 'flutter';

  @override
  String get osVersion => Platform.operatingSystemVersion;

  @override
  bool get isSimulator => isSimulatorProcess(
        isIOS: Platform.isIOS,
        executable: Platform.resolvedExecutable,
        environment: Platform.environment,
      );
}
