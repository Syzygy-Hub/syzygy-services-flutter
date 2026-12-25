/// A `BackoffClock` that records the requested delays without waiting.
///
/// ```dart
/// final clock = RecordingBackoffClock();
/// final client = HttpNetworkClient(backoffClock: clock.call);
/// ```
class RecordingBackoffClock {
  /// All durations passed to this clock, in order.
  final durations = <Duration>[];

  /// Records [d] without waiting.
  Future<void> call(Duration d) async {
    durations.add(d);
  }
}
