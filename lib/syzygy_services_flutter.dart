/// Syzygy Services Flutter — concrete I/O implementations.
///
/// This library provides platform-level service implementations that fulfil
/// Foundation contracts. Import this in your application layer; depend on
/// the Foundation contracts in your domain layer. Test doubles are in
/// `package:syzygy_services_flutter/testing.dart`.
library;

export 'src/analytics/analytics_provider.dart';
export 'src/auth/auth_provider.dart';
export 'src/auth/biometric_authenticator.dart';
export 'src/auth/token_refresh_config.dart';
export 'src/connectivity/connectivity_providers.dart';
export 'src/connectivity/url_connectivity_check.dart';
export 'src/crashreporting/crash_reporter.dart';
export 'src/deviceservices/device_provider.dart';
export 'src/filemanagement/file_provider.dart';
export 'src/networking/authenticated_client.dart';
export 'src/networking/http_transport.dart';
export 'src/networking/network_client.dart' hide NoRedirectRequest;
export 'src/persistence/secure_storage.dart';
export 'src/pushnotifications/push_provider.dart';
export 'src/remoteconfig/remote_config_provider.dart';
export 'src/version.dart';
export 'src/websocket/websocket_provider.dart';
