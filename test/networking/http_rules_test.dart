import 'dart:io';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

/// Replaces the request object, as an interceptor may.
class _Copying implements RequestInterceptor {
  @override
  Future<NetworkRequest> intercept(NetworkRequest request) async =>
      NetworkRequest(
        url: request.url,
        method: request.method,
        headers: request.headers,
        body: request.body,
      );
}

/// Connects https addresses to the plain test servers.
class _PlainSockets extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory =
            (uri, _, __) => Socket.startConnect(uri.host, uri.port);
}

void main() {
  const url = 'https://api.example.com/x';

  Future<(int, String)> run(
    NetworkMethod method,
    int status, {
    int maxRetries = 3,
    Map<String, String> headers = const {},
  }) async {
    final transport = FakeTransport((_) => respond(status));
    final client = HttpNetworkClient(
      transport: transport,
      maxRetries: maxRetries,
      backoffClock: RecordingBackoffClock().call,
    );
    try {
      await client
          .execute(NetworkRequest(url: url, method: method, headers: headers));
      fail('must throw');
    } on HttpNetworkError catch (e) {
      return (transport.requests.length, e.code.rawValue);
    }
  }

  test('retry-get, retry-post, retry-post-key, retry-zero', () async {
    expect((await run(NetworkMethod.get, 503)).$1, 4);
    expect((await run(NetworkMethod.post, 503)).$1, 1);
    expect((await run(NetworkMethod.patch, 503)).$1, 1);
    expect(
        (await run(NetworkMethod.post, 503,
                maxRetries: 1, headers: {'idempotency-KEY': 'k'}))
            .$1,
        2);
    expect((await run(NetworkMethod.get, 503, maxRetries: 0)).$1, 1);
  });

  test('retries only the listed statuses, for idempotent methods', () async {
    for (final method in [
      NetworkMethod.head,
      NetworkMethod.put,
      NetworkMethod.delete,
    ]) {
      expect((await run(method, 503)).$1, 4);
    }
    for (final status in [408, 429, 500, 502, 503, 504]) {
      expect((await run(NetworkMethod.get, status)).$1, 4, reason: '$status');
    }
  });

  test('error codes: retry-501, http-422 and friends', () async {
    final expected = {
      501: 'server_error_501',
      422: 'client_error_422',
      401: 'unauthenticated',
      403: 'forbidden',
      404: 'not_found',
      302: 'redirect_302',
    };
    for (final e in expected.entries) {
      expect(await run(NetworkMethod.get, e.key), (1, e.value));
    }
  });

  test('a numeric Retry-After replaces the backoff, capped at 8 s', () async {
    var after = '2';
    final clock = RecordingBackoffClock();
    final client = HttpNetworkClient(
      transport:
          FakeTransport((_) => respond(429, null, {'retry-after': after})),
      maxRetries: 1,
      backoffClock: clock.call,
    );
    await expectLater(client.get(url), throwsA(isA<HttpNetworkError>()));
    after = '120';
    await expectLater(client.get(url), throwsA(isA<HttpNetworkError>()));
    after = 'Wed, 21 Oct 2026 07:28:00 GMT';
    await expectLater(client.get(url), throwsA(isA<HttpNetworkError>()));
    expect(clock.durations.take(2),
        const [Duration(seconds: 2), Duration(seconds: 8)]);
    expect(clock.durations[2].inMilliseconds, lessThanOrEqualTo(500));
  });

  test('cancellation from a transport is not retried or converted', () async {
    final transport = FakeTransport(
        (_) => throw const FoundationCancelledError(message: 'app cancelled'));
    await expectLater(HttpNetworkClient(transport: transport).get(url),
        throwsA(isA<FoundationCancelledError>()));
    expect(transport.requests, hasLength(1));
  });

  group('real sockets', () {
    late HttpServer server;
    late HttpServer other;
    final seen = <HttpHeaders>[];
    late void Function(HttpRequest request) handle;

    String base(HttpServer s) => 'http://127.0.0.1:${s.port}';

    // Refresh needs an https address; [_PlainSockets] connects it without TLS.
    String secure(HttpServer s) => 'https://127.0.0.1:${s.port}';

    setUp(() async {
      HttpOverrides.global = _PlainSockets();
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) => handle(r));
      other.listen((r) {
        seen.add(r.headers);
        r.response.close();
      });
    });

    tearDown(() async {
      HttpOverrides.global = null;
      await server.close(force: true);
      await other.close(force: true);
    });

    test('sends method, headers and body, and reads an empty reply', () async {
      late String body;
      late HttpRequest received;
      handle = (r) async {
        received = r;
        body = String.fromCharCodes(
            await r.fold<List<int>>([], (a, b) => a..addAll(b)));
        r.response.statusCode = 204;
        await r.response.close();
      };
      final response = await HttpNetworkClient().execute(NetworkRequest(
        url: '${base(server)}/p',
        method: NetworkMethod.post,
        headers: const {'x-a': '1'},
        body: Uint8List.fromList('abc'.codeUnits),
      ));
      expect(response.statusCode, 204);
      expect(response.data, isEmpty);
      expect(received.method, 'POST');
      expect(received.headers.value('x-a'), '1');
      expect(received.contentLength, 3);
      expect(body, 'abc');
    });

    test('a cross-origin redirect loses credentials', () async {
      handle = (r) {
        r.response
          ..statusCode = 302
          ..headers.set('location', '${base(other)}/there')
          ..close();
      };
      await HttpNetworkClient().get('${base(server)}/here', headers: {
        'Authorization': 'Bearer t',
        'Cookie': 'c=1',
        'X-API-Key': 'k',
        'X-Auth-Token': 'a',
        'x-keep': 'y',
      });
      expect(seen.single.value('authorization'), isNull);
      expect(seen.single.value('cookie'), isNull);
      expect(seen.single.value('x-api-key'), isNull);
      expect(seen.single.value('x-auth-token'), isNull);
      expect(seen.single.value('x-keep'), 'y');
    });

    test('a same-origin redirect keeps them', () async {
      String? auth;
      handle = (r) {
        if (r.uri.path == '/here') {
          r.response
            ..statusCode = 307
            ..headers.set('location', '/there')
            ..close();
        } else {
          auth = r.headers.value('authorization');
          r.response.close();
        }
      };
      await HttpNetworkClient()
          .get('${base(server)}/here', headers: {'Authorization': 'Bearer t'});
      expect(auth, 'Bearer t');
    });

    Future<void> expectTimeout() => expectLater(
          HttpNetworkClient(maxRetries: 0).execute(NetworkRequest(
            url: base(server),
            method: NetworkMethod.get,
            timeoutSeconds: 0.3,
          )),
          throwsA(isA<HttpNetworkError>()
              .having((e) => e.code, 'code', SyzygyErrorCode.timeout)),
        );

    test('the timeout covers the headers', () async {
      handle = (_) {};
      await expectTimeout();
    });

    test('the timeout covers a stalled body', () async {
      handle = (r) async {
        r.response
          ..contentLength = 100
          ..add([1, 2, 3]);
        await r.response.flush();
      };
      await expectTimeout();
    });

    test('a connection dropped mid-body fails instead of hanging', () async {
      handle = (r) async {
        r.response.contentLength = 100;
        final socket = await r.response.detachSocket();
        socket.add([1, 2, 3]);
        await socket.flush();
        socket.destroy();
      };
      await expectLater(
        HttpNetworkClient(maxRetries: 0).get(base(server)),
        throwsA(isA<HttpNetworkError>()
            .having((e) => e.code, 'code', SyzygyErrorCode.networkUnavailable)),
      );
    });

    test('dispose() does not close an app HttpClient', () async {
      handle = (r) => r.response.close();
      final http = HttpClient();
      HttpNetworkClient(client: http).dispose();
      final response = await HttpNetworkClient(client: http).get(base(server));
      expect(response.statusCode, 200);
      http.close();
    });

    for (final status in [301, 302, 303, 307, 308]) {
      for (final appClient in [false, true]) {
        test(
            'refresh never follows a $status (app client: $appClient), '
            'and keeps the token', () async {
          handle = (r) {
            r.response
              ..statusCode = status
              ..headers.set('location', '${base(other)}/steal')
              ..close();
          };
          final storage = InMemoryStorageProvider();
          final auth = TokenAuthProvider(
            storage: storage,
            refreshClient: appClient
                ? HttpNetworkClient(interceptors: [_Copying()])
                : null,
            refreshConfig:
                TokenRefreshConfig(endpoint: '${secure(server)}/token'),
          )..authenticate(
              const AuthToken(accessToken: 'a1', refreshToken: 'r1'));

          await expectLater(
            auth.refresh(),
            throwsA(isA<TokenRefreshFailedError>()
                .having((e) => e.code.rawValue, 'code', 'redirect_$status')),
          );
          await auth.flush();
          expect(seen, isEmpty);
          expect(auth.state, isA<Authenticated>());
          expect(
              await storage.get(const StorageKey<String>(
                  'auth.refreshToken', StringStorageCodec())),
              'r1');
          auth.dispose();
        });
      }
    }

    test('token refresh sends the form over the wire', () async {
      late String contentType;
      late String body;
      handle = (r) async {
        contentType = r.headers.contentType!.mimeType;
        body = String.fromCharCodes(
            await r.fold<List<int>>([], (a, b) => a..addAll(b)));
        r.response
          ..write('{"access_token":"a2"}')
          ..close();
      };
      final auth = TokenAuthProvider(
        storage: InMemoryStorageProvider(),
        refreshConfig: TokenRefreshConfig(endpoint: '${secure(server)}/token'),
      )..authenticate(
          const AuthToken(accessToken: 'a1', refreshToken: 'r 1&x'));
      expect((await auth.refresh()).accessToken, 'a2');
      expect(contentType, 'application/x-www-form-urlencoded');
      expect(body, 'grant_type=refresh_token&refresh_token=r+1%26x');
      auth.dispose();
    });
  });
}
