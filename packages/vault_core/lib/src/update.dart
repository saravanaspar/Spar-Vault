import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Ed25519 key that every update must be signed with. The private half exists
/// only as a repository secret and in the owner's offline copy.
/// `scripts/release_tools.py` refuses to publish with any other key.
const updatePublicKey = 'dhuu+0dKFyT2Wb3RmEQ1vIbu2jAvMlelBlGXpYNTd+E=';

/// A problem worth explaining to the user as it is.
class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class UpdateFile {
  const UpdateFile(this.name, this.size, this.sha256);
  final String name, sha256;
  final int size;
}

/// A published version whose signature was checked.
class SignedUpdate {
  const SignedUpdate._(this.version, this.build, this.files);
  final String version;
  final int build;

  /// Keyed by platform: android, linux, macos or windows.
  final Map<String, UpdateFile> files;

  static const _untrusted = UpdateFailure(
    'This update is not signed by Spar Vault, so it was not used.',
  );
  static const _maxFileBytes = 300 * 1024 * 1024;

  /// Checks the signature before it looks at anything the update says.
  static Future<SignedUpdate> open(
    String text, {
    String publicKey = updatePublicKey,
  }) async {
    final Object? signed;
    try {
      final outer = jsonDecode(text) as Map;
      signed = outer['update'];
      final valid = await Ed25519().verify(
        utf8.encode(signed as String),
        signature: Signature(
          base64Decode(outer['signature'] as String),
          publicKey: SimplePublicKey(
            base64Decode(publicKey),
            type: KeyPairType.ed25519,
          ),
        ),
      );
      if (!valid) throw _untrusted;
    } catch (_) {
      throw _untrusted;
    }
    try {
      final data = jsonDecode(signed) as Map;
      final version = data['version'] as String, build = data['build'] as int;
      if (data['app'] != 'spar-vault' || build < 1) throw _untrusted;
      _parts('$version+$build');
      return SignedUpdate._(version, build, {
        for (final item in (data['files'] as Map).entries)
          item.key as String: _file(item.value as Map, version),
      });
    } catch (_) {
      throw const UpdateFailure('The update information could not be read.');
    }
  }

  static UpdateFile _file(Map data, String version) {
    final file = UpdateFile(
      data['name'] as String,
      data['size'] as int,
      data['sha256'] as String,
    );
    if (!RegExp(
          '^Spar_Vault_${RegExp.escape(version)}_[A-Za-z0-9_]+'
          r'\.(apk|zip|tar\.gz)$',
        ).hasMatch(file.name) ||
        file.size < 1 ||
        file.size > _maxFileBytes ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(file.sha256)) {
      throw const FormatException();
    }
    return file;
  }

  /// Compares with an installed `X.Y.Z+build`. Older versions are never offered.
  bool isNewerThan(String installed) {
    final ours = _parts(installed), theirs = _parts('$version+$build');
    for (var i = 0; i < ours.length; i++) {
      if (ours[i] != theirs[i]) return theirs[i] > ours[i];
    }
    return false;
  }

  static List<int> _parts(String version) {
    final match = RegExp(
      r'^(\d{1,6})\.(\d{1,6})\.(\d{1,6})\+(\d{1,9})$',
    ).firstMatch(version);
    if (match == null) throw const FormatException();
    return [for (var i = 1; i <= 4; i++) int.parse(match.group(i)!)];
  }
}

Future<String> sha256Hex(Stream<List<int>> bytes) async {
  final sink = Sha256().newHashSink();
  await for (final chunk in bytes) {
    sink.add(chunk);
  }
  sink.close();
  return [
    for (final byte in (await sink.hash()).bytes)
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
}
