import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
import 'package:syzygy_services_flutter/syzygy_services_flutter.dart';

/// [HttpTransport] that records requests and answers from [handler].
class FakeTransport implements HttpTransport {
  final requests = <NetworkRequest>[];
  FutureOr<NetworkResponse> Function(NetworkRequest request) handler;
  bool closed = false;

  FakeTransport(this.handler);

  @override
  Future<NetworkResponse> send(
      NetworkRequest request, Future<void> abort) async {
    requests.add(request);
    return handler(request);
  }

  @override
  void close() => closed = true;
}

NetworkResponse respond(int status,
        [Object? json, Map<String, String> headers = const {}]) =>
    NetworkResponse(
      statusCode: status,
      data: Uint8List.fromList(
          json == null ? const [] : utf8.encode(jsonEncode(json))),
      headers: headers,
    );

class RecordingLogger extends LoggerProtocol {
  final entries = <LogEntry>[];

  @override
  void log(LogEntry entry) => entries.add(entry);

  String get text => entries
      .map((e) => '${e.message} ${e.metadata} ${e.error ?? ''}')
      .join('\n');
}
