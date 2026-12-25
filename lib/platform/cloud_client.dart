import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:vault_core/vault_core.dart';

import 'cloud_copy.dart';

/// Keeps encrypted copies on the site the user hosts, see hosting/worker.mjs.
/// No address is built in: the account holds the code and address they entered.
class CloudClient {
  CloudClient({this.scheme = 'https'});

  /// Tests use a local server without a certificate.
  final String scheme;
  static const _maxListBytes = 4194304;

  /// Newest first. Null means the backup code was refused.
  Future<List<CloudCopy>?> copies(String account) =>
      _send('GET', account, '', (response) async {
        if (response.statusCode == HttpStatus.unauthorized) return null;
        final reply = jsonDecode(await _text(response, _maxListBytes)) as Map;
        return [
          for (final copy in (reply['copies'] as List).cast<Map>())
            CloudCopy(
              copy['name'] as String,
              copy['size'] as int,
              copy['nonce'] as String?,
            ),
        ];
      });

  Future<String> read(String account, String name) {
    if (!RegExp(r'^[a-f0-9]{32}/[0-9]{13}-[0-9]{1,16}\.svlt$').hasMatch(name)) {
      throw const FormatException('That copy has an unexpected name.');
    }
    return _send(
      'GET',
      account,
      name,
      (response) => _text(response, maxEnvelopeBytes),
    );
  }

  Future<void> save(String account, String snapshot, String id) {
    checkId(id);
    return _send(
      'PUT',
      account,
      id,
      (response) => _text(response, _maxListBytes),
      body: utf8.encode(snapshot),
    );
  }

  /// Removes every copy of this vault except the newest.
  Future<void> trim(String account, String id) {
    checkId(id);
    return _send(
      'DELETE',
      account,
      id,
      (response) => _text(response, _maxListBytes),
    );
  }

  Future<T> _send<T>(
    String method,
    String account,
    String path,
    Future<T> Function(HttpClientResponse response) read, {
    List<int>? body,
  }) async {
    final (code, site) = splitCloudAccount(account);
    if (normalizeBackupCode(code) != code ||
        site == null ||
        normalizeSite(site) != site) {
      throw const FormatException('Turn cloud backup off and on again.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      return await () async {
        final request = await client.openUrl(
          method,
          Uri.parse('$scheme://$site/backup/$path'),
        );
        // A redirect could hand the backup code to another server.
        request.followRedirects = false;
        request.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer $code')
          ..set(HttpHeaders.userAgentHeader, 'Spar-Vault');
        if (body != null) {
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok &&
            !(method == 'GET' &&
                path.isEmpty &&
                response.statusCode == HttpStatus.unauthorized)) {
          throw HttpException('Status ${response.statusCode}');
        }
        return await read(response);
      }().timeout(const Duration(minutes: 2));
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _text(HttpClientResponse response, int limit) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > limit) throw const HttpException('Reply too large');
    }
    return utf8.decode(bytes.takeBytes());
  }
}
