import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:test/test.dart';

import '../helpers/fake_http_client.dart';

// ---------------------------------------------------------------------------
// Minimal recording logger
// ---------------------------------------------------------------------------

class _RecordingLogger extends LoggerProtocol {
  final List<LogEntry> entries = [];

  @override
  void log(LogEntry entry) => entries.add(entry);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('HttpNetworkClient logging', () {
    test('null logger produces no overhead — no entries logged on success',
        () async {
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: [65]),
        maxRetries: 0,
        // logger is null by default
      );
      await client.execute(const NetworkRequest(
          url: 'https://x.com', method: NetworkMethod.get));
      // Test simply verifies there is no exception and we can construct without logger.
    });

    test('logger receives info entries for request and response on success',
        () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: [1, 2, 3]),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
          url: 'https://example.com/api', method: NetworkMethod.get));

      final messages = logger.entries.map((e) => e.message).toList();
      // Expect a request log and a response log.
      expect(
          messages.any((m) =>
              m.contains('GET') && m.contains('https://example.com/api')),
          isTrue,
          reason: 'request should be logged');
      expect(
          messages.any((m) =>
              m.contains('200') && m.contains('https://example.com/api')),
          isTrue,
          reason: 'response should be logged');
    });

    test('Authorization header is excluded from request log', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: []),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
        url: 'https://example.com/secure',
        method: NetworkMethod.get,
        headers: {'Authorization': 'Bearer secret-token', 'X-Custom': 'value'},
      ));

      final requestLogs =
          logger.entries.where((e) => e.message.contains('GET')).toList();
      expect(requestLogs, isNotEmpty);
      for (final entry in requestLogs) {
        // Neither the message nor metadata should expose the Authorization value.
        final allText = '${entry.message} ${entry.metadata}';
        expect(allText, isNot(contains('secret-token')));
        expect(allText, isNot(contains('Authorization: Bearer')));
      }
    });

    test('logger receives error entry on server error (5xx)', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 500, body: []),
        maxRetries: 0,
        logger: logger,
      );

      await expectLater(
        () => client.execute(const NetworkRequest(
            url: 'https://example.com/fail', method: NetworkMethod.post)),
        throwsA(isA<HttpNetworkError>()),
      );

      expect(logger.entries.any((e) => e.level == LogLevel.error), isTrue,
          reason: 'an error-level log entry should be emitted on 5xx');
    });

    // HI-07: case-insensitive header redaction
    test('lowercase authorization header value is redacted from log', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: []),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
        url: 'https://example.com/api',
        method: NetworkMethod.get,
        headers: {'authorization': 'Bearer lowercase-secret'},
      ));
      final allText =
          logger.entries.map((e) => '${e.message} ${e.metadata}').join(' ');
      expect(allText, isNot(contains('lowercase-secret')));
    });

    test('cookie header value is redacted from log', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: []),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
        url: 'https://example.com/api',
        method: NetworkMethod.get,
        headers: {'cookie': 'session=abc123'},
      ));
      final allText =
          logger.entries.map((e) => '${e.message} ${e.metadata}').join(' ');
      expect(allText, isNot(contains('abc123')));
    });

    test('x-api-key header value is redacted from log', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: []),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
        url: 'https://example.com/api',
        method: NetworkMethod.get,
        headers: {'x-api-key': 'my-secret-key'},
      ));
      final allText =
          logger.entries.map((e) => '${e.message} ${e.metadata}').join(' ');
      expect(allText, isNot(contains('my-secret-key')));
    });

    test('X-Custom-Header value is NOT redacted from log', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: []),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
        url: 'https://example.com/api',
        method: NetworkMethod.get,
        headers: {'X-Custom-Header': 'visible-value'},
      ));
      final allText =
          logger.entries.map((e) => '${e.message} ${e.metadata}').join(' ');
      expect(allText, contains('visible-value'));
    });

    test('body_size metadata is present in response log', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 200, body: [10, 20, 30]),
        maxRetries: 0,
        logger: logger,
      );
      await client.execute(const NetworkRequest(
          url: 'https://example.com', method: NetworkMethod.get));

      final responseLogs =
          logger.entries.where((e) => e.message.contains('200')).toList();
      expect(responseLogs, isNotEmpty);
      expect(responseLogs.first.metadata['body_size'], '3');
    });

    test('URL secrets are redacted and bodies are never logged', () async {
      final logger = _RecordingLogger();
      final client = HttpNetworkClient(
        client: FakeHttpClient(statusCode: 400, body: 'resp-body'.codeUnits),
        maxRetries: 0,
        logger: logger,
      );
      await expectLater(
        client.post(
          'https://bob:pw@example.com/p?access_token=q1&page=2#frag1',
          body: {'password': 'req-body'},
        ),
        throwsA(isA<HttpNetworkError>()),
      );
      final text = logger.entries
          .map((e) => '${e.message} ${e.metadata} ${e.error}')
          .join(' ');
      for (final secret in ['bob', 'pw@', 'q1', 'frag1', 'req-body']) {
        expect(text, isNot(contains(secret)));
      }
      expect(text, isNot(contains('resp-body')));
      expect(text, contains('page=2'));
      expect(text, contains('access_token=<redacted>'));
    });
  });
}
