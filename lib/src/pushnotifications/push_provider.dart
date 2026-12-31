import 'dart:async';
import 'dart:convert';

import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';

import '../internal/redaction_policy.dart';

/// A push notification, independent of the delivery service.
class NotificationPayload {
  /// Title, if the notification has one.
  final String? title;

  /// Body text, if the notification has one.
  final String? body;

  /// Custom values. Non-string values are their JSON text.
  final Map<String, String> data;

  /// Creates a [NotificationPayload].
  const NotificationPayload({this.title, this.body, this.data = const {}});

  /// First non-empty of `data.route`, `data.deeplink` and `data.url`.
  String? get route {
    for (final key in const ['route', 'deeplink', 'url']) {
      final value = data[key];
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  /// Parses an APNs, FCM or flat map (or its JSON text).
  ///
  /// Never throws; unreadable input gives an empty payload.
  factory NotificationPayload.fromRaw(Object? raw) {
    var input = raw;
    if (input is String) {
      try {
        input = jsonDecode(input);
      } on FormatException {
        return const NotificationPayload();
      }
    }
    if (input is! Map) return const NotificationPayload();

    Object? title;
    Object? body;
    Map<Object?, Object?> data;
    final aps = input['aps'];
    final notification = input['notification'];
    final nested = input['data'];
    if (aps is Map) {
      final alert = aps['alert'];
      if (alert is Map) {
        title = alert['title'];
        body = alert['body'];
      } else {
        body = alert;
      }
      data = {
        for (final e in input.entries)
          if (e.key != 'aps') e.key: e.value,
      };
    } else if (notification is Map || nested is Map) {
      if (notification is Map) {
        title = notification['title'];
        body = notification['body'];
      }
      data = nested is Map ? nested : const {};
    } else {
      title = input['title'];
      body = input['body'];
      data = input;
    }
    return NotificationPayload(
      title: title == null ? null : _text(title),
      body: body == null ? null : _text(body),
      data: {for (final e in data.entries) '${e.key}': _text(e.value)},
    );
  }

  static String _text(Object? value) {
    if (value is String) return value;
    try {
      return jsonEncode(value);
    } catch (_) {
      return '$value';
    }
  }

  // Contents are left out: they can hold personal data.
  @override
  String toString() => 'NotificationPayload(keys: ${data.keys.toList()})';
}

/// Permission and token delivery, implemented by the app with APNs, FCM or any
/// other service (see the README).
abstract class PushPlatformAdapter {
  /// Asks for permission to show notifications.
  Future<bool> requestPermission();

  /// The device token, or `null` if not available.
  Future<String?> getToken();

  /// Stops delivery to this device.
  Future<void> unregister();
}

/// Removes a listener added to a [PushProvider].
typedef PushUnsubscribe = void Function();

const _tokenKey =
    StorageKey<String>('com.syzygy.push.deviceToken', StringStorageCodec());

/// Vendor-independent push notifications.
abstract class PushProvider {
  /// Asks for permission; `false` without an adapter or on error.
  Future<bool> requestPermission();

  /// Stores [token] and tells the token listeners.
  void registerToken(String token);

  /// The registered token, or `null`.
  String? get deviceToken;

  /// Forgets the token and unregisters with the adapter.
  Future<void> unregister();

  /// Called with each new token, and with `null` on [unregister].
  PushUnsubscribe addTokenListener(void Function(String? token) listener);

  /// Called for notifications passed to [handleNotification].
  PushUnsubscribe addReceivedListener(
      void Function(NotificationPayload payload) listener);

  /// Called for taps. The latest tap that arrived before any tap listener is
  /// delivered once to the first one.
  PushUnsubscribe addTapListener(
      void Function(NotificationPayload payload) listener);

  /// Parses [raw] and delivers it to the received listeners.
  NotificationPayload handleNotification(Object? raw);

  /// Parses [raw] and delivers it to the tap listeners.
  NotificationPayload handleNotificationTap(Object? raw);
}

/// [PushProvider] driven by an app-supplied [PushPlatformAdapter].
///
/// With a [StorageProvider] the device token is kept under
/// `com.syzygy.push.deviceToken` until [unregister].
class AdapterPushProvider implements PushProvider {
  final PushPlatformAdapter? _adapter;
  final LoggerProtocol? _logger;
  final StorageProvider? _storage;
  late final Future<void> _restored;
  Future<void> _writes = Future<void>.value();
  bool _tokenChanged = false;

  final _tokenListeners = <void Function(String?)>[];
  final _receivedListeners = <void Function(NotificationPayload)>[];
  final _tapListeners = <void Function(NotificationPayload)>[];
  NotificationPayload? _pendingTap;
  String? _token;
  int _generation = 0;

  /// Creates an [AdapterPushProvider] and starts restoring the stored token.
  AdapterPushProvider({
    PushPlatformAdapter? adapter,
    StorageProvider? storage,
    LoggerProtocol? logger,
  })  : _adapter = adapter,
        _storage = storage,
        _logger = logger {
    _restored = _restore();
  }

  /// Completes when the stored token has been read.
  Future<void> restore() => _restored;

  /// Completes when all pending storage writes have finished.
  Future<void> flush() => _writes;

  Future<void> _restore() async {
    try {
      final stored = await _storage?.get<String>(_tokenKey);
      // A token registered or removed meanwhile wins.
      if (!_tokenChanged) _token = stored;
    } catch (e) {
      _logger?.error('PushProvider: could not restore the token',
          error: redactError(e));
    }
  }

  void _write(Future<void> Function(StorageProvider storage) write) {
    final storage = _storage;
    if (storage == null) return;
    _writes = _writes.then((_) => write(storage)).catchError((Object e) {
      _logger?.error('PushProvider: storage write failed',
          error: redactError(e));
    });
  }

  @override
  Future<bool> requestPermission() async {
    final adapter = _adapter;
    if (adapter == null) return false;
    final generation = _generation;
    final bool granted;
    try {
      granted = await adapter.requestPermission();
    } catch (e) {
      _logger?.error('PushProvider: permission request failed',
          error: redactError(e));
      return false;
    }
    if (!granted) return false;
    try {
      final token = await adapter.getToken();
      // Skip if unregister() was called while waiting.
      if (token != null && generation == _generation) registerToken(token);
    } catch (e) {
      _logger?.error('PushProvider: could not get the device token',
          error: redactError(e));
    }
    return true;
  }

  @override
  void registerToken(String token) {
    _token = token;
    _tokenChanged = true;
    _write((storage) => storage.set<String>(token, _tokenKey));
    _emit<String?>(_tokenListeners, token);
  }

  @override
  String? get deviceToken => _token;

  @override
  Future<void> unregister() async {
    _generation++;
    _token = null;
    _tokenChanged = true;
    _write((storage) => storage.remove<String>(_tokenKey));
    _pendingTap = null;
    _emit<String?>(_tokenListeners, null);
    try {
      await _adapter?.unregister();
    } catch (e) {
      _logger?.error('PushProvider: unregister failed', error: redactError(e));
    }
  }

  @override
  PushUnsubscribe addTokenListener(void Function(String? token) listener) =>
      _add(_tokenListeners, listener);

  @override
  PushUnsubscribe addReceivedListener(
          void Function(NotificationPayload payload) listener) =>
      _add(_receivedListeners, listener);

  @override
  PushUnsubscribe addTapListener(
      void Function(NotificationPayload payload) listener) {
    final unsubscribe = _add(_tapListeners, listener);
    final pending = _pendingTap;
    if (pending != null) {
      _pendingTap = null;
      _emit(_tapListeners, pending);
    }
    return unsubscribe;
  }

  @override
  NotificationPayload handleNotification(Object? raw) {
    final payload = NotificationPayload.fromRaw(raw);
    _emit(_receivedListeners, payload);
    return payload;
  }

  @override
  NotificationPayload handleNotificationTap(Object? raw) {
    final payload = NotificationPayload.fromRaw(raw);
    if (_tapListeners.isEmpty) {
      _pendingTap = payload;
    } else {
      _emit(_tapListeners, payload);
    }
    return payload;
  }

  /// Removes all listeners.
  void dispose() {
    _tokenListeners.clear();
    _receivedListeners.clear();
    _tapListeners.clear();
  }

  static PushUnsubscribe _add<V>(
      List<void Function(V)> listeners, void Function(V) listener) {
    // A wrapper, so that each handle removes only its own registration.
    void entry(V value) => listener(value);
    listeners.add(entry);
    return () => listeners.remove(entry);
  }

  void _emit<V>(List<void Function(V)> listeners, V value) {
    for (final listener in listeners.toList()) {
      try {
        listener(value);
      } catch (e) {
        _logger?.error('PushProvider: listener failed', error: redactError(e));
      }
    }
  }
}
