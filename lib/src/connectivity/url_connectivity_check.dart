import 'dart:async';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../networking/http_transport.dart';

/// Builds a check for `PollingConnectivityProvider` from a [url] of yours.
///
/// It sends a `HEAD` request and waits up to 5 seconds. Any HTTP status is
/// `true`; a transport failure or a timeout is `false`. Redirects are not
/// followed.
///
/// The default transport uses `dart:io`; on the web pass a [transport] of your
/// own. A transport you pass in is never closed.
Future<bool> Function() urlConnectivityCheck(
  String url, {
  HttpTransport? transport,
}) =>
    () async {
      final abort = Completer<void>();
      HttpTransport? owned;
      try {
        final used = transport ?? (owned = IoHttpTransport());
        await used
            .send(
              NetworkRequest(
                url: url,
                method: NetworkMethod.head,
                timeoutSeconds: 5,
              ),
              abort.future,
            )
            .timeout(const Duration(seconds: 5));
        return true;
      } catch (_) {
        abort.complete();
        return false;
      } finally {
        owned?.close();
      }
    };
