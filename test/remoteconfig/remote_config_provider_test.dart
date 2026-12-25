import 'dart:convert';

import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

void main() {
  group('InMemoryRemoteConfigProvider', () {
    test('default value returned when key is absent', () {
      final rc = InMemoryRemoteConfigProvider(defaults: {'feature': true});
      expect(rc.getBool('feature'), isTrue);
    });

    test('getString returns string value', () {
      final rc = InMemoryRemoteConfigProvider(defaults: {'greeting': 'hello'});
      expect(rc.getString('greeting'), 'hello');
    });

    test('getInt returns int value', () {
      final rc = InMemoryRemoteConfigProvider(defaults: {'limit': 10});
      expect(rc.getInt('limit'), 10);
    });

    test('getDouble returns double value', () {
      final rc = InMemoryRemoteConfigProvider(defaults: {'ratio': 0.5});
      expect(rc.getDouble('ratio'), 0.5);
    });

    test('fetch overwrites defaults with remote values', () async {
      final rc = InMemoryRemoteConfigProvider(
        defaults: {'flag': false},
        remoteValues: {'flag': true},
      );
      expect(rc.getBool('flag'), isFalse); // before fetch
      await rc.fetch();
      expect(rc.getBool('flag'), isTrue); // after fetch
    });

    test('lastFetchTime is null before fetch and non-null after', () async {
      final rc = InMemoryRemoteConfigProvider();
      expect(rc.lastFetchTime, isNull);
      await rc.fetch();
      expect(rc.lastFetchTime, isNotNull);
    });

    test('config-types: no coercion, whole numbers only', () {
      final rc = InMemoryRemoteConfigProvider(defaults: {
        ...jsonDecode('{"n":5,"d":1.5,"b":true,"s":"5","o":{"a":[1]}}')
            as Map<String, dynamic>,
      });
      expect(rc.getInt('n'), 5);
      expect(rc.getDouble('n'), 5.0);
      expect(rc.getDouble('d'), 1.5);
      expect(rc.getBool('b'), isTrue);
      expect(rc.getInt('s'), isNull);
      expect(rc.getInt('d'), isNull);
      expect(rc.getInt('o'), isNull);
      expect(rc.getString('o'), isNull);
      expect(rc.getValue<List<String>>('o'), isNull);
    });

    test('a failed or non-object fetch keeps values and lastFetch', () async {
      var response = respond(200, {'a': 1});
      final rc = NetworkRemoteConfigProvider(
        client: HttpNetworkClient(
            transport: FakeTransport((_) => response), maxRetries: 0),
        configUrl: 'https://c.example.com',
        cacheTtlSeconds: 0,
      );
      await rc.fetch();
      final first = rc.lastFetchTime;
      for (final bad in [
        respond(500, {'a': 2}),
        respond(200, [1])
      ]) {
        response = bad;
        await rc.fetch();
        expect(rc.getInt('a'), 1);
        expect(rc.lastFetchTime, same(first));
      }
    });

    test('after a fetch: exactly defaults plus the latest response', () async {
      var response = respond(200, {'a': 1, 'gone': 2, 'd': 9});
      final rc = NetworkRemoteConfigProvider(
        client: HttpNetworkClient(transport: FakeTransport((_) => response)),
        configUrl: 'https://c.example.com',
        cacheTtlSeconds: 0,
        defaults: const {'d': 1},
      );
      await rc.fetch();
      expect(rc.getInt('gone'), 2);
      expect(rc.getInt('d'), 9);
      response = respond(200, {'a': 3, 'd': null, 'n': null});
      await rc.fetch();
      expect(rc.getInt('a'), 3);
      expect(rc.getInt('gone'), isNull);
      expect(rc.getInt('d'), 1);
      expect(rc.getValue<Object>('n'), isNull);
    });

    test('missing key returns null', () {
      final rc = InMemoryRemoteConfigProvider();
      expect(rc.getString('nope'), isNull);
    });
  });
}
