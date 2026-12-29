import 'dart:async';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

const _accessKey = StorageKey<String>('auth.accessToken', StringStorageCodec());
const _token = AuthToken(accessToken: 'a1', refreshToken: 'r1');

/// Holds back every write and removal until [open] completes.
class _SlowStorage extends InMemoryStorageProvider {
  Completer<void> open = Completer<void>()..complete();

  @override
  Future<void> set<T>(T value, StorageKey<T> key) async {
    await open.future;
    await super.set(value, key);
  }

  @override
  Future<void> remove<T>(StorageKey<T> key) async {
    await open.future;
    await super.remove(key);
  }
}

class _FailingStorage extends InMemoryStorageProvider {
  @override
  Future<void> set<T>(T value, StorageKey<T> key) async =>
      throw StateError('could not write $value');
}

void main() {
  late _SlowStorage storage;
  var status = 200;

  setUp(() {
    storage = _SlowStorage();
    status = 200;
  });

  TokenAuthProvider provider(
          {StorageProvider? store, LoggerProtocol? logger}) =>
      TokenAuthProvider(
        storage: store ?? storage,
        refreshConfig:
            const TokenRefreshConfig(endpoint: 'https://auth.test/token'),
        refreshClient: HttpNetworkClient(
          transport:
              FakeTransport((_) => respond(status, {'access_token': 'a2'})),
          maxRetries: 0,
        ),
        logger: logger,
      );

  Future<TokenAuthProvider> signedIn() async {
    final auth = provider()..authenticate(_token);
    await auth.flush();
    storage.open = Completer<void>();
    return auth;
  }

  test('refresh returns only after the new token is written', () async {
    final auth = await signedIn();
    var returned = false;
    final refresh = auth.refresh()..then((_) => returned = true);
    await pumpEventQueue();
    expect(returned, isFalse);
    storage.open.complete();
    expect((await refresh).accessToken, 'a2');
    expect(await storage.get(_accessKey), 'a2');
  });

  test('a rejection is thrown only after the token is removed', () async {
    final auth = await signedIn();
    status = 401;
    var finished = false;
    final refresh = auth.refresh();
    final check = expectLater(refresh, throwsA(isA<TokenRefreshFailedError>()));
    unawaited(refresh.then<void>((_) {}, onError: (Object _) {
      finished = true;
    }));
    await pumpEventQueue();
    expect(finished, isFalse);
    storage.open.complete();
    await check;
    expect(await storage.get(_accessKey), isNull);
  });

  group('while a rejected refresh removes the old token', () {
    const newer = AuthToken(accessToken: 'a9', refreshToken: 'r9');

    test('a sign-in returns the new token; a later call does not join',
        () async {
      final auth = await signedIn();
      status = 401;
      final first = auth.refresh();
      await pumpEventQueue();
      expect(auth.state, isA<Unauthenticated>());
      auth.authenticate(newer);
      status = 200; // The refresh of the new token is accepted.
      final second = auth.refresh();
      expect(identical(first, second), isFalse);
      storage.open.complete();
      expect((await second).accessToken, 'a2');
      expect((await first).accessToken, isIn(['a9', 'a2']));
      expect(await storage.get(_accessKey), 'a2');
    });

    test('a second call joins and gets the rejection', () async {
      final auth = await signedIn();
      status = 401;
      final first = auth.refresh();
      final check = expectLater(first, throwsA(isA<TokenRefreshFailedError>()));
      await pumpEventQueue();
      expect(identical(first, auth.refresh()), isTrue);
      storage.open.complete();
      await check;
    });

    test('a later sign-in starts its own refresh again', () async {
      final auth = await signedIn();
      status = 401;
      final first = auth.refresh();
      final check = expectLater(first, throwsA(isA<TokenRefreshFailedError>()));
      storage.open.complete();
      await check;
      status = 200;
      auth.authenticate(newer);
      expect((await auth.refresh()).accessToken, 'a2');
    });
  });

  test('sign-out then sign-in during a refresh returns the newer token',
      () async {
    final auth = await signedIn();
    final refresh = auth.refresh();
    auth
      ..signOut()
      ..authenticate(const AuthToken(accessToken: 'a9', refreshToken: 'r9'));
    storage.open.complete();
    expect((await refresh).accessToken, 'a9');
  });

  test('sign-out during the write wins', () async {
    final auth = await signedIn();
    final refresh = auth.refresh();
    final check =
        expectLater(refresh, throwsA(isA<FoundationCancelledError>()));
    await pumpEventQueue();
    auth.signOut();
    storage.open.complete();
    await check;
    await auth.flush();
    expect(auth.state, isA<Unauthenticated>());
    expect(await storage.get(_accessKey), isNull);
  });

  test('a failed write is logged without values; the token returns', () async {
    final logger = RecordingLogger();
    final auth = provider(store: _FailingStorage(), logger: logger)
      ..authenticate(_token);
    expect((await auth.refresh()).accessToken, 'a2');
    expect(logger.text, contains('storage write failed'));
    for (final value in ['a1', 'a2', 'r1', 'could not write']) {
      expect(logger.text, isNot(contains(value)));
    }
    expect(logger.entries.map((e) => e.error), everyElement(isNull));
  });
}
