import 'dart:io';

/// Whether this process runs in the iOS simulator or the Android emulator.
/// Read once: on Android it starts a short process.
final bool isSimulatorProcess = isSimulator(
  isIOS: Platform.isIOS,
  executable: Platform.resolvedExecutable,
  environment: Platform.environment,
  androidHardware: Platform.isAndroid ? _androidHardware() : null,
);

/// The names of the emulator's virtual hardware: ranchu since Android 7,
/// goldfish before.
const _emulatorHardware = {'ranchu', 'goldfish'};

/// The rule behind [isSimulatorProcess].
///
/// - iOS: Dart gives an app an empty environment, so the `SIMULATOR_*`
///   variables are not there. The simulator does run apps from its own folder on
///   the Mac, `.../CoreSimulator/Devices/<id>/...`, which no device has.
/// - Android: [androidHardware], the value of `Build.HARDWARE`.
bool isSimulator({
  required bool isIOS,
  required String executable,
  required Map<String, String> environment,
  required String? androidHardware,
}) =>
    (isIOS && executable.contains('/CoreSimulator/Devices/')) ||
    environment.containsKey('SIMULATOR_DEVICE_NAME') ||
    environment.containsKey('SIMULATOR_UDID') ||
    _emulatorHardware.contains(androidHardware?.trim().toLowerCase());

/// `Build.HARDWARE`, which is this system property; null when it cannot be read.
String? _androidHardware() {
  try {
    final result = Process.runSync('/system/bin/getprop', ['ro.hardware']);
    return result.exitCode == 0 ? '${result.stdout}' : null;
  } catch (_) {
    return null;
  }
}
