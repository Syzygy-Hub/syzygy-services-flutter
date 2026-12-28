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

  test('the added keys are redacted', () {
    const keys = 'passwd pwd passcode pin otp api_secret API-Token authToken '
        'session_token bearer_token private_token private-key secret_key '
        'secret_access_key access_key csrf_token X-CSRF-Token X-Auth-Token '
        'device_token push_token fcm_token code_verifier client_assertion '
        'assertion X-Goog-Api-Key subscription-key Ocp-Apim-Subscription-Key '
        'signature X-Amz-Signature X-Amz-Security-Token X-Amz-Credential '
        'card_number credit_card cvv cvc SSN';
    for (final key in keys.split(' ')) {
      expect(redact(key, 'v'), kRedacted, reason: key);
    }
  });

  test('key and sig are redacted in URLs only', () {
    expect(isSensitiveKey('key'), isFalse);
    expect(isSensitiveKey('sig'), isFalse);
    expect(redactUrl('https://h.com/a?KEY=1&s-ig=2&monkey=3'),
        'https://h.com/a?KEY=<redacted>&s-ig=<redacted>&monkey=3');
    expect(redactUrl('https://h.com/#key=1'), 'https://h.com/#<redacted>');
  });

  test('finds URLs inside text', () {
    expect(
      redactText('a https://u@h.com?pin=1 b "x://y?otp=2" 1https://h?cvv=3.'),
      'a https://<redacted>@h.com?pin=<redacted> b "x://y?otp=<redacted>" '
      '1https://h?cvv=<redacted>',
    );
    for (final plain in [':// a', '12://x', 'x:// y', 'no url', 'x://']) {
      expect(redactText(plain), plain);
    }
    expect(redactText('a://b://c?pwd=1'), 'a://b://c?pwd=<redacted>');
  });

  group('linear time on 100,000 characters', () {
    final inputs = {
      for (final unit in ['a', 'a?', '?a', 'a://', '@'])
        unit: unit * (100000 ~/ unit.length),
      'https:// and letters': 'https://${'a' * 99992}',
    };
    for (final entry in inputs.entries) {
      test(entry.key, () {
        expect(entry.value.length, 100000);
        for (final run in [redactText, redactUrl]) {
          final watch = Stopwatch()..start();
          run(entry.value);
          expect(watch.elapsedMilliseconds, lessThan(1000));
        }
      });
    }
  });
}
