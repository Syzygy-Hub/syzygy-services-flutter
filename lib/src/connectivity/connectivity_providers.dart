import 'dart:async';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

/// [ConnectivityProvider] fed by the app's own detector (for example
/// `connectivity_plus`) through [report].
///
/// The state is [ConnectivityState.unknown] until the first report. Listeners of
/// [stateStream] get the current state, then every change.
class ReportedConnectivityProvider implements ConnectivityProvider {
  ConnectivityState _state = ConnectivityState.unknown;
  final _listeners = <MultiStreamController<ConnectivityState>>{};
  bool _disposed = false;

  @override
  ConnectivityState get state => _state;

  @override
  bool get isConnected => _state.isConnected;

  @override
  late final Stream<ConnectivityState> stateStream = Stream.multi(
    (controller) {
      if (_disposed) {
        controller.close();
        return;
      }
      controller.add(_state);
      _listeners.add(controller);
      controller.onCancel = () => _listeners.remove(controller);
    },
    isBroadcast: true,
  );

  /// Sets the state. Listeners are told only when it changes. Ignored after
  /// [dispose].
  void report(ConnectivityState state) {
    if (_disposed || state == _state) return;
    _state = state;
    for (final listener in _listeners.toList()) {
      listener.add(state);
    }
  }

  /// Closes the streams. Safe to call twice.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final listener in _listeners.toList()) {
      listener.close();
    }
    _listeners.clear();
  }
}

/// [ConnectivityProvider] that asks [check] whether the device is online.
///
/// It checks at once, then [interval] after each check has finished, so two
/// checks never run at the same time. `true` is connected; `false` and a check
/// that throws are disconnected. The state is [ConnectivityState.unknown] until
/// the first check finishes.
///
/// `urlConnectivityCheck` builds a [check] from a URL of yours.
class PollingConnectivityProvider implements ConnectivityProvider {
  /// Answers whether the device is online. It should give up by itself: while it
  /// runs, no other check starts.
  final FutureOr<bool> Function() check;

  /// The time between checks; at least one second.
  final Duration interval;

  final _reported = ReportedConnectivityProvider();
  Future<void>? _running;
  Timer? _timer;
  bool _disposed = false;

  /// Creates a [PollingConnectivityProvider] and starts checking.
  ///
  /// An [interval] under one second is raised to one second.
  PollingConnectivityProvider(
    this.check, {
    Duration interval = const Duration(seconds: 30),
  }) : interval = interval < const Duration(seconds: 1)
            ? const Duration(seconds: 1)
            : interval {
    refresh();
  }

  @override
  ConnectivityState get state => _reported.state;

  @override
  bool get isConnected => _reported.isConnected;

  @override
  Stream<ConnectivityState> get stateStream => _reported.stateStream;

  /// Checks now, or joins the check already running. Completes when it has
  /// finished.
  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    final running = _running;
    if (running != null) return running;
    _timer?.cancel();
    final done = Completer<void>();
    _running = done.future;
    _check().then((online) {
      _running = null;
      if (!_disposed) {
        _timer = Timer(interval, refresh);
        _reported.report(online
            ? ConnectivityState.connected
            : ConnectivityState.disconnected);
      }
      done.complete();
    });
    return done.future;
  }

  Future<bool> _check() async {
    try {
      return await check();
    } catch (_) {
      return false;
    }
  }

  /// Stops checking and closes the streams. Safe to call twice.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _reported.dispose();
  }
}
