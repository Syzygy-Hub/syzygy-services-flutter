import 'dart:async';
import 'dart:io';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

const _on = ConnectivityState.connected;
const _off = ConnectivityState.disconnected;
const _unknown = ConnectivityState.unknown;

void main() {
  group('ReportedConnectivityProvider', () {
    test('starts unknown and tells listeners only on a change', () async {
      final provider = ReportedConnectivityProvider();
      final seen = <ConnectivityState>[];
      expect(provider, isA<ConnectivityProvider>());
      expect(provider.state, _unknown);
      expect(provider.isConnected, isFalse);
      provider.stateStream.listen(seen.add);
      provider
        ..report(_unknown)
        ..report(_on)
        ..report(_on)
        ..report(_off);
      await pumpEventQueue();
      expect(seen, [_unknown, _on, _off]);
    });

    test('a new listener gets the current state', () async {
      final provider = ReportedConnectivityProvider()..report(_on);
      final first = <ConnectivityState>[];
      final second = <ConnectivityState>[];
      final subscription = provider.stateStream.listen(first.add);
      provider.stateStream.listen(second.add);
      await pumpEventQueue();
      await subscription.cancel();
      provider.report(_off);
      await pumpEventQueue();
      expect(first, [_on]);
      expect(second, [_on, _off]);
    });

    test('emits nothing after dispose, which may run twice', () async {
      final provider = ReportedConnectivityProvider();
      final seen = <ConnectivityState>[];
      var done = false;
      provider.stateStream.listen(seen.add, onDone: () => done = true);
      await pumpEventQueue();
      provider
        ..dispose()
        ..dispose()
        ..report(_on);
      await pumpEventQueue();
      expect(seen, [_unknown]);
      expect(done, isTrue);
      expect(provider.state, _unknown);
      expect(await provider.stateStream.toList(), isEmpty);
    });
  });

  group('PollingConnectivityProvider', () {
    test('checks at once; false and a throw are disconnected', () async {
      var answer = () => true;
      final provider = PollingConnectivityProvider(() => answer());
      addTearDown(provider.dispose);
      final seen = <ConnectivityState>[];
      provider.stateStream.listen(seen.add);
      await provider.refresh();
      answer = () => false;
      await provider.refresh();
      answer = () => true;
      await provider.refresh();
      answer = () => throw StateError('no');
      await provider.refresh();
      await pumpEventQueue();
      expect(seen, [_unknown, _on, _off, _on, _off]);
    });

    test('never runs two checks at a time', () async {
      var calls = 0;
      final gate = Completer<bool>();
      final provider = PollingConnectivityProvider(() {
        calls++;
        return gate.future;
      });
      addTearDown(provider.dispose);
      final a = provider.refresh();
      final b = provider.refresh();
      expect(calls, 1);
      expect(provider.state, _unknown);
      gate.complete(true);
      await Future.wait([a, b]);
      expect(provider.state, _on);
    });

    test('the interval is 30 s by default and at least 1 s', () {
      final defaulted = PollingConnectivityProvider(() => true);
      final short =
          PollingConnectivityProvider(() => true, interval: Duration.zero);
      addTearDown(defaulted.dispose);
      addTearDown(short.dispose);
      expect(defaulted.interval, const Duration(seconds: 30));
      expect(short.interval, const Duration(seconds: 1));
    });

    test('checks again after the interval, and not after dispose', () async {
      var calls = 0;
      final provider = PollingConnectivityProvider(() {
        calls++;
        return true;
      }, interval: const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(calls, 2);
      provider
        ..dispose()
        ..dispose();
      await provider.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(calls, 2);
    });

    test('refresh() restarts the wait', () async {
      var calls = 0;
      final provider = PollingConnectivityProvider(() {
        calls++;
        return true;
      }, interval: const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await provider.refresh();
      expect(calls, 2);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(calls, 2); // The first wait would have ended at 1 s.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(calls, 3);
      provider.dispose();
    });

    test('a check that finishes after dispose changes nothing', () async {
      final gate = Completer<bool>();
      final provider = PollingConnectivityProvider(() => gate.future);
      final running = provider.refresh();
      provider.dispose();
      gate.complete(true);
      await running;
      expect(provider.state, _unknown);
    });
  });

  group('urlConnectivityCheck', () {
    test('a redirect status is online', () async {
      final transport = FakeTransport((_) => respond(302));
      expect(
          await urlConnectivityCheck('https://a.test', transport: transport)(),
          isTrue);
      expect(transport.requests, hasLength(1));
    });

    test('sends HEAD; any status is true', () async {
      final transport = FakeTransport((_) => respond(503));
      final check =
          urlConnectivityCheck('https://a.test/ping', transport: transport);
      expect(await check(), isTrue);
      expect(transport.requests.single.method, NetworkMethod.head);
      expect(transport.requests.single.url, 'https://a.test/ping');
      expect(transport.closed, isFalse);
    });

    test('a transport failure is false', () async {
      final check = urlConnectivityCheck('https://a.test',
          transport:
              FakeTransport((_) => throw const SocketException('offline')));
      expect(await check(), isFalse);
    });

    test('no answer within 5 s is false', () async {
      final never = Completer<NetworkResponse>();
      final check = urlConnectivityCheck('https://a.test',
          transport: FakeTransport((_) => never.future));
      final watch = Stopwatch()..start();
      expect(await check(), isFalse);
      expect(watch.elapsed.inSeconds, inInclusiveRange(4, 6));
    });

    test('the default transport reaches a local server', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response.statusCode = 404;
        request.response.close();
      });
      final url = 'http://127.0.0.1:${server.port}/';
      expect(await urlConnectivityCheck(url)(), isTrue);
      await server.close(force: true);
      expect(await urlConnectivityCheck(url)(), isFalse);
      expect(await urlConnectivityCheck('not a url')(), isFalse);
    });
  });
}
