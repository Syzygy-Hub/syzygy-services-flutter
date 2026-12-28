import 'dart:async';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import 'helpers/fake_transport.dart';

const _url = 'https://u:pw@h.test/p?token=s3cret';
const _clean = 'https://<redacted>@h.test/p?token=<redacted>';

class _FailingAdapter extends StubPushAdapter {
  @override
  Future<bool> requestPermission() async => throw StateError('failed $_url');
}

/// Runs [body] and returns what it printed.
String _printed(void Function() body) {
  final lines = <String>[];
  runZoned(body,
      zoneSpecification:
          ZoneSpecification(print: (_, __, ___, line) => lines.add(line)));
  return lines.join('\n');
}

void _expectClean(String logged) {
  expect(logged, contains(_clean));
  expect(logged, isNot(contains('s3cret')));
  expect(logged, isNot(contains('u:pw')));
}

void main() {
  test('crash output: error, stack, custom keys, metadata and breadcrumbs', () {
    final reporter = ConsoleCrashReporter()
      ..setCustomKey('last', _url)
      ..leaveBreadcrumb('opened $_url', metadata: {'from': _url});
    final out = _printed(() => reporter.recordError('failed $_url',
        stackTrace: StackTrace.fromString('#0 $_url'),
        metadata: {'context': _url}));
    _expectClean(out);
    expect(_clean.allMatches(out), hasLength(6));
  });

  test('analytics output: event name, nested properties and traits', () {
    final lines = <String>[];
    final analytics = ConsoleAnalyticsProvider(logger: lines.add)
      ..track(AnalyticsEvent(name: 'open $_url', properties: {
        'deep': const AnalyticsValue.object({
          'list': AnalyticsValue.list([AnalyticsValue.string('at $_url')]),
        }),
      }))
      ..identify('person', {'site': const AnalyticsValue.string(_url)});
    _expectClean(lines.join('\n'));
    expect(lines.join(), isNot(contains('person')));
    expect(lines.last, contains('traits=<redacted>'));
    analytics.reset();
  });

  test('a request log: headers', () async {
    final logger = RecordingLogger();
    await HttpNetworkClient(
      transport: FakeTransport((_) => respond(200)),
      logger: logger,
    ).get(_url, headers: {'Referer': 'from $_url'});
    _expectClean(logger.text);
  });

  test('error messages given to a logger', () async {
    final logger = RecordingLogger();
    await AdapterPushProvider(adapter: _FailingAdapter(), logger: logger)
        .requestPermission();
    // The text is clean, but the error under it is not.
    final client = HttpNetworkClient(
      transport: FakeTransport((_) => throw Exception('no route to $_url')),
      logger: logger,
      maxRetries: 0,
    );
    await expectLater(
        client.get('https://h.test'), throwsA(isA<HttpNetworkError>()));

    final errors = logger.entries.map((e) => e.error).nonNulls.toList();
    expect(errors, hasLength(2));
    _expectClean('${errors.first}');
    expect(errors.last, isA<String>());
    expect('$errors', isNot(contains('s3cret')));
  });

  test('a harmless error is logged as it is', () async {
    final logger = RecordingLogger();
    final client = HttpNetworkClient(
      transport: FakeTransport((_) => respond(404)),
      logger: logger,
    );
    await expectLater(
        client.get('https://h.test'), throwsA(isA<HttpNetworkError>()));
    expect(logger.entries.last.error, isA<HttpNetworkError>());
  });
}
