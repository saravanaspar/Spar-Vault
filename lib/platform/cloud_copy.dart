/// One encrypted copy in the owner's cloud storage.
class CloudCopy {
  const CloudCopy(this.name, this.size, [this.nonce]);

  /// `<vault ID>/<time in milliseconds>-<revision>.svlt`
  final String name;
  final int size;

  /// Identifies the encrypted version. Older services do not report it.
  final String? nonce;
  String get vaultId => name.substring(0, 32);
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

/// The host of a site the user typed or pasted, such as "vault.example.com".
/// Null unless it can be reached over HTTPS.
String? normalizeSite(String value) {
  final text = value.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (!RegExp(r'^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$').hasMatch(host)) return null;
  return uri.port == 443 ? host : '$host:${uri.port}';
}

/// A backup code, followed by "@site" in apps that do not run on that site.
(String, String?) splitCloudAccount(String account) {
  final at = account.indexOf('@');
  return at < 0
      ? (account, null)
      : (account.substring(0, at), account.substring(at + 1));
}
