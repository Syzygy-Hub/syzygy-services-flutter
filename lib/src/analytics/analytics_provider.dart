import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

/// Extends the Foundation [AnalyticsProvider] contract with screen tracking
/// and session management.
abstract class ServicesAnalyticsProvider implements AnalyticsProvider {
  /// Records a screen-view event for [screenName].
  void trackScreen(String screenName, {Map<String, AnalyticsValue> properties});

  /// The current session identifier (UUID).
  String get sessionId;
}
