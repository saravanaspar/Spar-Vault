import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spar_vault/platform/cloud_client.dart';
import 'package:spar_vault/platform/cloud_copy.dart';

void main() {
  final code = 'ABCDEFGHIJKLMNOPQRST', id = 'a' * 32;
  final name = '$id/1766640000000-12.svlt';
  late HttpServer server;
  late String account;
  final requests = <String>[];
  late void Function(HttpRequest request, String body) answer;

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    account = '$code@127.0.0.1:${server.port}';
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      requests.add(
        '${request.method} ${request.uri.path} ${request.headers.value('authorization')} $body',
      );
      answer(request, body);
      await request.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  test('saves, lists, reads and trims with the code in a header', () async {
    final cloud = CloudClient(scheme: 'http');
    answer = (request, _) => request.response.write(
      request.uri.path == '/backup/'
          ? '{"copies":[{"name":"$name","size":17}]}'
          : 'snapshot',
    );
    await cloud.save(account, '{"encrypted":true}', id);
    final copies = await cloud.copies(account);
    expect(copies!.single.name, name);
    expect(await cloud.read(account, name), 'snapshot');
    await cloud.trim(account, id);
    expect(requests, [
      'PUT /backup/$id Bearer $code {"encrypted":true}',
      'GET /backup/ Bearer $code ',
      'GET /backup/$name Bearer $code ',
      'DELETE /backup/$id Bearer $code ',
    ]);
  });

  test('a refused code is told apart from a failed save', () async {
    final cloud = CloudClient(scheme: 'http');
    answer = (request, _) => request.response.statusCode = 401;
    expect(await cloud.copies(account), isNull);
    await expectLater(
      cloud.save(account, '{}', id),
      throwsA(isA<HttpException>()),
    );
  });

  test('the code never follows a redirect', () async {
    answer = (request, _) {
      request.response.statusCode = 302;
      request.response.headers.set('location', '/elsewhere');
    };
    await expectLater(
      CloudClient(scheme: 'http').copies(account),
      throwsA(isA<HttpException>()),
    );
    expect(requests, hasLength(1));
  });

  test('nothing is sent without a complete account or to odd names', () async {
    final cloud = CloudClient(scheme: 'http');
    answer = (_, _) {};
    for (final bad in [
      code,
      'short@127.0.0.1:${server.port}',
      '$code@',
      '$code@127.0.0.1:${server.port}/other',
      '$code@me@127.0.0.1:${server.port}',
    ]) {
      await expectLater(
        cloud.save(bad, '{}', id),
        throwsA(isA<FormatException>()),
        reason: bad,
      );
    }
    expect(() => cloud.read(account, '../secret'), throwsFormatException);
    expect(requests, isEmpty);
  });

  test('site addresses are accepted as people type or paste them', () {
    for (final typed in [
      'vault.example.com',
      ' Vault.Example.com ',
      'https://vault.example.com',
      'https://vault.example.com/#/settings',
    ]) {
      expect(normalizeSite(typed), 'vault.example.com', reason: typed);
    }
    expect(normalizeSite('vault.example.com:8443'), 'vault.example.com:8443');
    for (final refused in [
      '',
      'http://vault.example.com',
      'https://user@vault.example.com',
      'two words',
      'file:///etc/hosts',
    ]) {
      expect(normalizeSite(refused), isNull, reason: refused);
    }
  });
}
