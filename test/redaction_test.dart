import 'package:syzygy_services_flutter/src/internal/redaction_policy.dart';
import 'package:test/test.dart';

void main() {
  test('redact-keys', () {
    expect(
      [
        'Authorization',
        'X-API-Key',
        'access_token',
        'refreshToken',
        'page',
      ].map(isSensitiveKey),
      [true, true, true, true, false],
    );
  });

  test('redactUrl covers userinfo, query and fragment', () {
    expect(
      redactUrl('https://u:p@h.com/a?Client-Secret=1&q=2&flag#access_token=3'),
      'https://<redacted>@h.com/a?Client-Secret=<redacted>&q=2&flag#<redacted>',
    );
    expect(redactUrl('https://h.com/a@b'), 'https://h.com/a@b');
  });
}
