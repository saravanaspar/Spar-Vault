import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:vault_core/vault_core.dart';

import '../platform/picker_options.dart';

Future<Uint8List?> pickBytes({
  required int limit,
  String? extension,
  String title = 'Choose file',
}) async => (await pickNamedBytes(
  limit: limit,
  extension: extension,
  title: title,
))?.bytes;

Future<({String name, Uint8List bytes})?> pickNamedBytes({
  required int limit,
  String? extension,
  String title = 'Choose file',
}) async {
  final linuxOpts = await pickerLinuxOptions(title: title);
  ensureDialogForeground(title);
  final file = await FilePicker.pickFile(
    dialogTitle: title,
    type: extension == null ? FileType.any : FileType.custom,
    allowedExtensions: extension == null ? null : [extension],
    webOptions: backupPickerOptions(),
    linuxOptions: linuxOpts,
  );
  if (file == null) return null;
  final size = await file.length();
  if (size == null || size > limit) {
    throw const FormatException(
      'The selected file exceeds the size limit or could not be read.',
    );
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (builder.length + chunk.length > limit) {
      throw const FormatException('The selected file exceeds the size limit.');
    }
    builder.add(chunk);
  }
  return (name: safeFileName(file.name), bytes: builder.takeBytes());
}

/// A picked name reduced to what a vault attachment accepts.
String safeFileName(String value) {
  final name = value
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f]'), '')
      .trim();
  if (name == '.' || name == '..') return '';
  if (name.length <= 200) return name;
  final dot = name.lastIndexOf('.');
  final ending = dot > 0 && name.length - dot <= 20 ? name.substring(dot) : '';
  return '${name.substring(0, 200 - ending.length)}$ending';
}

/// Adds https:// to a bare domain, so autofill can match it. IP addresses stay
/// as typed, because routers and similar devices often have no HTTPS.
String normalizeWebsite(String value) {
  final text = value.trim();
  return RegExp(
        r'^[^\s:/?#@]+\.[^\s:/?#@.\d][^\s:/?#@.]*(?::\d+)?(?:[/?#]\S*)?$',
      ).hasMatch(text)
      ? 'https://$text'
      : text;
}

Future<MasterKey?> pickMasterKey() async {
  final bytes = await pickBytes(
    limit: 512,
    extension: 'txt',
    title: 'Choose your secure-key file (.txt)',
  );
  if (bytes == null) return null;
  try {
    return MasterKey.parse(utf8.decode(bytes));
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}

Future<String?> pickBackup() async {
  // No file filter: Android saved some older copies as .svlt.json, which phones
  // would grey out. What the file contains is checked below.
  final bytes = await pickBytes(
    limit: maxEnvelopeBytes,
    title: 'Choose encrypted vault backup (.svlt)',
  );
  if (bytes == null) return null;
  try {
    final text = utf8.decode(bytes);
    MasterKey? accidentalKey;
    try {
      accidentalKey = MasterKey.parse(text);
    } on FormatException {
      /* Not a bare key. */
    }
    if (accidentalKey != null) {
      accidentalKey.destroy();
      throw const FormatException(
        'That is a secure-key file, not a backup. Choose the encrypted .svlt file. If you don’t have one, export it on your other device first.',
      );
    }
    VaultBundle.parse(text);
    return text;
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}

String? webOrigin(String value) {
  if (value.length > 2000) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return Uri(
    scheme: 'https',
    host: uri.host,
    port: uri.hasPort && uri.port != 443 ? uri.port : null,
  ).origin;
}

/// Matches the shortest password the generator offers.
const shortPasswordLength = 12;

class HealthReport {
  HealthReport(List<VaultEntry> entries) {
    final groups = <String, List<VaultEntry>>{};
    for (final e in entries.where(
      (e) => e.kind == EntryKind.login && e.password.isNotEmpty,
    )) {
      groups.putIfAbsent(e.password, () => []).add(e);
      if (e.password.length < shortPasswordLength) short.add(e);
      if (e.password.length >= shortPasswordLength &&
          !e.password.contains(RegExp(r'[^A-Za-z]'))) {
        wordOnly.add(e);
      }
    }
    for (final g in groups.values) {
      if (g.length > 1) reused.addAll(g);
    }
  }
  final List<VaultEntry> short = [], reused = [], wordOnly = [];
}
