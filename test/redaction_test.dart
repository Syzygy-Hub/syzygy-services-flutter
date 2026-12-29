import 'package:syzygy_foundation_flutter/syzygy_foundation_flutter.dart';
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

  group('text that starts with a URL', () {
    // Input, then output; null means unchanged.
    const pairs = <String, String?>{
      'https://h.test/p?password=correct horse':
          'https://h.test/p?password=<redacted>',
      'https://h.test/p?password=a b&page=2':
          'https://h.test/p?password=<redacted>&page=2',
      'https://user:my pass@h.test/p': 'https://<redacted>@h.test/p',
      'https://a.test/x then https://u:p@b.test/y':
          'https://a.test/x then https://<redacted>@b.test/y',
      'https://h.test/p?page=2 returned 500': null,
      '  https://h.test/?token=a b': '  https://h.test/?token=<redacted>',
    };
    for (final MapEntry(:key, :value) in pairs.entries) {
      test("'$key'", () {
        final expected = value ?? key;
        expect(redactText(key), expected);
        expect(redactText(expected), expected);
        expect(redactMap({'link': key}), {'link': expected});
        expect(
          redactProperties({
            'deep': AnalyticsValue.object({
              'list': AnalyticsValue.list([AnalyticsValue.string(key)]),
            }),
          }),
          {
            'deep': {
              'list': [expected],
            },
          },
        );
      });
    }

    test('any white space may come first, and is kept', () {
      expect(redactText('\n\t https://h.test/?pin=1 "2'),
          '\n\t https://h.test/?pin=<redacted>');
    });

    test('text that starts with anything else is read as before', () {
      for (final first in ['at ', '"', '1', '(']) {
        expect(redactText('${first}https://h.test/?pin=1 2'),
            '${first}https://h.test/?pin=<redacted> 2');
      }
    });
  });

  group('error text with a message that starts with a URL', () {
    const url = 'https://h.test/?password=correct horse';
    const clean = 'https://h.test/?password=<redacted>';

    test("Dart's own errors", () {
      final errors = <Object>[
        Exception(url),
        const FormatException(url),
        const FormatException(url, 'source', 2),
        StateError(url),
        ArgumentError(url),
        ArgumentError.value(1, 'name', url),
        UnsupportedError(url),
        UnimplementedError(url),
        RangeError(url),
        AssertionError(url),
      ];
      for (final error in errors) {
        final text = '$error';
        final prefix = text.substring(0, text.indexOf('https'));
        expect(redactError(error), '$prefix$clean', reason: text);
      }
    });

    test('codes, generic types, causes and userinfo', () {
      expect(redactErrorText('MyError<int>(code): $url'),
          'MyError<int>(code): $clean');
      expect(redactErrorText('Outer: failed: Exception: $url'),
          'Outer: failed: Exception: $clean');
      expect(
          redactErrorText('A: https://a.test/x\nCaused by: '
              'B: https://user:my pass@h.test/p'),
          'A: https://a.test/x\nCaused by: B: https://<redacted>@h.test/p');
      expect(redactErrorText('A: https://h.test/?pin=1 B: C: https://x/ 2'),
          'A: https://h.test/?pin=<redacted>');
    });

    test('a stack trace keeps its frames', () {
      expect(redactTrace('Exception: $url\n#0  main (a.dart:1)\n#1  b'),
          'Exception: $clean\n#0  main (a.dart:1)\n#1  b');
      expect(redactTrace('E: $url\n    at main\nCaused by: F: $url\n\tat b'),
          'E: $clean\n    at main\nCaused by: F: $clean\n\tat b');
    });

    test('other text is unchanged', () {
      for (final text in [
        'Exception: https://h.test/p?page=2 returned 500',
        'Exception: no url',
      ]) {
        expect(redactErrorText(text), text);
        expect(redactTrace(text), text);
      }
      expect(redactErrorText('could not open: https://h.test/?pin=1 now'),
          'could not open: https://h.test/?pin=<redacted> now');
    });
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
      'a token and spaces': 'https://h.test/?token='.padRight(100000),
      'a token and more URLs':
          'https://h.test/?token=${'https://' * 12497}'.padRight(100000, 'a'),
      'a URL and more URLs':
          'https://h.test/ ${'https:// ' * 11109}'.padRight(100000, 'a'),
      for (final unit in [
        'a: ', 'a: https://b?c ', 'a: a<', 'a: a(', '\n ', '\n#0', //
        'A: https://h.test/?pin=1 ', 'a: b://\n',
      ])
        '"${unit.replaceAll('\n', r'\n')}" repeated':
            (unit * (100000 ~/ unit.length)).padRight(100000),
      'a type name, a token and spaces':
          'Exception: https://h.test/?token='.padRight(100000),
      'https:// repeated': 'https://' * 12500,
      'spaces, then a URL': 'https://h.test/?token=a'.padLeft(100000),
      'spaces': ' ' * 100000,
    };
    for (final entry in inputs.entries) {
      test(entry.key, () {
        expect(entry.value.length, inInclusiveRange(99999, 100000));
        for (final run in [
          redactText,
          redactUrl,
          redactErrorText,
          redactTrace,
        ]) {
          final watch = Stopwatch()..start();
          run(entry.value);
          expect(watch.elapsedMilliseconds, lessThan(1000));
        }
      });
    }
  });
}
