import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spar_vault/platform/integrations.dart';
import 'package:vault_core/vault_core.dart';

Future<List<String>> _snapshots(int count, String vaultId) async {
  final key = MasterKey.generate();
  final codec = VaultCodec();
  try {
    final result = <String>[];
    for (var i = 1; i <= count; i++) {
      final sealed = await codec.seal(
        VaultData(
          createdAt: DateTime.utc(2026),
          entries: [
            VaultEntry(
              id: 'a' * 32,
              title: 'Entry $i',
              updatedAt: DateTime.utc(2026),
            ),
          ],
        ),
        key,
        vaultId: vaultId,
        revision: i,
      );
      result.add(VaultBundle(sealed).serialize());
    }
    return result;
  } finally {
    key.destroy();
  }
}

void main() {
  test('automatic backup keeps only the latest 7 copies and avoids duplicates', () async {
    final dir = await Directory.systemTemp.createTemp('spar-backup-rot-');
    final vaultId = 'a' * 32;
    final otherId = 'b' * 32;
    final integrations = PlatformIntegrations();
    try {
      final manual = File(
        '${dir.path}${Platform.pathSeparator}spar-vault-1.svlt',
      );
      final otherAuto = File(
        '${dir.path}${Platform.pathSeparator}spar-auto-$otherId-1700000000000000-01234567.svlt.json',
      );
      // Everything here is older than the automatic copies, and must survive.
      final untouched =
          [
                'spar-vault-master-key.txt',
                'spar-vault-2.svlt.json',
                'notes.json',
                for (var i = 0; i < 9; i++)
                  'spar-auto-$vaultId-160000000000000$i-01234567.svlt',
              ]
              .map((name) => File('${dir.path}${Platform.pathSeparator}$name'))
              .toList();
      for (final file in untouched) {
        await file.writeAsString(file.path);
      }
      await manual.writeAsString('manual');
      await otherAuto.writeAsString('other-vault');

      final snapshots = await _snapshots(10, vaultId);
      for (final snapshot in snapshots) {
        await integrations.writeBackup(dir.path, snapshot, vaultId);
      }

      List<File> autoFiles() => dir
          .listSync()
          .whereType<File>()
          .where(
            (f) =>
                f.uri.pathSegments.last.startsWith('spar-auto-$vaultId-') &&
                f.path.endsWith('.json'),
          )
          .toList();

      final kept = autoFiles();
      expect(kept, hasLength(7));
      final revisions = kept
          .map((f) => VaultBundle.parse(f.readAsStringSync()).header.revision)
          .toSet();
      expect(revisions, {4, 5, 6, 7, 8, 9, 10});

      // Repeating an unchanged snapshot should not evict older snapshots.
      await integrations.writeBackup(dir.path, snapshots.last, vaultId);
      await integrations.writeBackup(dir.path, snapshots.last, vaultId);
      final afterDuplicates = autoFiles();
      expect(afterDuplicates, hasLength(7));
      expect(
        afterDuplicates
            .map((f) => VaultBundle.parse(f.readAsStringSync()).header.revision)
            .toSet(),
        {4, 5, 6, 7, 8, 9, 10},
      );

      // The key, .svlt files and other vaults' backups stay untouched.
      for (final file in untouched) {
        expect(await file.readAsString(), file.path);
      }
      expect(await manual.readAsString(), 'manual');
      expect(await otherAuto.readAsString(), 'other-vault');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
