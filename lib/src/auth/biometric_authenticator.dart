/// Biometric prompt supplied by the app (for example with `local_auth`).
///
/// See the README for an adapter.
///
/// This is a yes/no check inside the app. It does not encrypt or bind the stored
/// token, and a rooted, jailbroken or modified app can bypass it, so the server
/// must verify anything sensitive. Which biometrics count is decided by your
/// adapter.
abstract class BiometricAuthenticator {
  /// Whether biometrics can be used right now.
  bool isAvailable();

  /// Shows the prompt with [reason]; returns `true` only on success.
  Future<bool> authenticate(String reason);
}
