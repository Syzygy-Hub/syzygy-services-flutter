import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../analytics/analytics_provider.dart';
import '../internal/redaction_policy.dart';

const _isRelease = bool.fromEnvironment('dart.vm.product');

/// [ServicesAnalyticsProvider] that prints events to the console, with
/// sensitive values redacted. It prints nothing in release builds.
class ConsoleAnalyticsProvider implements ServicesAnalyticsProvider {
  String _sessionId;
  final TimeProvider _timeProvider;

  /// Output sink — defaults to [print].
  final void Function(String) _logger;

  /// Creates a [ConsoleAnalyticsProvider] with a random session ID.
  ConsoleAnalyticsProvider({
    void Function(String)? logger,
    TimeProvider timeProvider = const SystemTimeProvider(),
  })  : _timeProvider = timeProvider,
        _sessionId = SyzygyID.generate<ConsoleAnalyticsProvider>().rawValue,
        // ignore: avoid_print
        _logger = logger ?? print;

  void _log(String line) {
    if (!_isRelease) _logger(line);
  }

  @override
  String get sessionId => _sessionId;

  @override
  void track(AnalyticsEvent event) {
    final properties = redactProperties({
      'session_id': AnalyticsValue.string(_sessionId),
      ...event.properties,
    });
    _log('[Analytics] event=${redactText(event.name)} props=$properties '
        'ts=${event.timestamp.millisecondsSinceEpoch}');
  }

  @override
  void identify(String userId, Map<String, AnalyticsValue> traits) =>
      _log('[Analytics] identify userId=$kRedacted traits=$kRedacted');

  @override
  void reset() {
    _sessionId = SyzygyID.generate<ConsoleAnalyticsProvider>().rawValue;
    _log('[Analytics] reset — new session');
  }

  @override
  void trackScreen(String screenName,
      {Map<String, AnalyticsValue> properties = const {}}) {
    track(AnalyticsEvent(
      name: 'screen_view',
      timestamp: _timeProvider.now(),
      properties: {
        'screen': AnalyticsValue.string(screenName),
        ...properties,
      },
    ));
  }
}

/// [ServicesAnalyticsProvider] that stores events in memory — useful for
/// tests.
///
/// Event names, properties and screen names are stored redacted. Traits given
/// to [identify] are stored as they are.
class InMemoryAnalyticsProvider implements ServicesAnalyticsProvider {
  String _sessionId;
  final TimeProvider _timeProvider;
  final List<AnalyticsEvent> events = [];
  final Map<String, Map<String, AnalyticsValue>> _userProperties = {};
  final List<String> screenViews = [];

  /// Creates an [InMemoryAnalyticsProvider] with an auto-generated session ID.
  ///
  /// [timeProvider] stamps screen views.
  InMemoryAnalyticsProvider({
    TimeProvider timeProvider = const SystemTimeProvider(),
  })  : _timeProvider = timeProvider,
        _sessionId = SyzygyID.generate<InMemoryAnalyticsProvider>().rawValue;

  @override
  String get sessionId => _sessionId;

  /// Tracks [event], injecting `session_id` into its properties.
  @override
  void track(AnalyticsEvent event) {
    events.add(AnalyticsEvent(
      name: redactText(event.name),
      properties: {
        'session_id': AnalyticsValue.string(_sessionId),
        ...redactValues(event.properties),
      },
      timestamp: event.timestamp,
    ));
  }

  @override
  void identify(String userId, Map<String, AnalyticsValue> traits) =>
      _userProperties[userId] = Map.of(traits);

  /// Clears all events/properties and generates a new session ID.
  @override
  void reset() {
    events.clear();
    _userProperties.clear();
    screenViews.clear();
    _sessionId = SyzygyID.generate<InMemoryAnalyticsProvider>().rawValue;
  }

  @override
  void trackScreen(String screenName,
      {Map<String, AnalyticsValue> properties = const {}}) {
    screenViews.add(redactText(screenName));
    track(AnalyticsEvent(
      name: 'screen_view',
      timestamp: _timeProvider.now(),
      properties: {
        'screen': AnalyticsValue.string(screenName),
        ...properties,
      },
    ));
  }

  /// Returns the properties map for [userId], or `null` if not identified.
  Map<String, AnalyticsValue>? userProperties(String userId) =>
      _userProperties[userId];
}
