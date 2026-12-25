import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spar_vault/app/version.dart';
import 'package:spar_vault/platform/updater.dart';
import 'package:spar_vault/ui/update_dialog.dart';
import 'package:vault_core/vault_core.dart';

// Signed by OpenSSL with a key made for tests only. The Android file is 'abc'.
const testKey = 'qoIlT+dOepsh/YQjexlwVE0GL2OTW3wq9EjhumbjrgI=';
const signature =
    'MxtiQaVYbNC73YYblUOfneg5OPn/OL1/MiMURBGK+GwNRvtgm0TmXn31gcq0ovyoxRnchWYo66OaW13kWC3UCQ==';
const update =
    '{"app":"spar-vault","version":"0.3.0","build":13,"files":{"android":{"name":"Spar_Vault_0.3.0_Android.apk","size":3,"sha256":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}}}';
final info = jsonEncode({'update': update, 'signature': signature});
const apk = 'Spar_Vault_0.3.0_Android.apk';

class FakeUpdater extends AppUpdater {
  FakeUpdater(this.answers) : super(platform: 'android');

  /// Texts are results, failures are thrown, and null means up to date.
  final List<Object?> answers;
  bool cancelled = false;
  Object? _next() {
    final answer = answers.removeAt(0);
    if (answer is UpdateFailure) throw answer;
    return answer;
  }

  @override
  Future<String?> check(String installed) async => _next() as String?;
  @override
  Future<String> install(void Function(double) onProgress) async {
    onProgress(0.5);
    return _next()! as String;
  }

  @override
  void cancel() => cancelled = true;
}

Matcher failure(String text) => throwsA(
  isA<UpdateFailure>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  group('downloads', () {
    late HttpServer server;
    late Directory folder;
    late Map<String, String> files;
    late List<String> asked;
    final sent = <String, Object?>{};

    AppUpdater updater([String platform = 'android']) => AppUpdater(
      source: 'http://127.0.0.1:${server.port}',
      publicKey: testKey,
      platform: platform,
      folder: folder,
    );

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null;
      folder = await Directory.systemTemp.createTemp('spar-update-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      asked = [];
      files = {
        '/latest/download/update.json': info,
        '/download/v0.3.0/$apk': 'abc',
      };
      server.listen((request) async {
        asked.add(request.uri.path);
        final body = files[request.uri.path];
        request.response.statusCode = body == null ? 404 : 200;
        request.response.write(body ?? '');
        await request.response.close();
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('spar/integrations'), (
            call,
          ) async {
            sent[call.method] = call.arguments;
            return 'installed';
          });
    });
    tearDown(() async {
      await server.close(force: true);
      await folder.delete(recursive: true);
      sent.clear();
    });

    test(
      'a signed newer version is downloaded, checked and installed',
      () async {
        final app = updater();
        expect(await app.check('0.2.9+12'), '0.3.0');
        final seen = <double>[];
        expect(await app.install(seen.add), contains('installed'));
        expect(seen.last, 1);
        final file = File('${folder.path}/$apk');
        expect(sent['installUpdate'], {'path': file.path});
        expect(await file.readAsString(), 'abc');
      },
    );

    test('nothing is downloaded when this version is the newest', () async {
      expect(await updater().check('0.3.0+13'), isNull);
      expect(asked, ['/latest/download/update.json']);
    });

    test('a file that differs from the signed one is deleted', () async {
      for (final wrong in ['abd', 'ab', 'abcd']) {
        files['/download/v0.3.0/$apk'] = wrong;
        final app = updater();
        await app.check('0.2.9+12');
        await expectLater(app.install((_) {}), failure('does not match'));
        expect(folder.listSync(), isEmpty, reason: wrong);
      }
      expect(sent, isEmpty);
    });

    test('unsigned, missing and unreachable updates are explained', () async {
      files['/latest/download/update.json'] = info.replaceFirst(
        '0.3.0',
        '9.0.0',
      );
      await expectLater(updater().check('0.2.9+12'), failure('not signed'));
      files.remove('/latest/download/update.json');
      await expectLater(updater().check('0.2.9+12'), failure('published yet'));
      files['/latest/download/update.json'] = info;
      await expectLater(
        updater('linux').check('0.2.9+12'),
        failure('no download'),
      );
      final app = updater();
      await server.close(force: true);
      await expectLater(app.check('0.2.9+12'), failure('connection'));
    });
  });

  Future<void> open(WidgetTester tester, AppUpdater updater) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UpdateDialog(updater: updater, touch: () {}),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the update dialog leads from checking to installed', (
    tester,
  ) async {
    final updater = FakeUpdater([
      '0.3.0',
      const UpdateFailure('Allow Spar Vault to install apps.'),
      'The update is installed.',
    ]);
    await open(tester, updater);
    expect(find.textContaining('Version 0.3.0 is available'), findsOneWidget);
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Allow Spar Vault'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('The update is installed.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(updater.cancelled, isTrue);
  });

  testWidgets('the update dialog says when nothing is newer', (tester) async {
    await open(tester, FakeUpdater([null]));
    expect(
      find.textContaining('newest version, ${appVersion.split('+').first}'),
      findsOneWidget,
    );
    expect(find.byType(FilledButton), findsNothing);
  });
}
