import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';
import 'package:test/test.dart';

/// Local server that echoes frames and records sockets and headers.
class _Server {
  late final HttpServer http;
  final sockets = <WebSocket>[];
  final headers = <HttpHeaders>[];
  bool reject = false;

  String get url => 'ws://127.0.0.1:${http.port}';

  Future<void> start() async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      headers.add(request.headers);
      if (reject) {
        request.response.statusCode = 403;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.listen((Object? e) => socket.add(e), onError: (Object _) {});
    });
  }

  int get open => sockets.where((s) => s.closeCode == null).length;
}

Future<void> _until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late _Server server;
  late DartWebSocketProvider provider;
  late List<WebSocketConnectionState> states;
  late List<Duration> delays;

  DartWebSocketProvider create({
    Map<String, String> headers = const {},
    Future<Map<String, String>> Function()? headersProvider,
  }) {
    final p = DartWebSocketProvider(
      headers: headers,
      headersProvider: headersProvider,
      backoffClock: (d) async => delays.add(d),
    );
    states = [];
    p.connectionStateStream.listen(states.add);
    return p;
  }

  setUp(() async {
    server = _Server();
    await server.start();
    delays = [];
    provider = create();
  });

  tearDown(() async {
    provider.dispose();
    await server.http.close(force: true);
  });

  test('connects, and echoes text and binary', () async {
    final messages = <WebSocketMessage>[];
    provider.messages.listen(messages.add);
    await provider.connect(server.url);
    expect(provider.connectionState, WebSocketConnectionState.connected);
    await provider.sendText('hi');
    await provider.sendBinary([1, 2]);
    await _until(() => messages.length == 2);
    expect(messages, [
      const WebSocketTextMessage('hi'),
      WebSocketBinaryMessage(Uint8List.fromList([1, 2])),
    ]);
    expect(states, [
      WebSocketConnectionState.connecting,
      WebSocketConnectionState.connected,
    ]);
  });

  test('connect throws when the handshake fails', () async {
    server.reject = true;
    await expectLater(
        provider.connect(server.url), throwsA(isA<WebSocketError>()));
    expect(provider.connectionState, WebSocketConnectionState.disconnected);
    expect(delays, isEmpty);
  });

  test('send while not connected throws', () async {
    await expectLater(provider.sendText('x'), throwsA(isA<WebSocketError>()));
    await expectLater(provider.sendBinary([1]), throwsA(isA<WebSocketError>()));
  });

  test('ws-disconnect: stays disconnected and streams stay open', () async {
    var closed = false;
    final messages = <WebSocketMessage>[];
    provider.messages.listen(messages.add, onDone: () => closed = true);
    await provider.connect(server.url);
    await provider.disconnect();
    await _until(() => server.open == 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(provider.connectionState, WebSocketConnectionState.disconnected);
    expect(delays, isEmpty);
    expect(server.sockets, hasLength(1));
    expect(closed, isFalse);

    await provider.connect(server.url);
    await provider.sendText('again');
    await _until(() => messages.isNotEmpty);
    provider.dispose();
    await _until(() => closed);
  });

  test('reconnects after a drop, and the retry count resets', () async {
    await provider.connect(server.url);
    for (var drop = 1; drop <= 4; drop++) {
      await server.sockets.last.close();
      await _until(() =>
          server.sockets.length == drop + 1 &&
          provider.connectionState == WebSocketConnectionState.connected);
    }
    expect(delays, hasLength(4));
    expect(states, contains(WebSocketConnectionState.connecting));
    expect(server.open, 1);
  });

  test('gives up after 3 attempts', () async {
    await provider.connect(server.url);
    server.reject = true;
    await server.sockets.last.close();
    await _until(() =>
        provider.connectionState == WebSocketConnectionState.disconnected);
    expect(delays, hasLength(3));
    expect(server.headers, hasLength(4));
  });

  test('concurrent connect() calls open one socket', () async {
    await Future.wait(
        [provider.connect(server.url), provider.connect(server.url)]);
    await provider.connect(server.url);
    expect(server.sockets, hasLength(1));
  });

  test('a newer connect() replaces the older one', () async {
    final first = expectLater(
        provider.connect('${server.url}/a'), throwsA(isA<WebSocketError>()));
    final second = provider.connect('${server.url}/b');
    await first;
    await second;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.open, 1);
    expect(provider.connectionState, WebSocketConnectionState.connected);
  });

  test('disconnect() cancels a pending connect()', () async {
    final pending = expectLater(
        provider.connect(server.url),
        throwsA(isA<WebSocketError>()
            .having((e) => e.code, 'code', SyzygyErrorCode.cancelled)));
    await provider.disconnect();
    await pending;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.open, 0);
    expect(provider.connectionState, WebSocketConnectionState.disconnected);
  });

  test('handshake headers: static plus provider, asked each attempt', () async {
    var calls = 0;
    provider.dispose();
    provider = create(
      headers: {'x-static': 's'},
      headersProvider: () async => {'x-attempt': '${++calls}'},
    );
    await provider.connect(server.url);
    await server.sockets.last.close();
    await _until(() => server.headers.length == 2);
    expect(server.headers.map((h) => h.value('x-static')), ['s', 's']);
    expect(server.headers.map((h) => h.value('x-attempt')), ['1', '2']);
  });

  test('a handshake that never answers times out', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    silent.listen((_) {});
    final p = DartWebSocketProvider(
        connectTimeout: const Duration(milliseconds: 200));
    await expectLater(p.connect('ws://127.0.0.1:${silent.port}'),
        throwsA(isA<WebSocketError>()));
    p.dispose();
    await silent.close();
  });

  test('dispose() is idempotent and connect() then fails', () async {
    provider
      ..dispose()
      ..dispose();
    await expectLater(
        provider.connect(server.url), throwsA(isA<WebSocketError>()));
  });
}
