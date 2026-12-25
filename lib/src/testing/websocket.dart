import 'dart:async';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

/// [WebSocketProvider] for tests: sent frames are echoed on [messages].
class InMemoryWebSocketProvider implements WebSocketProvider {
  final _messages = StreamController<WebSocketMessage>.broadcast();
  final _states = StreamController<WebSocketConnectionState>.broadcast();
  WebSocketConnectionState _state = WebSocketConnectionState.disconnected;
  bool _disposed = false;

  @override
  WebSocketConnectionState get connectionState => _state;

  @override
  Stream<WebSocketConnectionState> get connectionStateStream => _states.stream;

  @override
  Stream<WebSocketMessage> get messages => _messages.stream;

  @override
  Future<void> connect(String url) async {
    if (_disposed) throw const WebSocketError('WebSocket is disposed');
    _setState(WebSocketConnectionState.connected);
  }

  @override
  Future<void> sendText(String text) async => _echo(WebSocketTextMessage(text));

  @override
  Future<void> sendBinary(List<int> data) async =>
      _echo(WebSocketBinaryMessage(Uint8List.fromList(data)));

  void _echo(WebSocketMessage message) {
    if (_state != WebSocketConnectionState.connected) {
      throw const WebSocketError('WebSocket is not connected');
    }
    _messages.add(message);
  }

  @override
  Future<void> disconnect() async =>
      _setState(WebSocketConnectionState.disconnected);

  @override
  void dispose() {
    if (_disposed) return;
    _setState(WebSocketConnectionState.disconnected);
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
