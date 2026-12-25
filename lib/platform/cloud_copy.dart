/// One encrypted copy in the owner's cloud storage.
class CloudCopy {
  const CloudCopy(this.name, this.size);

  /// `<vault ID>/<time in milliseconds>-<revision>.svlt`
  final String name;
  final int size;
  DateTime get time => DateTime.fromMillisecondsSinceEpoch(
    int.parse(name.substring(33, 46)),
    isUtc: true,
  );
}

/// The 20-character backup code as stored, or null when it is incomplete.
/// Digits the code never uses are read as the letters they look like.
String? normalizeBackupCode(String value) {
  final code = value
      .toUpperCase()
      .replaceAll(RegExp(r'[\s-]'), '')
      .replaceAll('0', 'O')
      .replaceAll('1', 'I')
      .replaceAll('8', 'B');
  return RegExp(r'^[A-Z2-7]{20}$').hasMatch(code) ? code : null;
}
