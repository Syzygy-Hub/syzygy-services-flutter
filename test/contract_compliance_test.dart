// ignore_for_file: unused_local_variable

/// Contract compliance tests for syzygy-services-flutter.
///
/// Each test verifies that a concrete service implementation:
///   1. Can be instantiated without error.
///   2. Correctly implements (is-a) the expected Foundation contract.
///   3. Primary method exists and returns the expected type.
///
/// These tests do NOT test behaviour in depth — see the per-module test files
/// for behavioural coverage. The goal here is a fast, compile-time-verified
/// smoke check that no service has drifted from its Foundation contract.
library;

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

// A JWT valid until 2030: {"sub":"1","exp":1893456000}
const _validJwt = 'eyJhbGciOiJIUzI1NiJ9'
    '.eyJzdWIiOiIxIiwiZXhwIjoxODkzNDU2MDAwfQ'
    '.signature';

void main() {
  // -------------------------------------------------------------------------
  // NetworkClientProtocol — HttpNetworkClient
  // -------------------------------------------------------------------------
  group('HttpNetworkClient satisfies NetworkClientProtocol', () {
    test('can be instantiated', () {
      final client = HttpNetworkClient();
      expect(client, isNotNull);
      client.dispose();
    });

    test('is a NetworkClientProtocol', () {
      final NetworkClientProtocol client = HttpNetworkClient();
      expect(client, isA<NetworkClientProtocol>());
      client.dispose();
    });

    test('execute() returns Future<NetworkResponse>', () {
      final client = HttpNetworkClient();
      // We only verify the return type compiles; actual call needs a live server.
      client.dispose();
      final result = client.execute(
        const NetworkRequest(
            url: 'https://example.com', method: NetworkMethod.get),
      );
      expect(result, isA<Future<NetworkResponse>>());
      result.ignore();
    });
  });

  // -------------------------------------------------------------------------
  // StorageProvider — InMemoryStorageProvider
  // -------------------------------------------------------------------------
  group('InMemoryStorageProvider satisfies StorageProvider', () {
    test('can be instantiated', () {
      final provider = InMemoryStorageProvider();
      expect(provider, isNotNull);
    });

    test('is a StorageProvider', () {
      final StorageProvider provider = InMemoryStorageProvider();
      expect(provider, isA<StorageProvider>());
    });
  });

  // -------------------------------------------------------------------------
  // AuthProvider — TokenAuthProvider
  // -------------------------------------------------------------------------
  group('TokenAuthProvider satisfies AuthProvider', () {
    late InMemoryStorageProvider storage;
    late TokenAuthProvider auth;

    setUp(() {
      storage = InMemoryStorageProvider();
      auth = TokenAuthProvider(storage: storage);
    });

    tearDown(() => auth.dispose());

    test('can be instantiated', () {
      expect(auth, isNotNull);
    });

    test('is an AuthProvider', () {
      final AuthProvider provider = auth;
      expect(provider, isA<AuthProvider>());
    });

    test('state returns AuthState', () {
      final AuthState state = auth.state;
      expect(state, isA<AuthState>());
    });

    test('stateStream is a Stream<AuthState>', () {
      expect(auth.stateStream, isA<Stream<AuthState>>());
    });

    test('authenticate() transitions to Authenticated', () {
      auth.authenticate(const AuthToken(accessToken: _validJwt));
      expect(auth.state, isA<Authenticated>());
    });

    test('signOut() transitions to Unauthenticated', () {
      auth.authenticate(const AuthToken(accessToken: _validJwt));
      auth.signOut();
      expect(auth.state, isA<Unauthenticated>());
    });
  });

  // -------------------------------------------------------------------------
  // RemoteConfigProvider — InMemoryRemoteConfigProvider
  // -------------------------------------------------------------------------
  group('InMemoryRemoteConfigProvider satisfies RemoteConfigProvider', () {
    test('can be instantiated', () {
      final p = InMemoryRemoteConfigProvider();
      expect(p, isNotNull);
    });

    test('is a RemoteConfigProvider', () {
      final RemoteConfigProvider p = InMemoryRemoteConfigProvider();
      expect(p, isA<RemoteConfigProvider>());
    });

    test('fetch() returns Future<void>', () async {
      final p = InMemoryRemoteConfigProvider();
      final result = p.fetch();
      expect(result, isA<Future<void>>());
      await result;
    });

    test('getString/getInt/getBool/getDouble return correct types', () async {
      final p = InMemoryRemoteConfigProvider(
        remoteValues: {
          's': 'hello',
          'i': 42,
          'b': true,
          'd': 3.14,
        },
      );
      await p.fetch();
      expect(p.getString('s'), isA<String>());
      expect(p.getInt('i'), isA<int>());
      expect(p.getBool('b'), isA<bool>());
      expect(p.getDouble('d'), isA<double>());
    });

    test('lastFetchTime is SyzygyTimestamp after fetch', () async {
      final p = InMemoryRemoteConfigProvider();
      await p.fetch();
      expect(p.lastFetchTime, isA<SyzygyTimestamp>());
    });
  });

  // -------------------------------------------------------------------------
  // WebSocketProvider — InMemoryWebSocketProvider
  // -------------------------------------------------------------------------
  group('InMemoryWebSocketProvider satisfies WebSocketProvider', () {
    test('can be instantiated', () {
      final p = InMemoryWebSocketProvider();
      expect(p, isNotNull);
    });

    test('is a WebSocketProvider', () {
      final WebSocketProvider p = InMemoryWebSocketProvider();
      expect(p, isA<WebSocketProvider>());
    });

    test('connectionState returns WebSocketConnectionState', () {
      final p = InMemoryWebSocketProvider();
      expect(p.connectionState, isA<WebSocketConnectionState>());
    });

    test('messages is a Stream<WebSocketMessage>', () {
      final p = InMemoryWebSocketProvider();
      expect(p.messages, isA<Stream<WebSocketMessage>>());
    });
  });

  // -------------------------------------------------------------------------
  // PushProvider — InMemoryPushProvider
  // -------------------------------------------------------------------------
  group('InMemoryPushProvider satisfies PushProvider', () {
    test('can be instantiated', () {
      final p = InMemoryPushProvider();
      expect(p, isNotNull);
    });

    test('is a PushProvider', () {
      final PushProvider p = InMemoryPushProvider();
      expect(p, isA<PushProvider>());
    });

    test('requestPermission() returns Future<bool>', () async {
      final p = InMemoryPushProvider();
      final result = await p.requestPermission();
      expect(result, isA<bool>());
      p.dispose();
    });

    test('registerToken sets deviceToken', () {
      final p = InMemoryPushProvider();
      p.registerToken('device-abc');
      expect(p.deviceToken, 'device-abc');
      p.dispose();
    });
  });

  // -------------------------------------------------------------------------
  // WebSocketProvider — DartWebSocketProvider (instantiation only)
  // -------------------------------------------------------------------------
  group('DartWebSocketProvider can be instantiated', () {
    test('is a WebSocketProvider', () {
      final WebSocketProvider p = DartWebSocketProvider();
      expect(p, isA<WebSocketProvider>());
    });
  });
}
