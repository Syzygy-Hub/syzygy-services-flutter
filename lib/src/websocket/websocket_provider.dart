import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../networking/network_client.dart'
    show BackoffClock, backoffDelay, kMaxRetryAttempts;

/// Foundation [WebSocketProvider] backed by a `dart:io` [WebSocket].
///
/// - [connect] completes when the socket is open and throws [WebSocketError]
///   when the handshake fails.
/// - An unexpected drop is retried up to 3 times with backoff; the counter
///   resets after a successful open.
/// - [disconnect] stops reconnecting. Streams close only on [dispose].
/// - [heartbeatInterval] sends protocol pings and drops the connection when no
///   pong arrives. [Duration.zero] turns it off.
class DartWebSocketProvider implements WebSocketProvider {
  /// Headers sent with every handshake.
  final Map<String, String> headers;

  /// Called for every handshake attempt; its headers override [headers].
  final Future<Map<String, String>> Function()? headersProvider;

  /// Ping interval.
  final Duration heartbeatInterval;

  /// Longest a handshake may take.
  final Duration connectTimeout;

  final HttpClient? _client;
  final BackoffClock _backoffClock;
  final LoggerProtocol? _logger;

  final _messages = StreamController<WebSocketMessage>.broadcast();
  final _states = StreamController<WebSocketConnectionState>.broadcast();
  WebSocketConnectionState _state = WebSocketConnectionState.disconnected;

  WebSocket? _socket;

  /// Bumped whenever the current socket or attempt becomes obsolete.
  int _generation = 0;
  String? _url;
  Future<void>? _connecting;
  void Function()? _cancelHandshake;
  bool _disposed = false;

  /// Creates a [DartWebSocketProvider].
  ///
  /// Pass your own [client] (for example one with certificate pinning) to use
  /// it for the handshake; it is never closed here.
  DartWebSocketProvider({
    this.headers = const {},
    this.headersProvider,
    this.heartbeatInterval = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 30),
    HttpClient? client,
    BackoffClock? backoffClock,
    LoggerProtocol? logger,
  })  : _client = client,
        _backoffClock = backoffClock ?? Future<void>.delayed,
        _logger = logger;

  @override
  Stream<WebSocketMessage> get messages => _messages.stream;

  @override
  WebSocketConnectionState get connectionState => _state;

  @override
  Stream<WebSocketConnectionState> get connectionStateStream => _states.stream;

  @override
  Future<void> connect(String url) {
    if (_disposed) {
      return Future.error(const WebSocketError('WebSocket is disposed',
          code: SyzygyErrorCode.cancelled));
    }
    if (url == _url) {
      final running = _connecting;
      if (running != null) return running;
      if (_state == WebSocketConnectionState.connected) return Future.value();
    }
    final generation = _supersede();
    _url = url;
    _setState(WebSocketConnectionState.connecting);
    final future = _open(url, generation);
    _connecting = future;
    void done() {
      if (identical(_connecting, future)) _connecting = null;
    }

    future.then((_) => done(), onError: (Object _) => done());
    return future;
  }

  static WebSocketError _superseded() =>
      const WebSocketError('WebSocket connection was cancelled',
          code: SyzygyErrorCode.cancelled);

  Future<void> _open(String url, int generation) async {
    final WebSocket socket;
    try {
      socket = await _handshake(url);
    } catch (e) {
      if (generation != _generation) throw _superseded();
      _url = null;
      _setState(WebSocketConnectionState.disconnected);
      throw WebSocketError('WebSocket handshake failed', underlyingError: e);
    }
    if (generation != _generation) {
      unawaited(socket.close());
      throw _superseded();
    }
    _attach(socket, generation);
  }

  Future<WebSocket> _handshake(String url) async {
    final client = _client ?? HttpClient();
    final cancelled = Completer<WebSocket>();
    void cancel([Object? reason]) {
      if (!cancelled.isCompleted) {
        cancelled.completeError(reason ?? _superseded());
      }
    }

    _cancelHandshake = cancel;
    final timer = Timer(
        connectTimeout,
        () => cancel(const WebSocketError('WebSocket handshake timed out',
            code: SyzygyErrorCode.timeout)));
    var abandoned = false;
    Future<WebSocket> open() async {
      final all = {...headers, ...?await headersProvider?.call()};
      if (abandoned) throw _superseded();
      return WebSocket.connect(url, headers: all, customClient: client);
    }

    final pending = open();
    var opened = false;
    try {
      final socket = await Future.any([pending, cancelled.future]);
      opened = true;
      return socket;
    } finally {
      timer.cancel();
      if (!opened) {
        abandoned = true;
        pending.then((s) => s.close(), onError: (Object _) {}).ignore();
      }
      // An upgraded socket is detached, so closing our client leaves it open.
      if (_client == null) client.close(force: !opened);
    }
  }

  void _attach(WebSocket socket, int generation) {
    _socket = socket;
    socket.pingInterval =
        heartbeatInterval > Duration.zero ? heartbeatInterval : null;
    socket.listen(
      (Object? event) {
        if (generation != _generation) return;
        if (event is String) {
          _messages.add(WebSocketTextMessage(event));
        } else if (event is List<int>) {
          _messages.add(WebSocketBinaryMessage(Uint8List.fromList(event)));
        }
      },
      onError: (Object e) =>
          _logger?.warning('DartWebSocketProvider: socket error'),
      onDone: () => _onDrop(generation),
      cancelOnError: false,
    );
    _setState(WebSocketConnectionState.connected);
  }

  void _onDrop(int generation) {
    final url = _url;
    if (generation != _generation || url == null) return;
    final next = _supersede();
    _setState(WebSocketConnectionState.connecting);
    unawaited(_reconnect(url, next));
  }

  Future<void> _reconnect(String url, int generation) async {
    for (var attempt = 0; attempt < kMaxRetryAttempts; attempt++) {
      await _backoffClock(backoffDelay(attempt));
      if (generation != _generation) return;
      try {
        final socket = await _handshake(url);
        if (generation != _generation) {
          unawaited(socket.close());
          return;
        }
        _attach(socket, generation);
        return;
      } catch (_) {
        if (generation != _generation) return;
        _logger?.warning('DartWebSocketProvider: reconnect failed');
      }
    }
    _url = null;
    _setState(WebSocketConnectionState.disconnected);
  }

  /// Makes the current socket and attempt obsolete.
  int _supersede() {
    _generation++;
    _connecting = null;
    _cancelHandshake?.call();
    _cancelHandshake = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      unawaited(socket.close(WebSocketStatus.normalClosure));
    }
    return _generation;
  }

  WebSocket get _openSocket {
    final socket = _socket;
    if (socket == null ||
        _state != WebSocketConnectionState.connected ||
        socket.readyState != WebSocket.open) {
      throw const WebSocketError('WebSocket is not connected');
    }
    return socket;
  }

  @override
  Future<void> sendText(String text) async => _openSocket.add(text);

  @override
  Future<void> sendBinary(List<int> data) async => _openSocket.add(data);

  @override
  Future<void> disconnect() async {
    _url = null;
    _supersede();
    _setState(WebSocketConnectionState.disconnected);
  }

  @override
  void dispose() {
    if (_disposed) return;
    unawaited(disconnect());
    _disposed = true;
    _messages.close();
    _states.close();
  }

  void _setState(WebSocketConnectionState state) {
    if (_disposed || state == _state) return;
    _state = state;
    _states.add(state);
  }
}
