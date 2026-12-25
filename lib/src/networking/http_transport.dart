import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

/// Performs one HTTP exchange for `HttpNetworkClient`.
///
/// Implement it to send requests through your own HTTP client (for example
/// `package:http`). Timeouts, retries, redirects, status errors and logging stay
/// in `HttpNetworkClient`.
abstract class HttpTransport {
  /// Sends [request] once and returns the status, headers and complete body.
  ///
  /// Implementations must:
  /// - **not follow redirects**; return the 3xx response as it is, so that
  ///   credentials are never carried to another origin;
  /// - return every status as a response, and throw only for transport
  ///   failures;
  /// - stop the request when [abort] completes (timeout or dispose), if the
  ///   underlying client can.
  Future<NetworkResponse> send(NetworkRequest request, Future<void> abort);

  /// Releases what the transport itself created.
  void close();
}

/// [HttpTransport] backed by a `dart:io` [HttpClient].
class IoHttpTransport implements HttpTransport {
  final HttpClient _client;
  final bool _ownsClient;

  /// Uses [client] when given; it is then never closed or reconfigured.
  IoHttpTransport({HttpClient? client, Duration? connectionTimeout})
      : _client = client ?? HttpClient(),
        _ownsClient = client == null {
    if (_ownsClient) _client.connectionTimeout = connectionTimeout;
  }

  @override
  Future<NetworkResponse> send(NetworkRequest request, Future<void> abort) {
    final result = Completer<NetworkResponse>();
    HttpClientRequest? pending;
    StreamSubscription<List<int>>? body;
    var aborted = false;

    void fail(Object error, [StackTrace? stackTrace]) {
      if (!result.isCompleted) result.completeError(error, stackTrace);
    }

    unawaited(abort.then((_) {
      if (result.isCompleted) return;
      aborted = true;
      pending?.abort();
      body?.cancel();
      fail(const FoundationCancelledError());
    }));

    Future<void> run() async {
      final httpRequest =
          await _client.openUrl(request.method.value, Uri.parse(request.url));
      pending = httpRequest;
      httpRequest.done.ignore();
      if (aborted) {
        httpRequest.abort();
        return;
      }
      httpRequest.followRedirects = false;
      final payload = request.body;
      if (payload != null && payload.isNotEmpty) {
        httpRequest.contentLength = payload.length;
      }
      request.headers.forEach(httpRequest.headers.set);
      if (payload != null && payload.isNotEmpty) httpRequest.add(payload);

      final response = await httpRequest.close();
      if (aborted) return;

      final headers = <String, String>{};
      response.headers.forEach((name, values) {
        headers[name] = values.join(', ');
      });
      final bytes = BytesBuilder(copy: false);
      body = response.listen(
        bytes.add,
        onError: fail,
        onDone: () {
          if (result.isCompleted) return;
          result.complete(NetworkResponse(
            statusCode: response.statusCode,
            data: bytes.takeBytes(),
            headers: headers,
          ));
        },
        cancelOnError: true,
      );
    }

    run().then((_) {}, onError: fail);
    return result.future;
  }

  @override
  void close() {
    if (_ownsClient) _client.close(force: true);
  }
}
