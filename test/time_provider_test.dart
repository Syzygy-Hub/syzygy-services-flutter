import 'dart:convert';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter_testing.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import 'helpers/fake_transport.dart';

void main() {
  late FixedTimeProvider clock;

  setUp(() => clock = FixedTimeProvider(const SyzygyTimestamp(1000000)));

  void advance(int ms) => clock.fixedTime =
      SyzygyTimestamp(clock.fixedTime.millisecondsSinceEpoch + ms);

  test('token expiry is set and compared with the clock', () async {
    final transport = FakeTransport(
        (request) => respond(200, {'access_token': 'a2', 'expires_in': 60}));
    final auth = TokenAuthProvider(
      storage: InMemoryStorageProvider(),
      refreshConfig:
          const TokenRefreshConfig(endpoint: 'https://auth.test/token'),
      refreshClient: HttpNetworkClient(transport: transport),
      timeProvider: clock,
    )..authenticate(const AuthToken(
        accessToken: 'a1',
        refreshToken: 'r1',
        expiresAt: SyzygyTimestamp(2000000)));
    // Long past by the system clock, not by this one.
    expect(auth.state, isA<Authenticated>());
    final api = AuthenticatedNetworkClient(
        HttpNetworkClient(transport: transport), auth, const ['api.test']);
    const request =
        NetworkRequest(url: 'https://api.test/me', method: NetworkMethod.get);
    await api.execute(request);
    expect(transport.requests, hasLength(1));

    advance(2000000);
    expect((await auth.executeWithAutoRefresh()).expiresAt,
        const SyzygyTimestamp(3060000));
    advance(61000);
    await api.execute(request);
    expect(transport.requests.map((r) => r.url), [
      request.url,
      'https://auth.test/token',
      'https://auth.test/token',
      request.url,
    ]);
  });

  test('jwtIsExpired takes the clock', () {
    final payload = base64Url.encode(utf8.encode('{"exp":2000}'));
    final jwt = 'h.$payload.s';
    expect(jwtIsExpired(jwt, timeProvider: clock), isFalse);
    advance(1000000);
    expect(jwtIsExpired(jwt, timeProvider: clock), isTrue);
  });

  test('remote config age follows the clock', () async {
    final transport = FakeTransport((_) => respond(200, {'n': 1}));
    final config = NetworkRemoteConfigProvider(
      client: HttpNetworkClient(transport: transport),
      configUrl: 'https://c.test',
      cacheTtlSeconds: 10,
      timeProvider: clock,
    );
    await config.fetch();
    expect(config.lastFetchTime, const SyzygyTimestamp(1000000));
    advance(9999);
    await config.fetch();
    expect(transport.requests, hasLength(1));
    advance(1);
    await config.fetch();
    expect(transport.requests, hasLength(2));
  });

  test('test doubles and breadcrumbs are stamped by the clock', () async {
    final config = InMemoryRemoteConfigProvider(timeProvider: clock);
    await config.fetch();
    expect(config.lastFetchTime, clock.now());

    final reporter = InMemoryCrashReporter(timeProvider: clock)
      ..leaveBreadcrumb('x');
    expect(reporter.breadcrumbs.single.timestampMs, 1000000);
    final console = ConsoleCrashReporter(timeProvider: clock)
      ..leaveBreadcrumb('x');
    expect(console.breadcrumbs.single.timestampMs, 1000000);
    expect(Breadcrumb(message: 'x', timeProvider: clock).timestampMs, 1000000);

    final analytics = InMemoryAnalyticsProvider(timeProvider: clock)
      ..trackScreen('home');
    expect(analytics.events.single.timestamp, clock.now());
    final lines = <String>[];
    ConsoleAnalyticsProvider(logger: lines.add, timeProvider: clock)
        .trackScreen('home');
    expect(lines.single, endsWith('ts=1000000'));
  });

  test('network logs measure elapsed time with the clock', () async {
    final logger = RecordingLogger();
    final client = HttpNetworkClient(
      transport: FakeTransport((_) {
        advance(250);
        return respond(200);
      }),
      logger: logger,
      timeProvider: clock,
    );
    await client.get('https://a.test');
    expect(logger.text, contains('elapsed_ms: 250'));
  });
}
