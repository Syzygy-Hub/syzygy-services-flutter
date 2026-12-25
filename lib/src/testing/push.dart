import '../pushnotifications/push_provider.dart';

/// [PushPlatformAdapter] that answers with fixed values.
class StubPushAdapter implements PushPlatformAdapter {
  /// Answer to [requestPermission].
  final bool granted;

  /// Answer to [getToken].
  final String? token;

  /// Number of [unregister] calls.
  int unregisterCount = 0;

  /// Creates a [StubPushAdapter].
  StubPushAdapter({this.granted = true, this.token});

  @override
  Future<bool> requestPermission() async => granted;

  @override
  Future<String?> getToken() async => token;

  @override
  Future<void> unregister() async => unregisterCount++;
}

/// [PushProvider] for tests and development: grants permission by default.
class InMemoryPushProvider extends AdapterPushProvider {
  /// Creates an [InMemoryPushProvider].
  InMemoryPushProvider({bool granted = true, String? token, super.storage})
      : super(adapter: StubPushAdapter(granted: granted, token: token));
}
