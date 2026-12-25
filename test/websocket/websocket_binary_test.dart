import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/testing.dart';
import 'package:test/test.dart';

void main() {
  late InMemoryWebSocketProvider provider;

  setUp(() => provider = InMemoryWebSocketProvider());
  tearDown(() => provider.dispose());

  test('echoes text and binary frames in order', () async {
    final received = <WebSocketMessage>[];
    provider.messages.listen(received.add);
    await provider.connect('ws://localhost');
    await provider.sendText('a');
    await provider.sendBinary([1, 2]);
    await provider.sendBinary(const []);
    await pumpEventQueue();
    expect(received, [
      const WebSocketTextMessage('a'),
      WebSocketBinaryMessage(Uint8List.fromList([1, 2])),
      WebSocketBinaryMessage(Uint8List(0)),
    ]);
  });

  test('send while not connected throws', () async {
    await expectLater(provider.sendText('x'), throwsA(isA<WebSocketError>()));
  });

  test('streams survive disconnect() and close on dispose()', () async {
    var closed = false;
    provider.messages.listen((_) {}, onDone: () => closed = true);
    await provider.connect('ws://localhost');
    await provider.disconnect();
    await pumpEventQueue();
    expect(closed, isFalse);
    provider.dispose();
    await pumpEventQueue();
    expect(closed, isTrue);
  });
}
