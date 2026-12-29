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

  group('the pairs of the shared specification', () {
    // Input, then output; null means unchanged.
    const pairs = <String, String?>{
      'https://user:pw@h.test/p': 'https://<redacted>@h.test/p',
      'https://a@b@h.test/': 'https://<redacted>@h.test/',
      'https://h.test/a@b?x=1': null,
      'https://h.test?email=a@b.com': 'https://h.test?email=<redacted>',
      'https://h.test/p?token=abc&page=2':
          'https://h.test/p?token=<redacted>&page=2',
      'https://h.test/p?ids=1,2&key=k1&sig=s1':
          'https://h.test/p?ids=1,2&key=<redacted>&sig=<redacted>',
      'https://h.test/p?a=1;token=x': 'https://h.test/p?a=1;token=<redacted>',
      'https://h.test/p?access%5Ftoken=x':
          'https://h.test/p?access%5Ftoken=<redacted>',
      'https://h.test/p?q=a+b&flag': null,
      'https://h.test/#/cb?token=x': 'https://h.test/#<redacted>',
      'https://h.test/#': null,
      'Failed GET https://h.test/p?api_key=abc (500)':
          'Failed GET https://h.test/p?api_key=<redacted> (500)',
      '"https://h.test/p?password=a,b}c" done':
          '"https://h.test/p?password=<redacted>" done',
      'from https://a.test/?otp=1 to wss://u@b.test/x':
          'from https://a.test/?otp=<redacted> to wss://<redacted>@b.test/x',
      '1https://h.test/?token=x': '1https://h.test/?token=<redacted>',
      'no url: token=abc': null,
    };
    for (final MapEntry(:key, :value) in pairs.entries) {
      test(key, () {
        final expected = value ?? key;
        expect(redactText(key), expected);
        // Those that are one URL, as the request logger sees them.
        if (key.startsWith('https://')) expect(redactUrl(key), expected);
      });
    }
  });

  test('redactUrl reads the whole string as one URL', () {
    expect(redactUrl('https://h.test/p?password=correct horse'),
        'https://h.test/p?password=<redacted>');
    expect(redactUrl('https://h.test/p?password="a b"&q=1'),
        'https://h.test/p?password=<redacted>&q=1');
  });

  test('an existing <redacted> is left as it is', () {
    for (final done in [
      'https://h.test/p?token=<redacted>',
      'https://<redacted>@h.test/p',
      'https://h.test/#<redacted>',
      'GET https://h.test/p?token=<redacted>&a=1 failed',
      '<https://h.test/p?token=<redacted>>',
    ]) {
      expect(redactText(done), done);
      if (done.startsWith('https')) expect(redactUrl(done), done);
    }
    expect(redactText('https://h.test/p?token=<redacted>abc'),
        'https://h.test/p?token=<redacted>');
  });

  test('a name starts after ?, & or ;', () {
    expect(redactUrl('https://h?token=a;page=2&q=1'),
        'https://h?token=<redacted>&q=1');
    expect(redactUrl('https://h?next=/p?token=x'),
        'https://h?next=/p?token=<redacted>');
  });

  group('linear time on 100,000 characters', () {
    final inputs = {
      for (final unit in ['a', 'a?', '?a', 'a://', '@', 'a;', '?a;'])
        unit: unit * (100000 ~/ unit.length),
      'https:// and letters': 'https://${'a' * 99992}',
    };
    for (final entry in inputs.entries) {
      test(entry.key, () {
        expect(entry.value.length, inInclusiveRange(99999, 100000));
        for (final run in [redactText, redactUrl]) {
          final watch = Stopwatch()..start();
          run(entry.value);
          expect(watch.elapsedMilliseconds, lessThan(1000));
        }
      });
    }
  });
}
