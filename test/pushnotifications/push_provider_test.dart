import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

void main() {
  late InMemoryPushProvider push;

  setUp(() => push = InMemoryPushProvider());
  tearDown(() => push.dispose());

  group('NotificationPayload', () {
    test('push-apns', () {
      final p = NotificationPayload.fromRaw({
        'aps': {
          'alert': {'title': 'T', 'body': 'B'},
        },
        'route': '/a',
        'n': 1,
      });
      expect(p.title, 'T');
      expect(p.body, 'B');
      expect(p.route, '/a');
      expect(p.data, {'route': '/a', 'n': '1'});
    });

    test('push-fcm', () {
      final p = NotificationPayload.fromRaw({
        'notification': {'title': 'T', 'body': 'B'},
        'data': {'deeplink': 'app://x'},
      });
      expect(p.title, 'T');
      expect(p.body, 'B');
      expect(p.route, 'app://x');
    });

    test('APNs string alert, flat maps and JSON text', () {
      expect(
          NotificationPayload.fromRaw({
            'aps': {'alert': 'hi'},
          }).body,
          'hi');
      final flat = NotificationPayload.fromRaw(
          '{"title":"T","url":"u","route":"","o":{"a":[1,true,null]}}');
      expect(flat.title, 'T');
      expect(flat.route, 'u');
      expect(flat.data['o'], '{"a":[1,true,null]}');
    });

    test('malformed input never throws', () {
      for (final raw in [
        null,
        42,
        '{',
        '[1]',
        <String, Object?>{},
        {'aps': 1},
        {
          'aps': <String, Object?>{'alert': 3}
        },
        {'notification': 'x', 'data': 'y'},
        {1: Object()},
      ]) {
        expect(() => NotificationPayload.fromRaw(raw), returnsNormally,
            reason: '$raw');
      }
    });
  });

  group('PushProvider', () {
    test('permission registers the adapter token and tells listeners',
        () async {
      final adapter = StubPushAdapter(token: 'tok');
      final provider = AdapterPushProvider(adapter: adapter);
      final tokens = <String?>[];
      final unsubscribe = provider.addTokenListener(tokens.add);
      expect(await provider.requestPermission(), isTrue);
      expect(provider.deviceToken, 'tok');
      await provider.unregister();
      expect(provider.deviceToken, isNull);
      expect(adapter.unregisterCount, 1);
      unsubscribe();
      provider.registerToken('later');
      expect(tokens, ['tok', null]);
    });

    test('the token is persisted, restored and removed', () async {
      const key = StorageKey<String>(
          'com.syzygy.push.deviceToken', StringStorageCodec());
      final storage = InMemoryStorageProvider();
      final first = InMemoryPushProvider(storage: storage)
        ..registerToken('tok');
      await first.flush();
      expect(await storage.get(key), 'tok');

      final second = InMemoryPushProvider(storage: storage);
      await second.restore();
      expect(second.deviceToken, 'tok');
      await second.unregister();
      await second.flush();
      expect(await storage.get(key), isNull);
    });

    test('a token set or removed before restore wins', () async {
      const key = StorageKey<String>(
          'com.syzygy.push.deviceToken', StringStorageCodec());
      final storage = InMemoryStorageProvider();
      await storage.set('old', key);
      final newer = InMemoryPushProvider(storage: storage)
        ..registerToken('new');
      await newer.restore();
      expect(newer.deviceToken, 'new');

      await storage.set('old', key);
      final removed = InMemoryPushProvider(storage: storage);
      await removed.unregister();
      await removed.restore();
      expect(removed.deviceToken, isNull);
    });

    test('no adapter or refusal gives false', () async {
      expect(await AdapterPushProvider().requestPermission(), isFalse);
      expect(await InMemoryPushProvider(granted: false).requestPermission(),
          isFalse);
    });

    test('received listeners get notifications until unsubscribed', () {
      final received = <String?>[];
      final unsubscribe =
          push.addReceivedListener((p) => received.add(p.title));
      push.addReceivedListener((_) => throw StateError('bad listener'));
      push.handleNotification({'title': 'one'});
      unsubscribe();
      push.handleNotification({'title': 'two'});
      expect(received, ['one']);
    });

    test('push-cold-tap: the latest early tap is delivered once', () {
      push
        ..handleNotificationTap({'route': '/old'})
        ..handleNotificationTap({'route': '/new'});
      final first = <String?>[];
      final second = <String?>[];
      push
        ..addTapListener((p) => first.add(p.route))
        ..addTapListener((p) => second.add(p.route));
      expect(first, ['/new']);
      expect(second, isEmpty);
    });
  });
}
