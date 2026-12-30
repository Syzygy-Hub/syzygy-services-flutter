/// Whether a process with these properties runs in the iOS simulator.
///
/// Dart gives an iOS app an empty environment, so the `SIMULATOR_*` variables
/// are not there. The simulator does run apps from its own folder on the Mac,
/// `.../CoreSimulator/Devices/<id>/...`, which no device has.
bool isSimulatorProcess({
  required bool isIOS,
  required String executable,
  required Map<String, String> environment,
}) =>
    (isIOS && executable.contains('/CoreSimulator/Devices/')) ||
    environment.containsKey('SIMULATOR_DEVICE_NAME') ||
    environment.containsKey('SIMULATOR_UDID');
