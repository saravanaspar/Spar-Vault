import 'dart:math';

import 'package:test/test.dart';
import 'package:vault_core/vault_core.dart';

DateTime at(int second) => DateTime.utc(2026, 1, 1).add(Duration(seconds: second));
String id(int n) => n.toRadixString(16).padLeft(32, '0');

VaultEntry item(int n, int second,
        {String title = 'Item',
        String password = '',
        List<PasswordVersion> history = const []}) =>
    VaultEntry(
        id: id(n),
        title: title,
        password: password,
        history: history,
        updatedAt: at(second));

VaultData vault(List<VaultEntry> entries,
        {Map<String, DateTime> deleted = const {},
        VaultPreferences preferences = const VaultPreferences()}) =>
    VaultData(
        createdAt: at(0),
        entries: entries,
        tombstones: deleted,
        preferences: preferences);

void main() {
  test('keeps what each device added and the newer edit of a shared item', () {
    final phone = vault([item(1, 5, title: 'Phone'), item(2, 1)]);
    final computer = vault([item(1, 9, title: 'Computer'), item(3, 1)]);
    for (final both in [
      combineVaults(phone, computer),
      combineVaults(computer, phone),
    ]) {
      expect(both.entries.map((e) => e.id).toSet(), {id(1), id(2), id(3)});
      expect(both.entries.firstWhere((e) => e.id == id(1)).title, 'Computer');
    }
  });

  test('a password from the losing edit stays in the history', () {
    final before = PasswordVersion('original', at(2));
    final both = combineVaults(
        vault([item(1, 5, password: 'phone', history: [before])]),
        vault([item(1, 9, password: 'computer', history: [before])]));
    expect(both.entries.single.password, 'computer');
    expect(both.entries.single.history.map((v) => v.password),
        ['phone', 'original']);
  });

  test('a deletion wins over older edits, and a later edit over a deletion', () {
    final deleted = vault([], deleted: {id(1): at(5)});
    final older = combineVaults(vault([item(1, 4)]), deleted);
    expect(older.entries, isEmpty);
    expect(older.tombstones, {id(1): at(5)});
    final later = combineVaults(deleted, vault([item(1, 6)]));
    expect(later.entries.single.id, id(1));
    expect(later.tombstones, isEmpty);
  });

  test('preferences stay with the device', () {
    const mine = VaultPreferences(idleMinutes: 30);
    final both = combineVaults(
        vault([], preferences: mine),
        vault([item(1, 1)],
            preferences: const VaultPreferences(idleMinutes: 1)));
    expect(both.preferences.idleMinutes, 30);
  });

  test('an unchanged version changes nothing', () {
    final one = vault([item(1, 3, password: 'a')], deleted: {id(2): at(1)});
    final again = VaultData.fromJson(one.toJson());
    expect(sameItems(one, again), isTrue);
    expect(sameItems(combineVaults(one, again), one), isTrue);
    expect(sameItems(one, vault([item(1, 3, password: 'b')])), isFalse);
  });

  test('any order of edits and syncs settles on one vault', () {
    for (var seed = 0; seed < 2000; seed++) {
      final random = Random(seed);
      // Few items, times and passwords, so that conflicts and ties are common.
      final devices = List.generate(3, (_) => vault([]));
      for (var step = 0; step < 40; step++) {
        final n = random.nextInt(3), data = devices[n];
        final target = random.nextInt(4), time = random.nextInt(12);
        if (random.nextInt(3) == 0) {
          devices[n] = combineVaults(data, devices[random.nextInt(3)]);
          continue;
        }
        final others = data.entries.where((e) => e.id != id(target)).toList();
        final deleted = Map.of(data.tombstones)..remove(id(target));
        final old =
            data.entries.where((e) => e.id == id(target)).firstOrNull;
        devices[n] = random.nextInt(4) == 0
            ? vault(others, deleted: {...deleted, id(target): at(time)})
            : vault([
                ...others,
                item(target, time,
                    title: 'T${random.nextInt(3)}',
                    password: 'P${random.nextInt(14)}',
                    history: [
                      if (old != null) PasswordVersion(old.password, at(time)),
                      ...?old?.history,
                    ].take(10).toList())
              ], deleted: deleted);
      }
      // Repeated rounds, as when every device keeps checking the cloud.
      for (var round = 0; round < 3; round++) {
        for (var a = 0; a < 3; a++) {
          for (var b = 0; b < 3; b++) {
            devices[a] = combineVaults(devices[a], devices[b]);
          }
        }
      }
      for (final other in devices.skip(1)) {
        expect(sameItems(devices.first, other), isTrue, reason: 'seed $seed');
        expect(sameItems(combineVaults(other, devices.first), other), isTrue,
            reason: 'seed $seed is not settled');
      }
    }
  });
}
