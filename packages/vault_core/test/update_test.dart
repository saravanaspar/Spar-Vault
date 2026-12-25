import 'dart:convert';

import 'package:test/test.dart';
import 'package:vault_core/vault_core.dart';

// Signed by OpenSSL, as releases are, with a key made for this test only.
const testKey = 'qoIlT+dOepsh/YQjexlwVE0GL2OTW3wq9EjhumbjrgI=';
const signature =
    'MxtiQaVYbNC73YYblUOfneg5OPn/OL1/MiMURBGK+GwNRvtgm0TmXn31gcq0ovyoxRnchWYo66OaW13kWC3UCQ==';
const update =
    '{"app":"spar-vault","version":"0.3.0","build":13,"files":{"android":{"name":"Spar_Vault_0.3.0_Android.apk","size":3,"sha256":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}}}';

String signed({String text = update, String proof = signature}) =>
    jsonEncode({'update': text, 'signature': proof});

final untrusted = throwsA(
  isA<UpdateFailure>().having((e) => e.message, 'message', contains('signed')),
);

void main() {
  test('an update signed with the right key is accepted', () async {
    final result = await SignedUpdate.open(signed(), publicKey: testKey);
    expect(result.version, '0.3.0');
    expect(result.files['android']!.name, 'Spar_Vault_0.3.0_Android.apk');
    expect(result.files['linux'], isNull);
  });

  test('changed, unsigned or differently signed updates are refused', () {
    for (final text in [
      signed(text: update.replaceFirst('0.3.0', '0.4.0')),
      signed(proof: base64Encode(List.filled(64, 0))),
      signed(proof: ''),
      '{}',
      'not json',
      update,
    ]) {
      expect(SignedUpdate.open(text, publicKey: testKey), untrusted);
    }
    // The key built into the app did not sign this one.
    expect(SignedUpdate.open(signed()), untrusted);
  });

  test('only a higher version counts as newer', () async {
    final result = await SignedUpdate.open(signed(), publicKey: testKey);
    for (final older in ['0.2.9+12', '0.2.10+99', '0.3.0+12']) {
      expect(result.isNewerThan(older), isTrue, reason: older);
    }
    for (final same in ['0.3.0+13', '0.3.0+14', '0.10.0+1', '1.0.0+1']) {
      expect(result.isNewerThan(same), isFalse, reason: same);
    }
  });

  test('downloads are compared by SHA-256', () async {
    expect(
      await sha256Hex(
          Stream.fromIterable([utf8.encode('a'), utf8.encode('bc')])),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });
}
