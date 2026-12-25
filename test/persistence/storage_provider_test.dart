import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

const _name = StorageKey<String>('test.name', StringStorageCodec());
const _count =
    StorageKey<int>('test.count', IntStorageCodec(), defaultValue: 42);
const _deviceId =
    StorageKey<String>('syzygy.device.uuid', StringStorageCodec());

class _FailingAdapter extends InMemoryStoreAdapter {
  bool fail = false;

  @override
  Future<String?> read(String key) =>
      fail ? Future.error(StateError('locked')) : super.read(key);

  @override
  Future<void> write(String key, String value) =>
      fail ? Future.error(StateError('locked')) : super.write(key, value);

  @override
  Future<void> delete(String key) =>
      fail ? Future.error(StateError('locked')) : super.delete(key);
}

void _contract(String name, StorageProvider Function() create) {
  group(name, () {
    late StorageProvider storage;
    setUp(() => storage = create());

    test('round trip, default, remove and clear', () async {
      expect(await storage.get(_name), isNull);
      expect(await storage.get(_count), 42);
      await storage.set('hello', _name);
      await storage.set(7, _count);
      expect(await storage.get(_name), 'hello');
      expect(await storage.get(_count), 7);
      await storage.remove(_name);
      expect(await storage.get(_name), isNull);
      await storage.clear();
      expect(await storage.get(_count), 42);
    });

    test('a value of the wrong type fails to decode', () async {
      await storage.set('not-an-int', _name);
      await expectLater(
        storage.get(StorageKey<int>(_name.identifier, const IntStorageCodec())),
        throwsA(isA<SyzygyStorageError>()),
      );
    });
  });
}

void main() {
  _contract('InMemoryStorageProvider', InMemoryStorageProvider.new);
  _contract('SecureStorageProvider with adapter',
      () => SecureStorageProvider(adapter: InMemoryStoreAdapter()));
  _contract('SecureStorageProvider without adapter',
      () => SecureStorageProvider(logger: RecordingLogger()));

  group('SecureStorageProvider', () {
    test('logs one warning without an adapter', () async {
      final logger = RecordingLogger();
      final storage = SecureStorageProvider(logger: logger);
      await storage.set('a', _name);
      await storage.set('b', _name);
      await storage.get(_name);
      expect(logger.entries, hasLength(1));
      expect(logger.entries.single.level, LogLevel.warning);
    });

    test('clear() removes only its own keys and keeps the device ID', () async {
      final adapter = InMemoryStoreAdapter()..entries['app.other'] = 'keep';
      final first = SecureStorageProvider(adapter: adapter);
      await Future.wait([
        first.set('v', _name),
        first.set(1, _count),
        first.set('device', _deviceId),
      ]);
      // A new instance still knows what was written.
      await SecureStorageProvider(adapter: adapter).clear();
      expect(
          adapter.entries.keys,
          unorderedEquals(
              ['app.other', 'syzygy.device.uuid', 'syzygy.secure.index']));
    });

    test('adapter failures throw', () async {
      final adapter = _FailingAdapter();
      final storage = SecureStorageProvider(adapter: adapter);
      await storage.set('v', _name);
      adapter.fail = true;
      for (final operation in [
        () => storage.get(_name),
        () => storage.set('w', _name),
        () => storage.remove(_name),
        storage.clear,
      ]) {
        await expectLater(operation(), throwsA(isA<SyzygyStorageError>()));
      }
      adapter.fail = false;
      expect(await storage.get(_name), 'v');
    });
  });
}
