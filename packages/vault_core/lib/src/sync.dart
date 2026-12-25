import 'dart:convert';

import 'models.dart';

/// Combines two versions of one vault. Devices that combine the same versions
/// end with the same items, in whichever order the versions reach them.
///
/// The newer edit of an item wins, and a password only the other version had
/// stays in the item's history. A deletion wins over the edits before it.
/// Preferences belong to a device, so [mine] keeps its own.
VaultData combineVaults(VaultData mine, VaultData theirs) {
  final deleted = Map<String, DateTime>.of(mine.tombstones);
  theirs.tombstones.forEach((id, time) {
    final known = deleted[id];
    if (known == null || time.isAfter(known)) deleted[id] = time;
  });
  final items = {for (final entry in mine.entries) entry.id: entry};
  for (final entry in theirs.entries) {
    final known = items[entry.id];
    items[entry.id] = known == null ? entry : _newer(known, entry);
  }
  items.removeWhere(
      (id, entry) => deleted[id]?.isAfter(entry.updatedAt) ?? false);
  deleted.removeWhere((id, _) => items.containsKey(id));
  return VaultData(
      createdAt: mine.createdAt.isBefore(theirs.createdAt)
          ? mine.createdAt
          : theirs.createdAt,
      entries: items.values.toList(),
      preferences: mine.preferences,
      tombstones: deleted);
}

/// Whether both versions hold the same items and deletions.
bool sameItems(VaultData a, VaultData b) {
  if (a.entries.length != b.entries.length ||
      a.tombstones.length != b.tombstones.length ||
      a.tombstones.entries.any((item) => b.tombstones[item.key] != item.value)) {
    return false;
  }
  final others = {for (final entry in b.entries) entry.id: entry};
  return a.entries.every((entry) {
    final other = others[entry.id];
    return identical(entry, other) ||
        other != null &&
            entry.updatedAt == other.updatedAt &&
            jsonEncode(entry.toJson()) == jsonEncode(other.toJson());
  });
}

VaultEntry _newer(VaultEntry a, VaultEntry b) {
  if (identical(a, b) || jsonEncode(a.toJson()) == jsonEncode(b.toJson())) {
    return a;
  }
  // Equal times are settled by content, so every device makes the same choice.
  final order = a.updatedAt.compareTo(b.updatedAt);
  final first = order > 0 || order == 0 && _text(a).compareTo(_text(b)) >= 0;
  final kept = first ? a : b, other = first ? b : a;
  // One entry per password with its latest time, built the same way on every
  // device. Otherwise two devices could keep correcting each other forever.
  final times = <String, DateTime>{};
  for (final version in [
    ...kept.history,
    ...other.history,
    if (other.password.isNotEmpty && other.password != kept.password)
      PasswordVersion(other.password, other.updatedAt),
  ]) {
    final known = times[version.password];
    if (known == null || version.changedAt.isAfter(known)) {
      times[version.password] = version.changedAt;
    }
  }
  final history = [
    for (final item in times.entries) PasswordVersion(item.key, item.value)
  ]..sort((x, y) {
      final byTime = y.changedAt.compareTo(x.changedAt);
      return byTime != 0 ? byTime : y.password.compareTo(x.password);
    });
  return kept.copyWith(history: history.take(10).toList());
}

String _text(VaultEntry entry) =>
    jsonEncode(entry.copyWith(history: const []).toJson());
