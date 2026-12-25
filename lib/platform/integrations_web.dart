import 'dart:js_interop';
import 'dart:convert';
import 'dart:typed_data';

import 'package:vault_core/vault_core.dart';
import 'package:web/web.dart' as web;

import 'cloud_copy.dart';
import 'device_security.dart';
import 'installed_app.dart';
import 'key_file_result.dart';

@JS('sparBackupChoose')
external JSPromise<JSString> _choose();
@JS('sparSaveMasterKey')
external JSPromise<JSString> _saveMasterKey(
  JSUint8Array bytes,
  JSFunction canSave,
);
@JS('sparBackupWrite')
external JSPromise<JSAny?> _write(
  JSString directory,
  JSString snapshot,
  JSString id,
);

@JS('sparCloudAvailable')
external JSPromise<JSBoolean> _cloudAvailable();
@JS('sparCloudList')
external JSPromise<JSString> _cloudList(JSString code);
@JS('sparCloudRead')
external JSPromise<JSString> _cloudRead(JSString code, JSString name);
@JS('sparCloudTrim')
external JSPromise<JSAny?> _cloudTrim(JSString code, JSString id);

@JS('sparBackupList')
external JSPromise<JSString> _list(JSString id);
@JS('sparBackupRead')
external JSPromise<JSString> _read(JSString name);

class PlatformIntegrations {
  Future<KeyFileSaveResult?> saveMasterKey(
    Uint8List bytes, {
    required bool Function() canSave,
  }) async {
    final key = MasterKey.parse(utf8.decode(bytes));
    key.destroy();
    try {
      return switch ((await _saveMasterKey(
        bytes.toJS,
        canSave.toJS,
      ).toDart).toDart) {
        'saved' => KeyFileSaveResult.saved,
        'download' => KeyFileSaveResult.downloadRequested,
        'cancelled' => null,
        _ => throw const FormatException('Unexpected key-file result.'),
      };
    } catch (_) {
      throw const FormatException(
        'Could not save the key file. Allow folder access in a browser that supports folder saving, or use the native app.',
      );
    }
  }

  Future<void> nearbyPermission() async {}
  Future<void> nearbyAdvertise(Map<String, Object> metadata) async {}
  Future<List<Map>> nearbyScan() async => [];
  Future<void> nearbyStop() async {}

  Future<List<InstalledApp>> installedApps() async => [];
  Future<List<String>?> scanTotpQr({bool image = false}) async =>
      throw const FormatException(
        'Camera QR scanning currently requires Android. Paste an authenticator URI instead.',
      );
  Future<List<String>> backupCopies(String id) async => List<String>.from(
    jsonDecode((await _list(id.toJS).toDart).toDart) as List,
  );
  Future<String> readBackupCopy(String name) async =>
      (await _read(name.toJS).toDart).toDart;

  /// Whether this host was set up with cloud storage for its owner.
  Future<bool> cloudAvailable() async =>
      (await _cloudAvailable().toDart).toDart;

  /// The browser uses the site it is on.
  bool get cloudNeedsAddress => false;

  /// Newest first. Null means the backup code was refused.
  Future<List<CloudCopy>?> cloudCopies(String code) async {
    final reply = (await _cloudList(code.toJS).toDart).toDart;
    if (reply == 'denied') return null;
    return [
      for (final copy in (jsonDecode(reply) as List).cast<Map>())
        CloudCopy(
          copy['name'] as String,
          copy['size'] as int,
          copy['nonce'] as String?,
        ),
    ];
  }

  Future<String> readCloudCopy(String code, String name) async =>
      (await _cloudRead(code.toJS, name.toJS).toDart).toDart;

  /// Removes every copy of this vault except the newest.
  Future<void> trimCloudCopies(String code, String id) async {
    await _cloudTrim(code.toJS, id.toJS).toDart;
  }

  bool get isAndroid => false;
  bool get isDesktop => false;

  /// Whether the browser promised not to clear this vault to free space.
  Future<bool?> storageProtected() async {
    try {
      return (await web.window.navigator.storage.persisted().toDart).toDart;
    } catch (_) {
      return false;
    }
  }

  /// Browsers may ask the user, so call this only after a user action.
  Future<bool> protectStorage() async {
    try {
      return (await web.window.navigator.storage.persist().toDart).toDart;
    } catch (_) {
      return false;
    }
  }

  Future<DeviceSecurityStatus> deviceSecurityStatus() async =>
      const DeviceSecurityStatus();
  Future<bool> requestAuthenticationSetup(bool deviceLock) async => false;
  Future<String> deviceName() async => 'This browser';
  Future<bool> deviceUnlockEnabled(String id) async => false;
  Future<void> enableDeviceUnlock(String id, Uint8List key) async =>
      throw const FormatException('System lock is available on Android only.');
  Future<Uint8List?> unlockDevice(String id) async => null;
  Future<void> clearDeviceUnlock() async {}
  Future<bool> biometricAvailable() async => false;
  Future<bool> biometricEnabled(String id) async => false;
  Future<void> enableBiometric(String id, Uint8List key) async =>
      throw const FormatException(
        'Hardware-bound quick unlock is currently supported on Android only.',
      );
  Future<Uint8List?> unlockBiometric(String id) async => null;
  Future<void> cancelBiometric() async {}
  Future<void> clearBiometric() async {}
  Future<List<String>> certificates(String package) async => [];
  Future<bool> requestAutofill() async => false;
  Future<void> updateAutofill(
    List<VaultEntry> entries,
    VaultPreferences prefs,
    DateTime deadline,
  ) async {}
  Future<void> clearAutofill() async {}
  Future<String?> chooseBackupDirectory() async =>
      (await _choose().toDart).toDart;
  Future<void> writeBackup(String directory, String snapshot, String id) async {
    VaultBundle.parse(snapshot);
    checkId(id);
    await _write(directory.toJS, snapshot.toJS, id.toJS).toDart;
  }
}
