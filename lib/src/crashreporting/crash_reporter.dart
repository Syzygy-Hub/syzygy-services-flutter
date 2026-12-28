import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/redaction_policy.dart';

/// A breadcrumb left before a crash for additional context.
class Breadcrumb {
  /// Human-readable description of the event.
  final String message;

  /// Optional key-value metadata.
  final Map<String, String> metadata;

  /// When this breadcrumb was recorded (milliseconds since epoch).
  final int timestampMs;

  /// Creates a [Breadcrumb].
  Breadcrumb({
    required this.message,
    Map<String, String>? metadata,
    TimeProvider timeProvider = const SystemTimeProvider(),
  })  : metadata = metadata ?? const {},
        timestampMs = timeProvider.now().millisecondsSinceEpoch;

  @override
  String toString() => 'Breadcrumb(msg=${redactText(message)}, '
      'meta=${redactMap(metadata)}, ts=$timestampMs)';
}

/// Abstract contract for crash and non-fatal error reporting.
///
/// Implementations delegate to real crash-reporting SDKs such as Sentry,
/// Firebase Crashlytics, or Datadog.
abstract class CrashReporter {
  /// Records a non-fatal [error] with an optional [stackTrace] and
  /// key-value [metadata].
  void recordError(Object error,
      {StackTrace? stackTrace, Map<String, String> metadata = const {}});

  /// Records a fatal crash. In production this should flush the report and
  /// may not return.
  void recordFatal(Object error,
      {StackTrace? stackTrace, Map<String, String> metadata = const {}});

  /// Associates the current user session with [userId] and optional [email].
  void setUserContext({String? userId, String? email});

  /// Sets an arbitrary key-value pair that is attached to subsequent reports.
  void setCustomKey(String key, String value);

  /// Leaves a breadcrumb that will be included in subsequent crash reports.
  void leaveBreadcrumb(String message, {Map<String, String>? metadata});

  /// Clears all stored breadcrumbs.
  void clearBreadcrumbs();
}
