import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/src/internal/simulator.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

void main() {
  late InMemoryStorageProvider storage;
  late IoDeviceProvider device;

  setUp(() {
    storage = InMemoryStorageProvider();
    device = IoDeviceProvider(storage);
  });

  group('IoDeviceProvider', () {
    test('platform is "flutter"', () {
      expect(device.platform, 'flutter');
    });

    test('osVersion is non-empty', () {
      expect(device.osVersion, isNotEmpty);
    });

    test('appVersion is the app value, unknown by default', () {
      expect(device.appVersion, 'unknown');
      expect(
          IoDeviceProvider(storage, appVersion: '2.1.0').appVersion, '2.1.0');
    });

    test('deviceId is a non-empty UUID-like string', () async {
      final id = await device.deviceId;
      expect(id, isNotEmpty);
      // UUID format: 8-4-4-4-12
      expect(
          RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
              .hasMatch(id),
          isTrue);
    });

    test('concurrent first calls share one ID', () async {
      final ids = await Future.wait(List.generate(5, (_) => device.deviceId));
      expect(ids.toSet(), hasLength(1));
    });

    test('deviceId persists under syzygy.device.uuid', () async {
      const key =
          StorageKey<String>('syzygy.device.uuid', StringStorageCodec());
      final id = await device.deviceId;
      expect(await storage.get<String>(key), id);
      expect(await IoDeviceProvider(storage).deviceId, id);
    });

    test('isSimulator returns false in test environment', () {
      // In a standard dart test environment the simulator env vars are absent.
      expect(device.isSimulator, isFalse);
    });

    test('the iOS simulator is known by the path the app runs from', () {
      bool simulator(String executable, {bool isIOS = true}) =>
          isSimulatorProcess(
              isIOS: isIOS, executable: executable, environment: const {});

      // Paths as seen on a simulator (iOS 27) and on a device.
      const onSimulator = '/Users/me/Library/Developer/CoreSimulator/Devices/'
          'CF5922C5/data/Containers/Bundle/Application/1CF57B25/'
          'Runner.app/Runner';
      expect(simulator(onSimulator), isTrue);
      expect(
          simulator('/private/var/containers/Bundle/Application/1CF57B25/'
              'Runner.app/Runner'),
          isFalse);
      expect(simulator(onSimulator, isIOS: false), isFalse);
    });
  });
}
