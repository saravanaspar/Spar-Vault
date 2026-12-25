import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spar_vault/app/vault_controller.dart';
import 'package:spar_vault/app/version.dart';
import 'package:spar_vault/features/files.dart';
import 'package:spar_vault/main.dart';
import 'package:spar_vault/platform/integrations.dart';
import 'package:spar_vault/ui/dialogs.dart';
import 'package:spar_vault/ui/entry_editor.dart';
import 'package:spar_vault/ui/format.dart';
import 'package:spar_vault/ui/toast.dart';
import 'package:spar_vault/ui/widgets.dart';
import 'package:vault_core/vault_core.dart';

class MemoryStore implements VaultStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String encrypted, {required String? expected}) async {
    if (value != expected) throw const ConcurrentVaultChange();
    value = encrypted;
  }
}

Finder field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

String? errorOf(WidgetTester tester, String label) =>
    tester.widget<TextField>(field(label)).decoration!.errorText;

VaultEntry login(int id, String title, {String user = '', String totp = ''}) =>
    VaultEntry(
      id: id.toRadixString(16).padLeft(32, '0'),
      title: title,
      username: user,
      password: 'Synthetic password 123!',
      totp: totp,
      updatedAt: DateTime.utc(2026),
    );

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Opens the app on a vault with these entries and returns its key.
Future<String> openApp(
  WidgetTester tester,
  List<VaultEntry> entries, {
  bool unlock = true,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final store = MemoryStore(), key = MasterKey.generate();
  final display = key.display();
  store.value = await VaultCodec().seal(
    VaultData(createdAt: DateTime.utc(2026), entries: entries),
    key,
    vaultId: 'b' * 32,
    revision: 1,
  );
  key.destroy();
  await tester.pumpWidget(SparVaultApp(store: store));
  await tester.pumpAndSettle();
  if (unlock) {
    await tester.enterText(find.byType(TextField).first, display);
    await tester.ensureVisible(find.text('Unlock vault'));
    await tester.tap(find.text('Unlock vault'));
    await tester.pumpAndSettle();
  }
  return display;
}

Future<T?> Function() dialogOpener<T>(WidgetTester tester, Widget dialog) =>
    () => showDialog<T>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => dialog,
    );

Future<void> host(WidgetTester tester) => tester.pumpWidget(
  MaterialApp(
    theme: sparTheme(),
    builder: (_, child) => ToastHost(child: child!),
    home: const Scaffold(),
  ),
);

double contrast(Color a, Color b) {
  final light = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (light[1] + 0.05) / (light[0] + 0.05);
}

void main() {
  test('the version shown in the app matches pubspec.yaml', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: $appVersion\n'),
    );
  });

  test('text colors stay readable on every background', () {
    for (final background in [ink, panel, surface]) {
      for (final text in [
        textColor,
        dimText,
        accent,
        noteColor,
        successColor,
        warningColor,
        dangerColor,
      ]) {
        expect(contrast(text, background), greaterThanOrEqualTo(4.5));
      }
    }
    final scheme = sparTheme().colorScheme;
    expect(
      contrast(scheme.onPrimary, scheme.primary),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('counts, dates and sizes read naturally', () {
    expect(plural(1, 'item'), '1 item');
    expect(plural(2, 'item'), '2 items');
    expect(plural(0, 'login needs', 'logins need'), '0 logins need');
    final now = DateTime(2026, 3, 31, 12);
    expect(timeAgo(now, now), 'today');
    expect(timeAgo(DateTime(2026, 3, 30, 11), now), 'yesterday');
    expect(timeAgo(DateTime(2026, 3, 21), now), '10 days ago');
    expect(timeAgo(DateTime(2025, 12, 25), now), 'on 25 Dec 2025');
    expect(formatDateTime(DateTime(2026, 1, 5, 9, 7)), '5 Jan 2026, 09:07');
    expect(formatBytes(1), '1 byte');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(2 * 1024 * 1024), '2.0 MB');
  });

  test('picked file names become valid attachment names', () {
    expect(safeFileName('proof.txt'), 'proof.txt');
    expect(safeFileName(r'C:\folder\proof.txt'), 'proof.txt');
    expect(safeFileName('a/b/..'), '');
    final long = safeFileName('${'x' * 300}.pdf');
    expect(long.length, 200);
    expect(long, endsWith('.pdf'));
  });

  test('backup codes survive spaces, dashes and look-alike digits', () {
    expect(
      normalizeBackupCode(' abcd-efgh ijkl-mnop qrst '),
      'ABCDEFGHIJKLMNOPQRST',
    );
    expect(normalizeBackupCode('0181${'c' * 16}'), 'OIBI${'C' * 16}');
    expect(normalizeBackupCode('ABCD'), isNull);
    expect(normalizeBackupCode('9' * 20), isNull);
    final copy = CloudCopy('${'a' * 32}/1766640000000-12.svlt', 17000);
    expect(copy.time, DateTime.utc(2025, 12, 25, 5, 20));
  });

  test('bare website addresses get https', () {
    for (final (typed, saved) in [
      ('example.test', 'https://example.test'),
      (' example.test/login ', 'https://example.test/login'),
      ('example.test:8443', 'https://example.test:8443'),
      ('https://example.test', 'https://example.test'),
      ('http://example.test', 'http://example.test'),
      ('my router', 'my router'),
      ('localhost', 'localhost'),
      ('192.168.1.1', '192.168.1.1'),
      ('mail.example.co.uk', 'https://mail.example.co.uk'),
      ('sam@example.test', 'sam@example.test'),
      ('', ''),
    ]) {
      expect(normalizeWebsite(typed), saved);
    }
  });

  test('generated passwords always pass the short-password check', () {
    for (final length in [12, 20]) {
      final report = HealthReport([
        login(
          1,
          'Generated',
        ).copyWith(password: generatePassword(length: length)),
      ]);
      expect(report.short, isEmpty);
    }
  });

  testWidgets('the editor asks before it drops typed changes', (tester) async {
    await host(tester);
    var closed = false;
    dialogOpener<VaultEntry>(
      tester,
      EntryEditor(
        entry: login(1, 'Account'),
        touch: () {},
        integrations: PlatformIntegrations(),
        copy: (_) async {},
      ),
    )().then((_) => closed = true);
    await tester.pumpAndSettle();
    await tester.enterText(field('Title'), 'Changed');
    for (final leave in <Future<void> Function()>[
      () => tester.tapAt(const Offset(4, 4)),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => tester.tap(find.text('Cancel')),
    ]) {
      await leave();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('Title')).controller!.text,
        'Changed',
      );
    }
    await tester.tap(find.byTooltip('Close editor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('an unchanged editor closes at once', (tester) async {
    await host(tester);
    dialogOpener<VaultEntry>(
      tester,
      EntryEditor(
        entry: login(1, 'Account'),
        touch: () {},
        integrations: PlatformIntegrations(),
        copy: (_) async {},
      ),
    )();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EntryEditor), findsNothing);
  });

  testWidgets('mismatched passwords keep the dialog and what was typed', (
    tester,
  ) async {
    await host(tester);
    String? saved;
    dialogOpener<String>(
      tester,
      PasswordDialog(changing: false, touch: () {}),
    )().then((value) => saved = value);
    await tester.pumpAndSettle();
    const password = 'synthetic amber walnut telescope';
    await tester.enterText(field('New unlock password'), 'short');
    await tester.tap(find.text('Save password'));
    await tester.pumpAndSettle();
    expect(errorOf(tester, 'New unlock password'), isNotNull);
    await tester.enterText(field('New unlock password'), password);
    await tester.enterText(field('Repeat the password'), 'different');
    await tester.tap(find.text('Save password'));
    await tester.pumpAndSettle();
    expect(
      errorOf(tester, 'Repeat the password'),
      'The passwords don’t match.',
    );
    expect(saved, isNull);
    await tester.enterText(field('Repeat the password'), password);
    await tester.tap(find.text('Save password'));
    await tester.pumpAndSettle();
    expect(saved, password);
  });

  testWidgets('a wrong backup password can be corrected in place', (
    tester,
  ) async {
    await host(tester);
    final key = MasterKey.generate(), other = MasterKey.generate();
    addTearDown(key.destroy);
    addTearDown(other.destroy);
    final snapshot = VaultBundle(
      await VaultCodec().seal(
        VaultData(createdAt: DateTime.utc(2026), entries: [login(1, 'Kept')]),
        key,
        vaultId: 'b' * 32,
        revision: 1,
      ),
    ).serialize();
    final controller = VaultController(MemoryStore());
    addTearDown(controller.dispose);
    await controller.initialize();
    VerifiedBackup? result;
    dialogOpener<VerifiedBackup>(
      tester,
      BackupCredentials(
        bundle: VaultBundle.parse(snapshot),
        touch: () {},
        verify: (choice) => controller.verifyBackup(
          snapshot,
          key: MasterKey.parse(choice.value),
        ),
      ),
    )().then((value) => result = value);
    await tester.pumpAndSettle();
    for (final wrong in ['', 'ABC', other.display()]) {
      await tester.enterText(field('Backup secure key'), wrong);
      await tester.tap(find.text('Unlock backup'));
      await tester.pumpAndSettle();
      expect(errorOf(tester, 'Backup secure key'), isNotNull);
    }
    await tester.enterText(field('Backup secure key'), key.display());
    await tester.tap(find.text('Unlock backup'));
    await tester.pumpAndSettle();
    expect(result!.data.entries.single.title, 'Kept');
    result!.destroy();
  });

  testWidgets('a wrong or unreachable backup code can be corrected in place', (
    tester,
  ) async {
    phone(tester);
    final tried = <String>[];
    CloudConnection? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<CloudConnection>(
              context: context,
              builder: (_) => CloudCodeDialog(
                restoring: false,
                touch: () {},
                connect: (code) async {
                  tried.add(code);
                  if (tried.length == 1) return null;
                  if (tried.length == 2) throw StateError('offline');
                  return const [];
                },
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    Future<void> submit(String code) async {
      await tester.enterText(field('Backup code'), code);
      await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
      await tester.pumpAndSettle();
    }

    await submit('too short');
    expect(errorOf(tester, 'Backup code'), contains('20 letters'));
    expect(tried, isEmpty);
    await submit('A' * 20);
    expect(errorOf(tester, 'Backup code'), contains('not accepted'));
    await submit('B' * 20);
    expect(errorOf(tester, 'Backup code'), contains('could not be reached'));
    await submit('C' * 20);
    expect(find.byType(CloudCodeDialog), findsNothing);
    expect(result!.code, 'C' * 20);
  });

  testWidgets('apps ask where the cloud is and keep it with the code', (
    tester,
  ) async {
    phone(tester);
    final tried = <String>[];
    CloudConnection? result;
    await host(tester);
    final closed = dialogOpener<CloudConnection>(
      tester,
      CloudCodeDialog(
        restoring: false,
        askAddress: true,
        touch: () {},
        connect: (account) async {
          tried.add(account);
          if (tried.length == 1) throw const SocketException('no such host');
          return const [];
        },
      ),
    )().then((value) => result = value);
    await tester.pumpAndSettle();
    Future<void> submit(String site) async {
      await tester.enterText(field('Site address'), site);
      await tester.enterText(field('Backup code'), 'c' * 20);
      await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
      await tester.pumpAndSettle();
    }

    await submit('http://vault.example.com');
    expect(errorOf(tester, 'Site address'), contains('vault.example.com'));
    expect(tried, isEmpty);
    await submit('wrong.example.com');
    expect(errorOf(tester, 'Site address'), contains('No cloud backup'));
    expect(errorOf(tester, 'Backup code'), isNull);
    await submit('https://vault.example.com/');
    await closed;
    expect(result!.code, '${'C' * 20}@vault.example.com');
  });

  testWidgets('messages show above dialogs and replace each other', (
    tester,
  ) async {
    await host(tester);
    dialogOpener<void>(tester, const AlertDialog(content: Text('Dialog')))();
    await tester.pumpAndSettle();
    final toasts = tester.state<ToastHostState>(find.byType(ToastHost));
    toasts.show('First');
    await tester.pumpAndSettle();
    toasts.show('Second');
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
    expect(find.text('Dialog'), findsOneWidget);
  });

  testWidgets('a wrong key is explained beside the field', (tester) async {
    phone(tester);
    final key = await openApp(tester, [login(1, 'Mail')], unlock: false);
    await tester.tap(find.text('Unlock vault'));
    await tester.pumpAndSettle();
    expect(errorOf(tester, 'Secure key'), 'Enter your secure key.');
    final wrong = MasterKey.generate();
    await tester.enterText(field('Secure key'), wrong.display());
    wrong.destroy();
    await tester.tap(find.text('Unlock vault'));
    await tester.pumpAndSettle();
    expect(errorOf(tester, 'Secure key'), contains('doesn’t open this vault'));
    await tester.enterText(field('Secure key'), key);
    await tester.pump();
    expect(errorOf(tester, 'Secure key'), isNull);
    await tester.tap(find.text('Unlock vault'));
    await tester.pumpAndSettle();
    expect(find.text('Mail'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('setup points at every problem and creates nothing', (
    tester,
  ) async {
    phone(tester);
    final store = MemoryStore();
    await tester.pumpWidget(SparVaultApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create a new vault'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field('Repeat the password'));
    await tester.enterText(
      field('Unlock password (15+ characters)'),
      'synthetic amber walnut telescope',
    );
    await tester.enterText(field('Repeat the password'), 'typo');
    await tester.ensureVisible(find.text('Create encrypted vault'));
    await tester.tap(find.text('Create encrypted vault'));
    await tester.pumpAndSettle();
    expect(errorOf(tester, 'Re-enter the secure key'), isNotNull);
    expect(find.text('Confirm this to continue.'), findsOneWidget);
    expect(
      errorOf(tester, 'Repeat the password'),
      'The passwords don’t match.',
    );
    expect(store.value, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an idle lock says why', (tester) async {
    phone(tester);
    await openApp(tester, [login(1, 'Mail')]);
    await tester.pump(const Duration(seconds: 301));
    await tester.pumpAndSettle();
    expect(
      find.text('Locked after 5 minutes without activity.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('messages wait until the privacy cover is gone', (tester) async {
    phone(tester);
    await openApp(tester, [login(1, 'Mail')]);
    const reason = 'Locked after 5 minutes without activity.';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 301));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(reason), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Unlock vault'), findsOneWidget);
    expect(find.text(reason), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('codes with the same title show which account they belong to', (
    tester,
  ) async {
    phone(tester);
    const seed = 'JBSWY3DPEHPK3PXP';
    await openApp(tester, [
      login(1, 'Mail', user: 'work@example.test', totp: seed),
      login(2, 'Mail', user: 'home@example.test', totp: seed),
    ]);
    await tester.tap(find.text('Codes'));
    await tester.pumpAndSettle();
    final home = tester.getTopLeft(find.text('home@example.test'));
    final work = tester.getTopLeft(find.text('work@example.test'));
    expect(home.dy, lessThan(work.dy));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Back returns to the vault list before leaving the app', (
    tester,
  ) async {
    phone(tester);
    await openApp(tester, [login(1, 'Mail')]);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Your vault'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Your vault'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a vault that was never backed up says so on its first page', (
    tester,
  ) async {
    phone(tester);
    await openApp(tester, [login(1, 'Mail')]);
    expect(find.text('No backup yet'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide until next unlock'));
    await tester.pumpAndSettle();
    expect(find.text('No backup yet'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('deleting names the item and the action', (tester) async {
    phone(tester);
    await openApp(tester, [login(1, 'Mail'), login(2, 'Bank')]);
    await tester.tap(find.text('Mail'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete item'));
    await tester.pumpAndSettle();
    expect(find.text('Delete “Mail”?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Mail'), findsNothing);
    expect(find.text('Bank'), findsOneWidget);
    expect(find.text('Item deleted.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('every page fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openApp(tester, [
      login(1, 'A long account title', user: 'a.long.name@example.test'),
      login(2, 'Mail', user: 'me@example.test', totp: 'JBSWY3DPEHPK3PXP'),
    ]);
    expect(tester.takeException(), isNull);
    for (final icon in [
      Icons.timer_outlined,
      Icons.shield_outlined,
      Icons.backup_outlined,
      Icons.settings_outlined,
    ]) {
      await tester.tap(
        find
            .descendant(
              of: find.byType(NavigationBar),
              matching: find.byIcon(icon),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView).first, const Offset(0, -1500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
