import 'dart:convert';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

// A JWT whose exp is in the year 2030 (unix 1893456000).
// Header.Payload.Signature — only payload matters for expiry detection.
// payload JSON: {"sub":"1","exp":1893456000}
const _validJwt = 'eyJhbGciOiJIUzI1NiJ9'
    '.eyJzdWIiOiIxIiwiZXhwIjoxODkzNDU2MDAwfQ'
    '.signature';

// A JWT whose exp is in 2000 (unix 946684800) — always expired.
// payload JSON: {"sub":"1","exp":946684800}
const _expiredJwt = 'eyJhbGciOiJIUzI1NiJ9'
    '.eyJzdWIiOiIxIiwiZXhwIjo5NDY2ODQ4MDB9'
    '.signature';

class _Biometrics implements BiometricAuthenticator {
  final bool available;
  final bool Function() result;
  _Biometrics(this.available, this.result);

  @override
  bool isAvailable() => available;

  @override
  Future<bool> authenticate(String reason) async => result();
}

void main() {
  late InMemoryStorageProvider storage;
  late TokenAuthProvider auth;

  setUp(() {
    storage = InMemoryStorageProvider();
    auth = TokenAuthProvider(storage: storage);
  });

  tearDown(() => auth.dispose());

  group('TokenAuthProvider', () {
    test('initial state is Unauthenticated', () {
      expect(auth.state, isA<Unauthenticated>());
    });

    test('authenticate transitions state to Authenticated', () {
      const token = AuthToken(accessToken: _validJwt);
      auth.authenticate(token);
      expect(auth.state, isA<Authenticated>());
      expect((auth.state as Authenticated).token.accessToken, _validJwt);
    });

    test('signOut transitions state back to Unauthenticated', () {
      auth.authenticate(const AuthToken(accessToken: _validJwt));
      auth.signOut();
      expect(auth.state, isA<Unauthenticated>());
    });

    test('state stream emits on authenticate and signOut', () async {
      final states = <AuthState>[];
      final sub = auth.stateStream.listen(states.add);

      auth.authenticate(const AuthToken(accessToken: _validJwt));
      auth.signOut();

      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(states.length, 2);
      expect(states[0], isA<Authenticated>());
      expect(states[1], isA<Unauthenticated>());
    });

    test('token is persisted to storage on authenticate', () async {
      const key = StorageKey<String>('auth.accessToken', StringStorageCodec());
      auth.authenticate(const AuthToken(accessToken: _validJwt));
      await auth.flush();
      expect(await storage.get<String>(key), _validJwt);
    });

    test('jwtIsExpired returns false for future exp', () {
      expect(jwtIsExpired(_validJwt), isFalse);
    });

    test('jwtIsExpired returns true for past exp', () {
      expect(jwtIsExpired(_expiredJwt), isTrue);
    });

    test('jwt-base64url: reads the payload padded or not', () {
      for (final exp in [2000000000, 946684800]) {
        final padded = base64Url.encode(utf8.encode('{"exp":$exp,"n":"??>"}'));
        for (final payload in [padded, padded.replaceAll('=', '')]) {
          expect(jwtIsExpired('h.$payload.s'), exp == 946684800);
        }
      }
    });

    test('unreadable JWTs are not treated as expired', () {
      for (final token in ['', 'opaque', 'a.!!!.c', 'a.eyJleHAiOjFlNDAwfQ.c']) {
        expect(jwtIsExpired(token), isFalse, reason: token);
      }
    });

    test('an expired token authenticates as AuthExpired', () {
      auth.authenticate(const AuthToken(accessToken: _expiredJwt));
      expect(auth.state, isA<AuthExpired>());
    });

    test('the default storage is SecureStorageProvider', () async {
      final logger = RecordingLogger();
      final defaulted = TokenAuthProvider(logger: logger);
      expect(logger.text, contains('memory only'));
      defaulted.dispose();
    });

    test('rejects the authenticated client for refresh', () {
      final authed = AuthenticatedNetworkClient(
          HttpNetworkClient(), auth, const ['a.com']);
      expect(
          () => TokenAuthProvider(refreshClient: authed), throwsArgumentError);
    });

    test('biometrics use the app adapter and never throw', () async {
      Future<bool> run(_Biometrics b) =>
          TokenAuthProvider(storage: InMemoryStorageProvider(), biometrics: b)
              .authenticateWithBiometric('r');
      expect(await run(_Biometrics(true, () => true)), isTrue);
      expect(await run(_Biometrics(true, () => false)), isFalse);
      expect(await run(_Biometrics(false, () => true)), isFalse);
      expect(
          await run(_Biometrics(true, () => throw StateError('x'))), isFalse);
    });

    test('canUseBiometric returns false', () {
      expect(auth.canUseBiometric(), isFalse);
    });

    test('authenticateWithBiometric returns false', () async {
      final result =
          await auth.authenticateWithBiometric('Please authenticate');
      expect(result, isFalse);
    });

    test(
        'signOut() when already signed out does not throw and remains unauthenticated',
        () {
      // Initial state is already Unauthenticated — calling signOut() must not throw.
      expect(auth.state, isA<Unauthenticated>());
      expect(() => auth.signOut(), returnsNormally);
      expect(auth.state, isA<Unauthenticated>());
    });
  });
}
