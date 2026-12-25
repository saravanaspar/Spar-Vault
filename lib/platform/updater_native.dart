import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vault_core/vault_core.dart';

/// Finds, checks and installs a new version from the project's releases. It
/// connects only when asked and sends nothing about the user or the vault.
class AppUpdater {
  AppUpdater({
    this.source = 'https://github.com/saravanaspar/Spar-Vault/releases',
    this.publicKey = updatePublicKey,
    String? platform,
    this.folder,
  }) : platform = platform ?? Platform.operatingSystem;
  final String source, publicKey, platform;

  /// Where the download goes. Tests set it.
  final Directory? folder;
  static const _channel = MethodChannel('spar/integrations');
  static const _maxInfoBytes = 65536;
  HttpClient? _client;
  SignedUpdate? _update;
  File? _ready;
  bool _cancelled = false;

  bool get showsProgress => true;

  /// Apple devices other than Macs get no files from the project's releases.
  bool get supported => !Platform.isIOS;
  String get actionLabel =>
      platform == 'android' ? 'Update' : 'Download update';

  /// The newer version, or null when [installed] is the newest.
  Future<String?> check(String installed) async {
    final text = await _connected(() async {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in await _get(
        '$source/latest/download/update.json',
        missing: 'No signed update has been published yet.',
      )) {
        bytes.add(chunk);
        if (bytes.length > _maxInfoBytes) throw const FormatException();
      }
      return utf8.decode(bytes.takeBytes());
    });
    final update = await SignedUpdate.open(text, publicKey: publicKey);
    if (!update.isNewerThan(installed)) return null;
    if (update.files[platform] == null) {
      throw UpdateFailure(
        'Version ${update.version} has no download for this device.',
      );
    }
    _update = update;
    return update.version;
  }

  /// Returns what the user should know next.
  Future<String> install(void Function(double progress) onProgress) async {
    final file = _ready ??= await _download(onProgress);
    if (platform != 'android') {
      return 'The update was checked and saved to ${file.path}. Close Spar Vault, then replace the old app with this one. Your vault stays where it is.';
    }
    final String? outcome;
    try {
      outcome = await _channel.invokeMethod<String>('installUpdate', {
        'path': file.path,
      });
    } on PlatformException {
      throw const UpdateFailure(
        'Android could not install the update. This copy of the app may be signed with a different key.',
      );
    }
    if (outcome == 'permission') {
      throw const UpdateFailure(
        'Allow Spar Vault to install apps in the settings that just opened, then try again.',
      );
    }
    if (outcome == 'cancelled') {
      throw const UpdateFailure('The update was not installed.');
    }
    return 'The update is installed. Open Spar Vault again to use it.';
  }

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  Future<File> _download(void Function(double) onProgress) async {
    final update = _update!, wanted = update.files[platform]!;
    final target = await _folder();
    await target.create(recursive: true);
    // Unfinished and unchecked downloads never have the final name.
    final part = File('${target.path}/${wanted.name}.part');
    try {
      await _connected(() async {
        final output = part.openWrite();
        try {
          var received = 0;
          await for (final chunk in await _get(
            '$source/download/v${update.version}/${wanted.name}',
            missing: 'The download is not available.',
          )) {
            received += chunk.length;
            if (received > wanted.size) break;
            output.add(chunk);
            // Wait for the disk, so a phone never holds the whole file.
            if (received % 4194304 < chunk.length) await output.flush();
            onProgress(received / wanted.size);
          }
        } finally {
          await output.close();
        }
      });
      if (await part.length() != wanted.size ||
          await sha256Hex(part.openRead()) != wanted.sha256) {
        throw const UpdateFailure(
          'The download does not match the signed update, so it was deleted. Try again.',
        );
      }
      if (_cancelled) throw const UpdateFailure('The update was cancelled.');
      return await part.rename('${target.path}/${wanted.name}');
    } catch (error) {
      if (await part.exists()) await part.delete();
      if (error is! FileSystemException) rethrow;
      // Android clears an app's downloads when the phone runs out of space.
      throw const UpdateFailure(
        'The update could not be saved. Free up some space and try again.',
      );
    }
  }

  Future<Directory> _folder() async {
    if (folder != null) return folder!;
    if (platform != 'android') {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
    }
    final own = Directory('${(await getTemporaryDirectory()).path}/updates');
    if (await own.exists()) await own.delete(recursive: true);
    return own;
  }

  Future<HttpClientResponse> _get(String url, {required String missing}) async {
    final request = await _client!.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, 'Spar-Vault');
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound) {
      throw UpdateFailure(missing);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Status ${response.statusCode}');
    }
    return response;
  }

  Future<T> _connected<T>(Future<T> Function() work) async {
    _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      return await work();
    } on UpdateFailure {
      rethrow;
    } catch (_) {
      throw UpdateFailure(
        _cancelled ? 'The update was cancelled.' : 'The update could not be downloaded. Check your connection and free space.',
      );
    } finally {
      _client?.close(force: true);
      _client = null;
    }
  }
}
