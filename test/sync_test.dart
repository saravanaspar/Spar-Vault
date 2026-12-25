import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spar_vault/app/vault_controller.dart';
import 'package:spar_vault/main.dart';
import 'package:spar_vault/platform/integrations.dart';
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

/// The owner's cloud, shared by every device in a test.
class Cloud {
  final copies = <(String, String)>[];
  bool offline = false, reportsNonce = true;
  int uploads = 0, downloads = 0;

  void save(String snapshot) {
    final header = VaultBundle.parse(snapshot).header;
    copies.insert(0, (
      '${header.vaultId}/${1766640000000 + uploads++}-${header.revision}.svlt',
      snapshot,
    ));
  }
}

class CloudIntegrations extends PlatformIntegrations {
  CloudIntegrations(this.cloud);
  final Cloud cloud;
  @override
  bool get isAndroid => false;
  @override
  bool get isDesktop => false;
  @override
  Future<List<CloudCopy>?> cloudCopies(String account) async {
    if (cloud.offline) throw StateError('offline');
    if (account != account_) return null;
    return [
      for (final (name, snapshot) in cloud.copies)
        CloudCopy(
          name,
          snapshot.length,
          cloud.reportsNonce ? _nonce(snapshot) : null,
        ),
    ];
  }

  static String? _nonce(String snapshot) =>
      RegExp(r'nonce\\":\\"([^"\\]+)').firstMatch(snapshot)!.group(1);

  @override
  Future<String> readCloudCopy(String account, String name) async {
    cloud.downloads++;
    return cloud.copies.firstWhere((copy) => copy.$1 == name).$2;
  }

  @override
  Future<void> writeBackup(String directory, String snapshot, String id) async {
    if (cloud.offline) throw StateError('offline');
    cloud.save(snapshot);
  }
}

const account_ = 'ABCDEFGHIJKLMNOPQRST@vault.example.com';

VaultEntry login(int id, String title) => VaultEntry(
  id: id.toRadixString(16).padLeft(32, '0'),
  title: title,
  password: 'Synthetic password 123!',
  updatedAt: DateTime.utc(2026),
);

/// Opens the app with sync on, and a second device that holds the same vault.
Future<(Cloud, VaultController, MasterKey)> twoDevices(
  WidgetTester tester, {
  bool reportsNonce = true,
}) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final cloud = Cloud()..reportsNonce = reportsNonce;
  final key = MasterKey.generate(), store = MemoryStore();
  store.value = VaultBundle(
    await VaultCodec().seal(
      VaultData(
        createdAt: DateTime.utc(2026),
        entries: [login(1, 'Shared')],
        preferences: const VaultPreferences(
          backupEnabled: true,
          backupDirectory: 'cloud:$account_',
        ),
      ),
      key,
      vaultId: 'b' * 32,
      revision: 1,
    ),
  ).serialize();
  await tester.pumpWidget(
    SparVaultApp(store: store, integrations: CloudIntegrations(cloud)),
  );
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, key.display());
  await tester.tap(find.text('Unlock vault'));
  await tester.pumpAndSettle();
  expect(cloud.copies, hasLength(1));
  final other = VaultController(MemoryStore());
  await other.initialize();
  await other.restore(
    cloud.copies.first.$2,
    MasterKey.fromBytes(key.copyBytes()),
  );
  return (cloud, other, key);
}

Future<void> nextCheck(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 31));
  await tester.pumpAndSettle();
}

Future<void> close(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
}

Set<String> titles(VaultController vault) =>
    vault.entries.map((entry) => entry.title).toSet();

void main() {
  for (final reportsNonce in [true, false]) {
    testWidgets('changes travel both ways and then nothing more is sent '
        '(${reportsNonce ? 'new' : 'old'} service)', (tester) async {
      final (cloud, other, key) = await twoDevices(
        tester,
        reportsNonce: reportsNonce,
      );
      await other.upsert(login(2, 'From the phone'));
      cloud.save(other.encryptedBackup!);
      await nextCheck(tester);
      expect(find.text('From the phone'), findsOneWidget);
      expect(cloud.copies, hasLength(2));

      // Deleted here, edited there, before either knows of the other.
      await tester.tap(find.text('Shared'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete item'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Shared'), findsNothing);
      await other.upsert(login(3, 'Also from the phone'));
      await other.combine(cloud.copies.first.$2);
      expect(titles(other), {'From the phone', 'Also from the phone'});
      cloud.save(other.encryptedBackup!);
      await nextCheck(tester);
      expect(find.text('Also from the phone'), findsOneWidget);

      final uploads = cloud.uploads, downloads = cloud.downloads;
      for (var i = 0; i < 4; i++) {
        await nextCheck(tester);
      }
      expect(cloud.uploads, uploads);
      expect(cloud.downloads, downloads);
      expect(await other.combine(cloud.copies.first.$2), isFalse);
      await close(tester);
      other.dispose();
      key.destroy();
    });
  }

  testWidgets('two offline edits both arrive once the cloud is back', (
    tester,
  ) async {
    final (cloud, other, key) = await twoDevices(tester);
    cloud.offline = true;
    await tester.tap(find.text('Add login'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Title',
      ),
      'Added here',
    );
    await tester.tap(find.text('Save item'));
    await tester.pumpAndSettle();
    await other.upsert(login(2, 'Added there'));
    expect(cloud.copies, hasLength(1));
    await tester.tap(find.text('Backups').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be reached'), findsWidgets);
    cloud
      ..offline = false
      ..save(other.encryptedBackup!);
    await nextCheck(tester);
    expect(find.textContaining('could not be reached'), findsNothing);
    await other.combine(cloud.copies.first.$2);
    expect(titles(other), {'Shared', 'Added here', 'Added there'});
    await close(tester);
    other.dispose();
    key.destroy();
  });

  testWidgets('items never change under an open editor', (tester) async {
    final (cloud, other, key) = await twoDevices(tester);
    await tester.tap(find.text('Add login'));
    await tester.pumpAndSettle();
    await other.upsert(login(2, 'From the phone'));
    cloud.save(other.encryptedBackup!);
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('From the phone'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('From the phone'), findsOneWidget);
    await close(tester);
    other.dispose();
    key.destroy();
  });

  testWidgets('a copy with a new secure key is never replaced', (tester) async {
    final (cloud, other, key) = await twoDevices(tester);
    await other.rotateKey(MasterKey.generate());
    cloud.save(other.encryptedBackup!);
    await nextCheck(tester);
    await tester.tap(find.text('Backups').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('secure key was replaced'), findsWidgets);
    expect(find.text('Use this device’s version'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await nextCheck(tester);
    }
    expect(cloud.copies, hasLength(2));
    expect(cloud.copies.first.$2, other.encryptedBackup);
    await close(tester);
    other.dispose();
    key.destroy();
  });

  test('an edit wins even if this device\'s clock is behind', () async {
    final vault = VaultController(MemoryStore()), key = MasterKey.generate();
    await vault.create(MasterKey.fromBytes(key.copyBytes()));
    final future = DateTime.now().toUtc().add(const Duration(days: 1));
    await vault.upsert(login(1, 'Before').copyWith(updatedAt: future));
    await vault.upsert(login(1, 'After'));
    expect(vault.entries.single.updatedAt.isAfter(future), isTrue);
    await vault.delete(vault.entries.single.id);
    final other = VaultController(MemoryStore());
    await other.restore(
      vault.encryptedBackup!,
      MasterKey.fromBytes(key.copyBytes()),
    );
    expect(other.entries, isEmpty);
    vault.dispose();
    other.dispose();
    key.destroy();
  });

  test('going back to an older copy wins over the newer version', () async {
    final vault = VaultController(MemoryStore()), key = MasterKey.generate();
    MasterKey copy() => MasterKey.fromBytes(key.copyBytes());
    await vault.create(copy());
    await vault.upsert(login(1, 'Original'));
    final older = vault.encryptedBackup!;
    await vault.upsert(vault.entries.single.copyWith(title: 'Mistake'));
    await vault.upsert(login(2, 'Added later'));
    final newest = vault.encryptedBackup!;
    await vault.restoreVerified(
      await vault.verifyBackup(older, key: copy()),
      asNewest: true,
    );
    expect(await vault.combine(newest), isTrue);
    expect(titles(vault), {'Original', 'Added later'});
    vault.dispose();
    key.destroy();
  });

  test('what the user does waits for a sync instead of failing', () async {
    final vault = VaultController(MemoryStore()), key = MasterKey.generate();
    await vault.create(key);
    final snapshot = vault.encryptedBackup!;
    final sync = vault.combine(snapshot), save = vault.upsert(login(1, 'Mine'));
    await Future.wait([sync, save]);
    expect(titles(vault), {'Mine'});
    vault.dispose();
  });
}
