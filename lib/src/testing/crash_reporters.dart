import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../crashreporting/crash_reporter.dart';
import '../internal/redaction_policy.dart';

/// Maximum number of breadcrumbs kept in memory.
const _kMaxBreadcrumbs = 20;

Breadcrumb _redactedBreadcrumb(String message, Map<String, String>? metadata,
        TimeProvider timeProvider) =>
    Breadcrumb(
      message: redactText(message),
      metadata: metadata == null ? null : redactMap(metadata),
      timeProvider: timeProvider,
    );

/// [error] itself when nothing in it needs hiding, else its redacted text.
Map<String, Object?> _report(Object error, StackTrace? stackTrace,
    Map<String, String> metadata, List<Breadcrumb> breadcrumbs) {
  final trace = '${stackTrace ?? ''}';
  final safeTrace = redactTrace(trace);
  return {
    'error': redactError(error),
    'stackTrace':
        safeTrace == trace ? stackTrace : StackTrace.fromString(safeTrace),
    'metadata': redactMap(metadata),
    'breadcrumbs': List<Breadcrumb>.from(breadcrumbs),
  };
}

/// [CrashReporter] that prints events to the console.
///
/// Printed values are redacted, and so are the metadata and breadcrumbs kept in
/// memory for tests to inspect.
class ConsoleCrashReporter implements CrashReporter {
  final TimeProvider _timeProvider;

  /// Creates a [ConsoleCrashReporter]; [timeProvider] stamps breadcrumbs.
  ConsoleCrashReporter({TimeProvider timeProvider = const SystemTimeProvider()})
      : _timeProvider = timeProvider;

  final Map<String, String> _metadata = {};
  final List<Breadcrumb> _breadcrumbs = [];
  String? _userId;
  String? _email;

  /// Returns a redacted copy of the currently stored metadata.
  Map<String, String> get metadata => Map.unmodifiable(redactMap(_metadata));

  /// The userId supplied via [setUserContext], or `null`.
  String? get userId => _userId;

  /// The email supplied via [setUserContext], or `null`.
  String? get email => _email;

  /// A read-only view of the current breadcrumbs (oldest first).
  List<Breadcrumb> get breadcrumbs => List.unmodifiable(_breadcrumbs);

  void _print(String kind, Object error, StackTrace? stackTrace,
      Map<String, String> metadata) {
    // ignore: avoid_print
    print('[CrashReporter] $kind: ${redactError(error)}\n'
        '  metadata=${redactMap({..._metadata, ...metadata})}\n'
        '  user=${_userId == null ? null : kRedacted}\n'
        '  breadcrumbs=$_breadcrumbs\n'
        '  ${redactTrace('${stackTrace ?? ''}')}');
  }

  @override
  void recordError(Object error,
      {StackTrace? stackTrace, Map<String, String> metadata = const {}}) {
    _print('NON-FATAL', error, stackTrace, metadata);
  }

  @override
  void recordFatal(Object error,
      {StackTrace? stackTrace, Map<String, String> metadata = const {}}) {
    _print('FATAL', error, stackTrace, metadata);
    // Stub — does not terminate the process.
  }

  @override
  void setUserContext({String? userId, String? email}) {
    _userId = userId;
    _email = email;
  }

  @override
  void setCustomKey(String key, String value) {
    _metadata[key] = value;
  }

  @override
  void leaveBreadcrumb(String message, {Map<String, String>? metadata}) {
    if (_breadcrumbs.length >= _kMaxBreadcrumbs) {
      _breadcrumbs.removeAt(0);
    }
    _breadcrumbs.add(_redactedBreadcrumb(message, metadata, _timeProvider));
  }

  @override
  void clearBreadcrumbs() => _breadcrumbs.clear();
}

/// [CrashReporter] that stores all reports in memory, redacted. An error that
/// holds nothing to hide is stored as it is, else as its redacted text.
///
/// Keeps the last [_kMaxBreadcrumbs] (20) breadcrumbs in a circular buffer.
/// Breadcrumbs are included in the recorded crash reports for inspection.
class InMemoryCrashReporter implements CrashReporter {
  final TimeProvider _timeProvider;

  /// Creates a [InMemoryCrashReporter]; [timeProvider] stamps breadcrumbs.
  InMemoryCrashReporter(
      {TimeProvider timeProvider = const SystemTimeProvider()})
      : _timeProvider = timeProvider;

  final Map<String, String> _metadata = {};
  final List<Breadcrumb> _breadcrumbs = [];
  String? _userId;
  String? _email;

  /// Recorded non-fatal error entries.
  final List<Map<String, Object?>> errors = [];

  /// Recorded fatal error entries.
  final List<Map<String, Object?>> fatals = [];

  /// Returns a redacted copy of the currently stored metadata.
  Map<String, String> get metadata => Map.unmodifiable(redactMap(_metadata));

  /// The userId supplied via [setUserContext], or `null`.
  String? get userId => _userId;

  /// The email supplied via [setUserContext], or `null`.
  String? get email => _email;

  /// A read-only view of the current breadcrumbs (oldest first, max 20).
  List<Breadcrumb> get breadcrumbs => List.unmodifiable(_breadcrumbs);

  @override
  void recordError(Object error,
      {StackTrace? stackTrace, Map<String, String> metadata = const {}}) {
    errors.add(
        _report(error, stackTrace, {..._metadata, ...metadata}, _breadcrumbs));
  }

  @override
  void recordFatal(Object error,
      {StackTrace? stackTrace, Map<String, String> metadata = const {}}) {
    fatals.add(
        _report(error, stackTrace, {..._metadata, ...metadata}, _breadcrumbs));
  }

  @override
  void setUserContext({String? userId, String? email}) {
    _userId = userId;
    _email = email;
  }

  @override
  void setCustomKey(String key, String value) => _metadata[key] = value;

  @override
  void leaveBreadcrumb(String message, {Map<String, String>? metadata}) {
    if (_breadcrumbs.length >= _kMaxBreadcrumbs) {
      _breadcrumbs.removeAt(0);
    }
    _breadcrumbs.add(_redactedBreadcrumb(message, metadata, _timeProvider));
  }

  @override
  void clearBreadcrumbs() => _breadcrumbs.clear();
}
