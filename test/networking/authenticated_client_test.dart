import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

void main() {
  late FakeTransport api;
  late FakeTransport tokens;
  late TokenAuthProvider auth;

  AuthenticatedNetworkClient client(List<String> allowed) =>
      AuthenticatedNetworkClient(
        HttpNetworkClient(transport: api, maxRetries: 0),
        auth,
        allowed,
      );

  Future<NetworkResponse> send(
    String url, {
    List<String> allowed = const ['api.example.com'],
    NetworkMethod method = NetworkMethod.get,
    Map<String, String> headers = const {},
  }) =>
      client(allowed)
          .execute(NetworkRequest(url: url, method: method, headers: headers));

  String? bearer(NetworkRequest r) => r.headers['Authorization'];

  setUp(() {
    api = FakeTransport((_) => respond(200));
    tokens = FakeTransport((_) => respond(200, {'access_token': 'a2'}));
    auth = TokenAuthProvider(
      storage: InMemoryStorageProvider(),
      refreshConfig:
          const TokenRefreshConfig(endpoint: 'https://auth.example.com/t'),
      refreshClient: HttpNetworkClient(transport: tokens, maxRetries: 0),
    )..authenticate(const AuthToken(accessToken: 'a1', refreshToken: 'r1'));
  });

  final cases = <String, (String, List<String>, bool)>{
    'authz-allowed': ('https://api.example.com/x', ['api.example.com'], true),
    'authz-other': ('https://evil.test/x', ['api.example.com'], false),
    'authz-http': ('http://api.example.com/x', ['api.example.com'], false),
    'http to localhost': ('http://localhost:8080/x', ['localhost'], false),
    'http to 127.0.0.1': ('http://127.0.0.1:8080/x', ['127.0.0.1'], false),
    'authz-wildcard': ('https://example.com/x', ['*.example.com'], false),
    'authz-suffix': ('https://badexample.com/x', ['*.example.com'], false),
    'subdomain': ('https://a.b.Example.com/x', ['*.example.com'], true),
    'userinfo trick': (
      'https://api.example.com@evil.test/x',
      ['api.example.com'],
      false
    ),
  };
  for (final c in cases.entries) {
    test(c.key, () async {
      await send(c.value.$1, allowed: c.value.$2);
      expect(bearer(api.requests.single), c.value.$3 ? 'Bearer a1' : null);
    });
  }

  test('never overwrites a caller Authorization header', () async {
    api.handler = (_) => respond(401);
    await expectLater(
      send('https://api.example.com/x', headers: {'authorization': 'Basic z'}),
      throwsA(isA<HttpNetworkError>()),
    );
    expect(api.requests.single.headers, {'authorization': 'Basic z'});
    expect(tokens.requests, isEmpty);
  });

  test('authz-401: one refresh, one resend, then the 401 is thrown', () async {
    api.handler = (_) => respond(401);
    await expectLater(
      send('https://api.example.com/x', method: NetworkMethod.post),
      throwsA(isA<HttpNetworkError>()
          .having((e) => e.statusCode, 'statusCode', 401)),
    );
    expect(api.requests.map(bearer), ['Bearer a1', 'Bearer a2']);
    expect(tokens.requests, hasLength(1));
  });

  test('a failed refresh throws the original 401', () async {
    api.handler = (_) => respond(401, {'from': 'api'});
    tokens.handler = (_) => respond(503);
    await expectLater(
      send('https://api.example.com/x'),
      throwsA(isA<HttpNetworkError>()
          .having((e) => e.statusCode, 'statusCode', 401)),
    );
    expect(api.requests, hasLength(1));
  });

  test('uses a token that already changed, without refreshing', () async {
    api.handler = (r) {
      if (bearer(r) == 'Bearer a1') {
        auth.authenticate(
            const AuthToken(accessToken: 'b1', refreshToken: 'r'));
        return respond(401);
      }
      return respond(200);
    };
    await send('https://api.example.com/x');
    expect(api.requests.map(bearer), ['Bearer a1', 'Bearer b1']);
    expect(tokens.requests, isEmpty);
  });

  test('refreshes an expired token before sending', () async {
    auth.authenticate(const AuthToken(
      accessToken: 'old',
      refreshToken: 'r1',
      expiresAt: SyzygyTimestamp(0),
    ));
    await send('https://api.example.com/x');
    expect(api.requests.map(bearer), ['Bearer a2']);
  });

  test('signed out: sends without a header', () async {
    auth.signOut();
    await send('https://api.example.com/x');
    expect(bearer(api.requests.single), isNull);
  });

  test('the header does not follow a redirect to another host', () async {
    api.handler = (r) => r.url.startsWith('https://api.')
        ? respond(302, null, {'location': 'https://evil.test/y'})
        : respond(200);
    await send('https://api.example.com/x');
    expect(api.requests.map(bearer), ['Bearer a1', null]);
  });

  test('dispose() stops this client but not the base', () async {
    final base = HttpNetworkClient(transport: api);
    final authed =
        AuthenticatedNetworkClient(base, auth, const ['api.example.com'])
          ..dispose();
    await expectLater(
      authed.execute(const NetworkRequest(
          url: 'https://api.example.com', method: NetworkMethod.get)),
      throwsA(isA<FoundationCancelledError>()),
    );
    await base.get('https://api.example.com');
  });
}
