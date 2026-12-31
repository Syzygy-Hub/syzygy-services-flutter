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

    group('isSimulator', () {
      // Values as seen on iOS 27 and Android 17.
      const app = 'Containers/Bundle/Application/1CF57B25/Runner.app/Runner';
      const onSimulator = '/Users/me/Library/Developer/CoreSimulator/Devices/'
          'CF5922C5/data/$app';
      const onPhone = '/private/var/containers/Bundle/Application/1CF57B25/'
          'Runner.app/Runner';
      const onAndroid = '/system/bin/app_process64';

      bool ios(String executable) => isSimulator(
          isIOS: true,
          executable: executable,
          environment: const {},
          androidHardware: null);
      bool android(String? hardware) => isSimulator(
          isIOS: false,
          executable: onAndroid,
          environment: const {'ANDROID_ROOT': '/system'},
          androidHardware: hardware);

      test('is true on the iOS simulator', () {
        expect(ios(onSimulator), isTrue);
      });

      test('is false on an iPhone', () {
        expect(ios(onPhone), isFalse);
      });

      test('is true on the Android emulator', () {
        expect(android('ranchu\n'), isTrue);
        expect(android('goldfish'), isTrue);
      });

      test('is false on an Android phone', () {
        // Pixel, Snapdragon, Exynos and MediaTek hardware names.
        for (final name in ['tokay', 'qcom', 's5e9945', 'mt6989']) {
          expect(android('$name\n'), isFalse, reason: name);
        }
      });

      test('is false when the hardware name cannot be read', () {
        expect(android(null), isFalse);
        expect(android(''), isFalse);
      });
    });
  });
}
