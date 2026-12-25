// Kept free of dart:io so CI can also run it in a browser, where integers and
// byte writes behave differently: dart test -p chrome test/totp_test.dart
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vault_core/vault_core.dart';

String base32(String value) {
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var buffer = 0, bits = 0;
  final out = StringBuffer();
  for (final b in utf8.encode(value)) {
    buffer = (buffer << 8) | b;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out.write(chars[(buffer >> bits) & 31]);
      buffer &= (1 << bits) - 1;
    }
  }
  if (bits > 0) out.write(chars[(buffer << (5 - bits)) & 31]);
  return out.toString();
}

void main() {
  const times = [
    59,
    1111111109,
    1111111111,
    1234567890,
    2000000000,
    20000000000
  ];
  const vectors = {
    'SHA1': [
      '94287082',
      '07081804',
      '14050471',
      '89005924',
      '69279037',
      '65353130'
    ],
    'SHA256': [
      '46119246',
      '68084774',
      '67062674',
      '91819424',
      '90698825',
      '77737706'
    ],
    'SHA512': [
      '90693936',
      '25091201',
      '99943326',
      '93441116',
      '38618901',
      '47863826'
    ]
  };
  for (final alg in vectors.keys) {
    test('RFC 6238 all six $alg vectors', () async {
      final secret = alg == 'SHA1'
          ? '12345678901234567890'
          : alg == 'SHA256'
              ? '12345678901234567890123456789012'
              : '1234567890123456789012345678901234567890123456789012345678901234';
      final c = TotpConfig.parse(
          'otpauth://totp/test?secret=${base32(secret)}&algorithm=$alg&digits=8');
      try {
        for (var i = 0; i < times.length; i++) {
          expect(
              await c.code(DateTime.fromMillisecondsSinceEpoch(times[i] * 1000,
                  isUtc: true)),
              vectors[alg]![i]);
        }
      } finally {
        c.destroy();
      }
    });
  }
  test('TOTP malformed configurations fail closed', () {
    for (final v in [
      'otpauth://hotp/test?secret=JBSWY3DPEHPK3PXP',
      'not base32',
      'otpauth://totp/test?secret=JBSWY3DPEHPK3PXP&digits=9',
      'otpauth://totp/test?secret=JBSWY3DPEHPK3PXP&period=0'
    ]) {
      expect(() => TotpConfig.parse(v), throwsFormatException);
    }
  });
  test('the code timer uses the configured period', () {
    final c = TotpConfig.parse(
        'otpauth://totp/test?secret=JBSWY3DPEHPK3PXP&period=60');
    expect(c.remaining(DateTime.fromMillisecondsSinceEpoch(0)), 60);
    expect(c.remaining(DateTime.fromMillisecondsSinceEpoch(59000)), 1);
    c.destroy();
  });
}
