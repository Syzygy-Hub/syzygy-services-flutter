import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

const _config = TokenRefreshConfig(endpoint: 'https://auth.example.com/token');

const _accessKey = StorageKey<String>('auth.accessToken', StringStorageCodec());
const _refreshKey =
    StorageKey<String>('auth.refreshToken', StringStorageCodec());
const _expiresKey = StorageKey<int>('auth.expiresAt', IntStorageCodec());

SyzygyTimestamp _in(Duration d) =>
    SyzygyTimestamp(DateTime.now().add(d).millisecondsSinceEpoch);

AuthToken _token({bool expired = false}) => AuthToken(
      accessToken: 'a1',
      refreshToken: 'r1',
      expiresAt: _in(Duration(hours: expired ? -1 : 1)),
    );

class _FailingStorage extends InMemoryStorageProvider {
  @override
  Future<void> set<T>(T value, StorageKey<T> key) async =>
      throw StateError('disk full');
}

void main() {
  late InMemoryStorageProvider storage;
  late FakeTransport transport;

  TokenAuthProvider provider({
    TokenRefreshConfig? config = _config,
    StorageProvider? store,
    LoggerProtocol? logger,
  }) =>
      TokenAuthProvider(
        storage: store ?? storage,
        refreshConfig: config,
        refreshClient: HttpNetworkClient(transport: transport, maxRetries: 0),
        logger: logger,
      );

  setUp(() {
    storage = InMemoryStorageProvider();
    transport = FakeTransport((_) => respond(200, {'access_token': 'a2'}));
  });

  test('the refresh token goes over https only', () async {
    for (final endpoint in [
      'http://auth.example.com/token',
      'http://localhost:8080/token',
      'http://127.0.0.1:8080/token',
    ]) {
      final auth = provider(config: TokenRefreshConfig(endpoint: endpoint))
        ..authenticate(_token());
      await expectLater(auth.refresh(), throwsA(isA<TokenRefreshFailedError>()),
          reason: endpoint);
      expect(auth.state, isA<Authenticated>());
    }
    expect(transport.requests, isEmpty);
  });

  test('refresh-form: POSTs a form-encoded grant', () async {
    final auth = provider()..authenticate(_token());
    await auth.refresh();

    final request = transport.requests.single;
    expect(request.method, NetworkMethod.post);
    expect(
        request.headers['Content-Type'], 'application/x-www-form-urlencoded');
    expect(Uri.splitQueryString(utf8.decode(request.body!)),
        {'grant_type': 'refresh_token', 'refresh_token': 'r1'});
  });

  test('sends client_id and extras, as JSON when asked', () async {
    final auth = provider(
      config: const TokenRefreshConfig(
        endpoint: 'https://auth.example.com/token',
        clientId: 'app',
        extraParameters: {'scope': 'a b', 'grant_type': 'ignored'},
        encoding: TokenRequestEncoding.json,
      ),
    )..authenticate(_token());
    await auth.refresh();

    final request = transport.requests.single;
    expect(request.headers['Content-Type'], 'application/json');
    expect(jsonDecode(utf8.decode(request.body!)), {
      'grant_type': 'refresh_token',
      'refresh_token': 'r1',
      'client_id': 'app',
      'scope': 'a b',
    });
  });

  test('refresh-keeps-token: keeps refresh token, reads string expires_in',
      () async {
    transport.handler =
        (_) => respond(200, {'access_token': 'a2', 'expires_in': '3600'});
    final auth = provider()..authenticate(_token());
    final token = await auth.refresh();
    await auth.flush();

    expect(token.accessToken, 'a2');
    expect(token.refreshToken, 'r1');
    expect(token.expiresAt, isNotNull);
    expect(auth.state, Authenticated(token));
    expect(await storage.get(_accessKey), 'a2');
    expect(await storage.get(_refreshKey), 'r1');
    expect(await storage.get(_expiresKey),
        token.expiresAt!.millisecondsSinceEpoch);
  });

  test('stores a rotated refresh token and numeric expires_in', () async {
    transport.handler = (_) => respond(
        200, {'access_token': 'a2', 'refresh_token': 'r2', 'expires_in': 60});
    final auth = provider()..authenticate(_token());
    final token = await auth.refresh();
    expect(token.refreshToken, 'r2');
    expect(token.expiresAt! > SyzygyTimestamp.now(), isTrue);
  });

  for (final status in [400, 401]) {
    test('refresh-401: HTTP $status deletes the token', () async {
      transport.handler = (_) => respond(status, {'error': 'invalid_grant'});
      final auth = provider()..authenticate(_token());

      await expectLater(
        auth.refresh(),
        throwsA(isA<TokenRefreshFailedError>()
            .having((e) => e.statusCode, 'statusCode', status)
            .having((e) => e.code, 'code', SyzygyErrorCode.unauthenticated)),
      );
      await auth.flush();
      expect(auth.state, isA<Unauthenticated>());
      expect(await storage.get(_accessKey), isNull);
      expect(await storage.get(_refreshKey), isNull);
      expect(await storage.get(_expiresKey), isNull);
    });
  }

  final keeps = <String, NetworkResponse Function()>{
    'refresh-503': () => respond(503),
    'HTTP 408': () => respond(408),
    'HTTP 429': () => respond(429),
    'HTTP 403': () => respond(403),
    'non-2xx with a token body': () => respond(500, {'access_token': 'x'}),
    'unreadable 2xx': () => respond(200, ['not', 'an', 'object']),
    '2xx without access_token': () => respond(200, {'token': 'x'}),
    'refresh-offline': () => throw const SocketException('offline'),
  };
  for (final entry in keeps.entries) {
    for (final expired in [false, true]) {
      test('${entry.key} keeps the token (expired: $expired)', () async {
        transport.handler = (_) => entry.value();
        final auth = provider()..authenticate(_token(expired: expired));

        await expectLater(
            auth.refresh(), throwsA(isA<TokenRefreshFailedError>()));
        await auth.flush();
        expect(auth.state, expired ? isA<AuthExpired>() : isA<Authenticated>());
        expect(await storage.get(_accessKey), 'a1');
      });
    }
  }

  test('refresh-single-flight: two calls, one request', () async {
    final gate = Completer<NetworkResponse>();
    transport.handler = (_) => gate.future;
    final auth = provider()..authenticate(_token());

    final first = auth.refresh();
    final second = auth.refresh();
    await pumpEventQueue();
    expect(auth.state, isA<Refreshing>());
    gate.complete(respond(200, {'access_token': 'a2'}));

    expect((await first).accessToken, 'a2');
    expect(await second, await first);
    expect(transport.requests, hasLength(1));
    await auth.refresh();
    expect(transport.requests, hasLength(2));
  });

  test('refresh-signout: the result is discarded', () async {
    final gate = Completer<NetworkResponse>();
    transport.handler = (_) => gate.future;
    final auth = provider()..authenticate(_token());

    final running = auth.refresh();
    final check = expectLater(
      running,
      throwsA(isA<SyzygyError>()
          .having((e) => e.code, 'code', SyzygyErrorCode.cancelled)),
    );
    await pumpEventQueue();
    auth.signOut();
    gate.complete(respond(200, {'access_token': 'a2'}));
    await check;
    await auth.flush();

    expect(auth.state, isA<Unauthenticated>());
    expect(await storage.get(_accessKey), isNull);
  });

  for (final status in [200, 401]) {
    test('authenticate during a refresh wins (HTTP $status)', () async {
      final gate = Completer<NetworkResponse>();
      transport.handler = (_) => gate.future;
      final auth = provider()..authenticate(_token());

      final running = auth.refresh();
      await pumpEventQueue();
      const newer = AuthToken(accessToken: 'login', refreshToken: 'r9');
      auth.authenticate(newer);
      gate.complete(respond(status, {'access_token': 'a2'}));

      expect(await running, newer);
      await auth.flush();
      expect(auth.state, const Authenticated(newer));
      expect(await storage.get(_accessKey), 'login');
    });
  }

  test('without a config or refresh token nothing changes', () async {
    for (final auth in [
      provider(config: null)..authenticate(_token()),
      provider()..authenticate(const AuthToken(accessToken: 'a1')),
      provider(store: InMemoryStorageProvider()),
    ]) {
      final before = auth.state;
      await expectLater(
          auth.refresh(), throwsA(isA<TokenRefreshNotConfiguredError>()));
      expect(auth.state, before);
      expect(await auth.refreshToken(), isFalse);
    }
    expect(transport.requests, isEmpty);
  });

  test('restore reads the whole token, and refresh waits for it', () async {
    final expiry = _in(const Duration(hours: 1));
    await storage.set('a1', _accessKey);
    await storage.set('r1', _refreshKey);
    await storage.set(expiry.millisecondsSinceEpoch, _expiresKey);

    final auth = provider();
    final refreshing = auth.refresh();
    await refreshing;
    expect(utf8.decode(transport.requests.single.body!),
        contains('refresh_token=r1'));

    await auth.flush();
    final again = provider(store: storage);
    await again.restore();
    await again.restore();
    expect(again.state.token?.accessToken, 'a2');
  });

  test('restores the 3.0.0 shape (no expiry)', () async {
    await storage.set('a1', _accessKey);
    await storage.set('r1', _refreshKey);
    final auth = provider();
    await auth.restore();
    expect(auth.state,
        const Authenticated(AuthToken(accessToken: 'a1', refreshToken: 'r1')));
  });

  test('authenticate and signOut before restore win', () async {
    await storage.set('old', _accessKey);
    final signedOut = provider()..signOut();
    await signedOut.restore();
    expect(signedOut.state, isA<Unauthenticated>());

    await storage.set('old', _accessKey);
    final auth = provider()..authenticate(const AuthToken(accessToken: 'new'));
    await auth.restore();
    await auth.flush();
    expect(auth.state.token?.accessToken, 'new');
    expect(await storage.get(_accessKey), 'new');
  });

  test('writes happen in call order', () async {
    final auth = provider()
      ..authenticate(_token())
      ..signOut();
    await auth.flush();
    expect(await storage.get(_accessKey), isNull);
  });

  test('a failed write is logged and the state stays', () async {
    final logger = RecordingLogger();
    final auth = provider(store: _FailingStorage(), logger: logger)
      ..authenticate(_token());
    await auth.flush();
    expect(auth.state, isA<Authenticated>());
    expect(logger.text, contains('storage write failed'));
  });

  test('executeWithAutoRefresh refreshes an expired token', () async {
    final auth = provider()..authenticate(_token(expired: true));
    expect((await auth.executeWithAutoRefresh()).accessToken, 'a2');
    expect((await auth.executeWithAutoRefresh()).accessToken, 'a2');
    expect(transport.requests, hasLength(1));
  });
}
