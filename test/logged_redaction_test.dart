import 'dart:async';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/src/internal/redaction_policy.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

import 'helpers/fake_transport.dart';

const _url = 'https://u:pw@h.test/p?token=s3cret';
const _clean = 'https://<redacted>@h.test/p?token=<redacted>';

/// A URL first, with a space in the secret.
const _spaced = 'https://h.test/p?password=correct horse';
const _spacedClean = 'https://h.test/p?password=<redacted>';

class _SpacedError extends SyzygyError {
  const _SpacedError([this.underlyingError]);

  @override
  final Object? underlyingError;
  @override
  SyzygyErrorCode get code => SyzygyErrorCode.unknown;
  @override
  String get message => underlyingError == null ? _spaced : 'wrapped';
  @override
  SyzygyErrorSeverity get severity => SyzygyErrorSeverity.error;
}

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

  group('a value that starts with a URL and has a space in its secret', () {
    test('crash output, custom keys and breadcrumbs', () {
      final reporter = ConsoleCrashReporter()
        ..setCustomKey('last', _spaced)
        ..leaveBreadcrumb(_spaced, metadata: {'from': _spaced});
      final out = _printed(() {
        reporter
          ..recordError(_spaced, metadata: {'context': _spaced})
          ..recordFatal(const _SpacedError());
      });
      expect(out, isNot(contains('horse')));
      expect(reporter.metadata, {'last': _spacedClean});
      expect(reporter.breadcrumbs.single.message, _spacedClean);
      expect(reporter.breadcrumbs.single.metadata, {'from': _spacedClean});
    });

    test('the in-memory crash double', () {
      final reporter = InMemoryCrashReporter()
        ..setCustomKey('last', _spaced)
        ..leaveBreadcrumb(_spaced)
        ..recordError(const _SpacedError());
      expect(reporter.metadata, {'last': _spacedClean});
      expect(reporter.breadcrumbs.single.message, _spacedClean);
      expect(reporter.errors.single['error'],
          'SyzygyError(unknown): $_spacedClean');
    });

    test('analytics: names, properties and traits', () {
      const properties = {
        'link': AnalyticsValue.string(_spaced),
        'deep': AnalyticsValue.object({
          'list': AnalyticsValue.list([AnalyticsValue.string(_spaced)]),
        }),
      };
      final lines = <String>[];
      ConsoleAnalyticsProvider(logger: lines.add)
        ..track(AnalyticsEvent(name: _spaced, properties: properties))
        ..trackScreen(_spaced)
        ..identify('person', properties);
      expect(lines, isNotEmpty);
      expect(lines.join(), isNot(contains('horse')));

      final memory = InMemoryAnalyticsProvider()
        ..track(AnalyticsEvent(name: _spaced, properties: properties))
        ..trackScreen(_spaced);
      expect(memory.events.first.name, _spacedClean);
      expect(memory.events.first.properties['link'],
          const AnalyticsValue.string(_spacedClean));
      expect(
          memory.events.first.properties['deep'],
          const AnalyticsValue.object({
            'list': AnalyticsValue.list([AnalyticsValue.string(_spacedClean)]),
          }));
      expect(memory.screenViews, [_spacedClean]);
    });

    test('stack traces and errors with a type name', () {
      final trace =
          StackTrace.fromString('Exception: $_spaced\n#0  main (a.dart:1)');
      const cleanTrace = 'Exception: $_spacedClean\n#0  main (a.dart:1)';
      final out = _printed(() => ConsoleCrashReporter()
          .recordError(Exception(_spaced), stackTrace: trace));
      expect(out, contains(cleanTrace));
      expect(out, isNot(contains('horse')));
      final memory = InMemoryCrashReporter()
        ..recordError(Exception(_spaced), stackTrace: trace);
      expect(memory.errors.single['error'], 'Exception: $_spacedClean');
      expect('${memory.errors.single['stackTrace']}', cleanTrace);
    });

    test('an error that a failed request wraps', () async {
      final logger = RecordingLogger();
      final client = HttpNetworkClient(
        transport: FakeTransport((_) => throw Exception(_spaced)),
        logger: logger,
        maxRetries: 0,
      );
      await expectLater(
          client.get('https://h.test'), throwsA(isA<HttpNetworkError>()));
      expect('${logger.entries.last.error}', isNot(contains('horse')));
      expect(logger.text, isNot(contains('horse')));
    });

    test('headers and error messages', () async {
      final logger = RecordingLogger();
      await HttpNetworkClient(
        transport: FakeTransport((_) => respond(200)),
        logger: logger,
      ).get('https://h.test', headers: {'Referer': _spaced});
      expect(logger.text, contains(_spacedClean));
      expect(logger.text, isNot(contains('horse')));

      expect(redactError(const _SpacedError()),
          'SyzygyError(unknown): $_spacedClean');
      expect(redactError(const _SpacedError(_SpacedError())),
          'SyzygyError(unknown): wrapped');
    });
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
