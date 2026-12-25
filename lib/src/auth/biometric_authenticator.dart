/// Biometric prompt supplied by the app (for example with `local_auth`).
///
/// See the README for an adapter.
abstract class BiometricAuthenticator {
  /// Whether biometrics can be used right now.
  bool isAvailable();

  /// Shows the prompt with [reason]; returns `true` only on success.
  Future<bool> authenticate(String reason);
}
