import 'dart:async';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:test/test.dart';

import '../helpers/fake_transport.dart';

final _cancelled = throwsA(isA<HttpNetworkError>()
    .having((e) => e.code, 'code', SyzygyErrorCode.cancelled));

void main() {
  group('HttpNetworkClient.dispose()', () {
    test('is idempotent', () {
      final client = HttpNetworkClient();
      expect(client.dispose, returnsNormally);
      expect(client.dispose, returnsNormally);
    });

    test('execute afterwards throws cancelled', () async {
      final client = HttpNetworkClient()..dispose();
      await expectLater(client.get('http://127.0.0.1:1/'), _cancelled);
    });

    test('cancels in-flight requests and does not close an app transport',
        () async {
      final transport =
          FakeTransport((_) => Completer<NetworkResponse>().future);
      final client = HttpNetworkClient(transport: transport);
      final pending =
          expectLater(client.get('https://example.com'), _cancelled);
      await pumpEventQueue();
      client.dispose();
      await pending;
      expect(transport.closed, isFalse);
      expect(transport.requests, hasLength(1));
    });

    test('ends a backoff wait', () async {
      final client = HttpNetworkClient(
        transport: FakeTransport((_) => respond(503)),
        backoffClock: (_) => Completer<void>().future,
      );
      final pending =
          expectLater(client.get('https://example.com'), _cancelled);
      await pumpEventQueue();
      client.dispose();
      await pending;
    });
  });
}
