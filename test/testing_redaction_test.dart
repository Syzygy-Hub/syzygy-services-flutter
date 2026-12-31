import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

const _url = 'https://h.test/p?token=abc';
const _safeUrl = 'https://h.test/p?token=<redacted>';

void main() {
  test('the in-memory analytics double stores redacted values', () {
    final analytics = InMemoryAnalyticsProvider()
      ..track(AnalyticsEvent(
        name: 'open $_url',
        properties: const {
          'password': AnalyticsValue.string('p'),
          'nested': AnalyticsValue.object({
            'pin': AnalyticsValue.integer(1),
            'links': AnalyticsValue.list([AnalyticsValue.string(_url)]),
          }),
          'count': AnalyticsValue.integer(2),
        },
      ))
      ..trackScreen(_url);
    final event = analytics.events.first;
    expect(event.name, 'open $_safeUrl');
    expect(event.properties, {
      'session_id': AnalyticsValue.string(analytics.sessionId),
      'password': const AnalyticsValue.string('<redacted>'),
      'nested': const AnalyticsValue.object({
        'pin': AnalyticsValue.string('<redacted>'),
        'links': AnalyticsValue.list([AnalyticsValue.string(_safeUrl)]),
      }),
      'count': const AnalyticsValue.integer(2),
    });
    expect(analytics.screenViews, [_safeUrl]);
    expect(analytics.events.last.properties['screen'],
        const AnalyticsValue.string(_safeUrl));
  });

  test('the in-memory crash double stores redacted reports', () {
    const harmless = FormatException('bad');
    final reporter = InMemoryCrashReporter()
      ..setCustomKey('token', 't')
      ..leaveBreadcrumb('GET $_url', metadata: {'password': 'p'})
      ..recordError(StateError(_url),
          stackTrace: StackTrace.fromString('at $_url'),
          metadata: {'link': _url})
      ..recordFatal(harmless);
    final error = reporter.errors.single;
    expect(error['error'], 'Bad state: $_safeUrl');
    expect('${error['stackTrace']}', 'at $_safeUrl');
    expect(error['metadata'], {'token': '<redacted>', 'link': _safeUrl});
    expect(reporter.fatals.single['error'], same(harmless));
    expect(reporter.metadata, {'token': '<redacted>'});
    final crumb = reporter.breadcrumbs.single;
    expect(crumb.message, 'GET $_safeUrl');
    expect(crumb.metadata, {'password': '<redacted>'});
  });

  test('the console crash double keeps redacted values', () {
    final reporter = ConsoleCrashReporter()
      ..setCustomKey('api_key', 'k')
      ..leaveBreadcrumb(_url);
    expect(reporter.metadata, {'api_key': '<redacted>'});
    expect(reporter.breadcrumbs.single.message, _safeUrl);
  });
}
