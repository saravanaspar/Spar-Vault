import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vault_core/vault_core.dart';

import 'app/vault_controller.dart';
import 'app/version.dart';
import 'features/files.dart';
import 'platform/bridge.dart';
import 'platform/integrations.dart';
import 'platform/updater.dart';
import 'platform/local_store.dart';
import 'platform/nearby.dart';
import 'platform/picker_options.dart';
import 'ui/authenticator_import.dart';
import 'ui/dialogs.dart';
import 'ui/update_dialog.dart';
import 'ui/entry_details.dart';
import 'ui/entry_editor.dart';
import 'ui/format.dart';
import 'ui/nearby_transfer.dart';
import 'ui/toast.dart';
import 'ui/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final entry in <String, String>{
      'Spar Vault': 'LICENSE',
      'DejaVu Sans Mono': 'assets/fonts/LICENSE.txt',
      'Inter': 'third_party/licenses/Inter-OFL.txt',
      'Noto fonts': 'third_party/licenses/Noto-OFL.txt',
      'Flutter': 'third_party/licenses/Flutter.txt',
      'ZXing': 'third_party/licenses/ZXing-Apache-2.0.txt',
      'libfido2': 'third_party/licenses/libfido2.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString(entry.value));
    }
  });
  warmupLinuxWindowId();
  FlutterError.onError = (_) =>
      debugPrint('Spar Vault: UI error (details redacted).');
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Spar Vault: runtime error (details redacted).');
    return true;
  };
  runApp(const SparVaultApp());
}

class SparVaultApp extends StatelessWidget {
  const SparVaultApp({super.key, this.store, this.now, this.integrations});
  final VaultStore? store;
  final DateTime Function()? now;
  final PlatformIntegrations? integrations;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Spar Vault',
    debugShowCheckedModeBanner: false,
    theme: sparTheme(),
    builder: (context, child) => ToastHost(child: child!),
    home: VaultHome(
      store: store ?? createLocalStore(),
      now: now,
      integrations: integrations,
    ),
  );
}

class VaultHome extends StatefulWidget {
  const VaultHome({
    super.key,
    required this.store,
    this.now,
    this.integrations,
  });
  final VaultStore store;
  final DateTime Function()? now;
  final PlatformIntegrations? integrations;
  @override
  State<VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends State<VaultHome> with WidgetsBindingObserver {
  late final VaultController vault;
  late final integrations = widget.integrations ?? PlatformIntegrations();
  final bridge = AutofillBridge();
  late final nearby = NearbyTransfer(
    permission: integrations.nearbyPermission,
    advertise: integrations.isAndroid ? integrations.nearbyAdvertise : null,
    nativeScan: integrations.isAndroid ? integrations.nearbyScan : null,
    nativeStop: integrations.isAndroid ? integrations.nearbyStop : null,
  );
  final keyInput = TextEditingController(),
      passwordInput = TextEditingController(),
      confirmInput = TextEditingController(),
      confirmPassword = TextEditingController(),
      search = TextEditingController();
  final unlockFocus = FocusNode(), searchFocus = FocusNode();
  MasterKey? generated;
  VerifiedBackup? staged;
  Timer? idleTimer, clipboardTimer;
  OverlayEntry? privacy;
  Completer<bool>? foregroundWait;
  DateTime? lastActivity, copiedAt, lastAutomaticBackup;
  String? copiedValue, startupError, backupError, lastAutoSnapshot;
  // Problems shown beside the field or box that caused them.
  String? unlockError, keyError, savedError, passwordError, repeatError;
  bool backupRetryBlocked = false, backupReminderHidden = false;
  bool? storageProtected;
  bool cloudAvailable = false;
  // The device's own prompt comes first; the password and key wait behind it.
  bool quickUnlockOffered = false, otherUnlockShown = false;
  int runningTasks = 0;
  (String, ToastKind)? heldMessage;
  Timer? backupRetryTimer, syncTimer;
  // What this unlocked session knows about the cloud.
  Future<void>? syncRun;
  String? combinedCopy, uploadedNonce, syncedSnapshot;
  bool syncPaused = false, syncAgain = false;
  bool acknowledged = false,
      wasUnlocked = false,
      passwordMode = false,
      enrollPassword = false,
      biometricReady = false,
      deviceUnlockReady = false,
      authenticationPending = false;
  DeviceSecurityStatus deviceSecurity = const DeviceSecurityStatus();
  String? integrationError;
  AppLifecycleState lifecycle = AppLifecycleState.resumed;
  int secretEpoch = 0, section = 0, page = 0, filter = 0;
  Future<void> integrationQueue = Future.value();
  DateTime get now => widget.now?.call() ?? DateTime.now();
  DateTime get deadline => (lastActivity ?? now).add(
    Duration(minutes: vault.preferences.idleMinutes),
  );
  bool get active => vault.unlocked || generated != null || staged != null;
  @override
  void initState() {
    super.initState();
    vault = VaultController(widget.store)..addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_keyEvent);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      // Decided before the first page shows, so its buttons never move.
      cloudAvailable = await integrations.cloudAvailable().timeout(
        const Duration(seconds: 2),
        onTimeout: () => false,
      );
      await vault.initialize();
      if (mounted) {
        passwordMode = vault.passwordEnabled;
        await _biometricState();
        await _storageState();
        if (!mounted) return;
        setState(() => startupError = null);
        _focusUnlock();
        _offerQuickUnlock();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => startupError = 'The vault on this device could not be read. Keep your backup safe, check the device storage and try again.',
        );
      }
    }
  }

  Future<void> _biometricState() async {
    try {
      deviceSecurity = await integrations.deviceSecurityStatus();
      biometricReady =
          vault.vaultId != null &&
          await integrations.biometricEnabled(vault.vaultId!);
      deviceUnlockReady =
          vault.vaultId != null &&
          await integrations.deviceUnlockEnabled(vault.vaultId!);
      integrationError = null;
    } catch (_) {
      biometricReady = false;
      deviceUnlockReady = false;
      if (integrations.isAndroid || integrations.isDesktop) integrationError = 'System authentication integration is unavailable. Rebuild the app after installing this update.';
    }
  }

  Future<void> _storageState() async {
    final value = await integrations.storageProtected();
    if (mounted) setState(() => storageProtected = value);
  }

  /// The cloud account while cloud backup is on: the backup code, and in apps
  /// the site it belongs to. It lives in the encrypted vault.
  String? get _cloudCode {
    final prefs = vault.preferences;
    return prefs.backupEnabled && prefs.backupDirectory.startsWith('cloud:')
        ? prefs.backupDirectory.substring(6)
        : null;
  }

  Future<void> _protectStorage() async {
    await integrations.protectStorage();
    await _storageState();
  }

  /// Puts the cursor in the unlock field where no touch keyboard would cover
  /// the screen and no quicker unlock method is ready.
  void _focusUnlock() {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        _quickUnlockReady) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          vault.initialized &&
          vault.hasVault &&
          !vault.unlocked &&
          generated == null &&
          !Navigator.of(context).canPop()) {
        unlockFocus.requestFocus();
      }
    });
  }

  bool get _quickUnlockReady => biometricReady || deviceUnlockReady;

  /// Opens the phone lock or fingerprint prompt by itself, once each time the
  /// locked app is opened. Dismissing it shows the password and key fields.
  void _offerQuickUnlock() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        !integrations.isAndroid ||
        quickUnlockOffered ||
        !_quickUnlockReady ||
        deviceSecurity.authentication(deviceUnlockReady) != 'ready' ||
        (state != null && state != AppLifecycleState.resumed) ||
        !vault.initialized ||
        !vault.hasVault ||
        vault.unlocked ||
        vault.busy ||
        generated != null ||
        runningTasks > 0 ||
        Navigator.of(context).canPop()) {
      return;
    }
    quickUnlockOffered = true;
    // System lock also accepts an enrolled fingerprint.
    unawaited(_quickUnlock(deviceLock: deviceUnlockReady));
  }

  Future<void> _quickUnlock({required bool deviceLock}) => _act(
    () async {
      try {
        await _biometricUnlock(deviceLock: deviceLock);
      } on PlatformException catch (error) {
        // Closing the prompt is a choice, not a problem to report.
        if (error.code != 'cancelled') rethrow;
      } finally {
        if (mounted && !vault.unlocked) {
          setState(() => otherUnlockShown = true);
        }
      }
    },
    failureMessage: deviceLock
        ? 'System lock did not finish. Use your password or secure key, then turn System lock on again in Settings.'
        : 'Biometric unlock did not finish. Use your password or secure key, then turn it on again in Settings.',
  );

  Future<void> _refreshDeviceSecurity() async {
    await _biometricState();
    if (mounted) setState(() {});
  }

  void _changed() {
    if (!mounted) return;
    if (wasUnlocked && !vault.unlocked) {
      quickUnlockOffered = otherUnlockShown = false;
      syncTimer?.cancel();
      syncTimer = null;
      search.clear();
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
    if (!wasUnlocked && vault.unlocked) {
      backupError = null;
      lastAutomaticBackup = null;
      lastAutoSnapshot = null;
      backupRetryBlocked = false;
      backupRetryTimer?.cancel();
      _resetSync();
      lastActivity = null;
      _touch();
      passwordInput.clear();
      keyInput.clear();
      confirmInput.clear();
      confirmPassword.clear();
      unlockError = null;
      backupReminderHidden = false;
      section = 0;
      page = 0;
      filter = 0;
    }
    wasUnlocked = vault.unlocked;
    if (vault.unlocked && !vault.busy) {
      _syncIntegrations();
      _automaticBackup();
    }
    setState(() {});
  }

  bool _keyEvent(KeyEvent e) {
    if (e is KeyDownEvent) {
      _touch();
      final keyboard = HardwareKeyboard.instance;
      if (active && (keyboard.isControlPressed || keyboard.isMetaPressed)) {
        if (e.logicalKey == LogicalKeyboardKey.keyL) {
          _lock();
          return true;
        }
        if (e.logicalKey == LogicalKeyboardKey.keyF &&
            vault.unlocked &&
            vault.entries.isNotEmpty &&
            !Navigator.of(context).canPop()) {
          setState(() => section = 0);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && vault.unlocked) searchFocus.requestFocus();
          });
          return true;
        }
      }
    }
    return false;
  }

  void _touch() {
    if (!active) return;
    if (_expired()) {
      _lockIdle();
      return;
    }
    lastActivity = now;
    idleTimer?.cancel();
    idleTimer = Timer(
      Duration(minutes: vault.unlocked ? vault.preferences.idleMinutes : 5),
      _lockIdle,
    );
    _syncIntegrations();
  }

  bool _expired() =>
      lastActivity != null &&
      (now.isBefore(lastActivity!) || !now.isBefore(deadline));

  /// Locks and says why, so a vanished screen is not a mystery.
  void _lockIdle() {
    final reason = vault.unlocked
        ? 'Locked after ${plural(vault.preferences.idleMinutes, 'minute')} without activity.'
        : generated != null
        ? 'Setup timed out and that key was discarded. Start again to get a new one.'
        : null;
    _lock();
    if (reason != null) _message(reason);
  }

  void _lock() {
    if (foregroundWait?.isCompleted == false) foregroundWait!.complete(false);
    foregroundWait = null;
    secretEpoch++;
    lastActivity = null;
    idleTimer?.cancel();
    generated?.destroy();
    generated = null;
    staged?.destroy();
    staged = null;
    keyInput.clear();
    passwordInput.clear();
    confirmInput.clear();
    confirmPassword.clear();
    unlockError = null;
    _clearSetupErrors();
    acknowledged = false;
    vault.lock();
    unawaited(integrations.cancelBiometric().catchError((_) {}));
    unawaited(nearby.stop());
    _syncIntegrations();
    Navigator.of(context).popUntil((r) => r.isFirst);
    unawaited(_clearClipboard());
    _focusUnlock();
  }

  void _clearSetupErrors() =>
      keyError = savedError = passwordError = repeatError = null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    lifecycle = state;
    if (state == AppLifecycleState.resumed) {
      if (active && _expired()) _lockIdle();
      privacy?.remove();
      privacy?.dispose();
      privacy = null;
      if (heldMessage case (final text, final kind)) {
        heldMessage = null;
        _message(text, kind: kind);
      }
      if (foregroundWait?.isCompleted == false) foregroundWait!.complete(true);
      foregroundWait = null;
      unawaited(_refreshDeviceSecurity().then((_) => _offerQuickUnlock()));
      if (_cloudCode != null) unawaited(_sync());
      _syncIntegrations();
      if (copiedAt != null &&
          now.difference(copiedAt!) >= const Duration(seconds: 20)) {
        unawaited(_clearClipboard());
      }
    } else {
      // Returning from a file picker or the prompt itself is not a new visit.
      if (runningTasks == 0 &&
          (state == AppLifecycleState.hidden ||
              state == AppLifecycleState.paused)) {
        quickUnlockOffered = false;
      }
      ToastHost.of(context)?.clear();
      if (privacy == null) {
        privacy = OverlayEntry(
          builder: (_) => ColoredBox(
            color: ink,
            child: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset(
                  'assets/branding/app_icon.png',
                  width: 64,
                  height: 64,
                ),
              ),
            ),
          ),
        );
        Overlay.of(context).insert(privacy!);
      }
      // A system prompt can make this Activity inactive or open Android's PIN
      // activity. Keep the privacy cover and inactivity deadline during it.
      if (vault.unlocked &&
          vault.preferences.lockOnBackground &&
          !authenticationPending) {
        _lock();
      }
      if (state == AppLifecycleState.detached) _lock();
      _syncIntegrations();
    }
  }

  void _syncIntegrations() {
    final epoch = secretEpoch;
    integrationQueue = integrationQueue
        .catchError((_) {})
        .then((_) async {
          if (!mounted || epoch != secretEpoch) return;
          if (!vault.unlocked ||
              (vault.preferences.lockOnBackground &&
                  lifecycle != AppLifecycleState.resumed)) {
            await integrations.clearAutofill();
            await bridge.stop();
            return;
          }
          await integrations.updateAutofill(
            vault.entries,
            vault.preferences,
            deadline,
          );
          if (vault.preferences.autofillEnabled) {
            await bridge.update(
              vault.preferences.desktopExtensionId,
              deadline,
              _chooseFill,
            );
          } else {
            await bridge.stop();
          }
        })
        .catchError((_) {
          if (mounted &&
              integrations.isAndroid &&
              vault.unlocked &&
              vault.preferences.autofillEnabled) {
            setState(
              () => integrationError = 'Android autofill could not be updated. Check the service selection below and retry.',
            );
          }
        });
  }

  Future<void> backupQueue = Future.value();
  static const _syncEvery = Duration(seconds: 30);

  void _resetSync() {
    combinedCopy = uploadedNonce = syncedSnapshot = null;
    syncPaused = false;
  }

  bool get _inCloud =>
      syncedSnapshot != null && syncedSnapshot == vault.encryptedBackup;

  /// Runs after every change, when the app opens or returns, and regularly
  /// while the vault is open.
  Future<void> _sync({bool overwrite = false}) {
    if (syncRun != null) {
      syncAgain = true;
      return syncRun!;
    }
    syncAgain = false;
    return syncRun = _syncOnce(overwrite).whenComplete(() {
      syncRun = null;
      // After a failure, the timer tries again.
      if (mounted && syncAgain && backupError == null) _automaticBackup();
    });
  }

  /// Takes in what the newest cloud copy has, then uploads what it lacks. A
  /// copy that cannot be opened is never replaced unless [overwrite] is set.
  Future<void> _syncOnce(bool overwrite) async {
    final account = _cloudCode, id = vault.vaultId, epoch = secretEpoch;
    final dialogs = Navigator.of(context);
    if (account == null ||
        id == null ||
        !vault.unlocked ||
        vault.busy ||
        (syncPaused && !overwrite)) {
      return;
    }
    bool ended() =>
        !mounted ||
        epoch != secretEpoch ||
        !vault.unlocked ||
        vault.vaultId != id ||
        _cloudCode != account;
    String? problem;
    try {
      final copies = await integrations.cloudCopies(account);
      if (ended()) return;
      if (copies == null) {
        syncPaused = true;
        problem = 'The backup code was changed. Turn this off, then on again with the new code.';
        return;
      }
      final newest = copies.where((copy) => copy.vaultId == id).firstOrNull;
      final bool upload;
      if (newest == null || overwrite) {
        upload = true;
      } else if (newest.nonce == vault.nonce) {
        upload = false;
      } else if (newest.name == combinedCopy ||
          newest.nonce != null && newest.nonce == uploadedNonce) {
        upload = !_inCloud;
      } else {
        final snapshot = await integrations.readCloudCopy(account, newest.name);
        if (ended()) return;
        if (vault.busy || dialogs.canPop()) {
          // Items must not change under an open editor or question.
          backupRetryTimer?.cancel();
          backupRetryTimer = Timer(const Duration(seconds: 2), () {
            if (mounted) unawaited(_sync());
          });
          return;
        }
        try {
          upload = await vault.combine(snapshot);
        } on FormatException catch (error) {
          // Trying again cannot help, for example when both exceed a limit.
          syncPaused = true;
          problem = 'Sync stopped. ${error.message}';
          return;
        }
      }
      if (ended()) return;
      combinedCopy = newest?.name;
      final current = vault.encryptedBackup!, nonce = vault.nonce;
      if (upload) {
        await integrations.writeBackup('cloud:$account', current, id);
        if (ended()) return;
        uploadedNonce = nonce;
      }
      syncedSnapshot = current;
      syncPaused = false;
      lastAutomaticBackup = now;
    } on VaultOpenFailure {
      syncPaused = true;
      problem = 'The secure key was replaced on another device. Choose “See copies” and open the newest one with the new key.';
    } catch (_) {
      problem =
          'The cloud could not be reached. Changes sync once you are online.';
    } finally {
      if (!ended()) setState(() => backupError = problem);
    }
  }

  /// Syncs until this exact version is in the cloud, or says why it is not.
  Future<void> _syncNow() async {
    await _sync();
    if (!_inCloud) await _sync();
    if (!_inCloud) throw FormatException(backupError ?? _cloudFailure);
  }

  void _automaticBackup() {
    if (_cloudCode != null) {
      if (!vault.unlocked) return;
      syncTimer ??= Timer.periodic(_syncEvery, (_) {
        // A visible window syncs too when another window has the focus.
        if (lifecycle == AppLifecycleState.resumed ||
            lifecycle == AppLifecycleState.inactive) {
          unawaited(_sync());
        }
      });
      if (!_inCloud) unawaited(_sync());
      return;
    }
    syncTimer?.cancel();
    syncTimer = null;
    if (!vault.unlocked ||
        !vault.preferences.backupEnabled ||
        lastAutoSnapshot == vault.encryptedBackup ||
        backupRetryBlocked) {
      return;
    }
    final snapshot = vault.encryptedBackup!,
        prefs = vault.preferences,
        id = vault.vaultId!,
        epoch = secretEpoch;
    lastAutoSnapshot = snapshot;
    backupQueue = backupQueue.catchError((_) {}).then((_) async {
      try {
        if (!mounted ||
            epoch != secretEpoch ||
            !vault.unlocked ||
            !vault.preferences.backupEnabled ||
            vault.vaultId != id) {
          return;
        }
        await integrations.writeBackup(prefs.backupDirectory, snapshot, id);
        if (!mounted || epoch != secretEpoch || vault.vaultId != id) return;
        backupRetryBlocked = false;
        backupRetryTimer?.cancel();
        if (mounted) {
          setState(() {
            lastAutomaticBackup = now;
            backupError = null;
          });
        }
      } catch (_) {
        if (!mounted || epoch != secretEpoch || vault.vaultId != id) return;
        if (lastAutoSnapshot == snapshot) lastAutoSnapshot = null;
        backupRetryBlocked = true;
        backupRetryTimer?.cancel();
        backupRetryTimer = Timer(const Duration(seconds: 30), () {
          backupRetryBlocked = false;
          if (mounted) _automaticBackup();
        });
        if (mounted) {
          setState(
            () => backupError = 'The last automatic backup failed. Choose the folder again or export a backup now.',
          );
        }
      }
    });
  }

  Future<void> _act(
    Future<void> Function() task, {
    String? failureMessage,
  }) async {
    void failed(String text) => _message(text, kind: ToastKind.error);
    runningTasks++;
    try {
      await task();
    } on SessionExpired {
      failed('The vault is locked. Unlock it and try again.');
    } on ConcurrentVaultChange {
      failed(
        'This vault was changed in another window. Lock and unlock it to see the latest version.',
      );
    } on VaultOpenFailure {
      failed(
        'That didn’t open the vault. Check the credentials and the file. Nothing was changed.',
      );
    } on FormatException catch (e) {
      failed(e.message);
    } on PlatformException catch (e) {
      _message(
        e.message ?? 'Your device refused the request. Check its security settings and try again.',
        kind: e.code == 'cancelled' ? ToastKind.info : ToastKind.error,
      );
    } on MissingPluginException {
      failed('This build is missing a device feature. Reinstall the app.');
    } catch (error) {
      debugPrint('Spar Vault: operation failed (${error.runtimeType}).');
      failed(
        failureMessage ?? 'That didn’t work. Check permissions, free space and the chosen file.',
      );
    } finally {
      runningTasks--;
    }
  }

  /// Held while the privacy cover is up, because messages show above it.
  void _message(String text, {ToastKind kind = ToastKind.info}) {
    if (!mounted) return;
    if (privacy != null) {
      heldMessage = (text, kind);
    } else {
      ToastHost.of(context)?.show(text, kind: kind);
    }
  }

  Future<T?> _dialog<T>(Widget child, {bool dismissible = true}) async {
    final route = DialogRoute<T>(
      context: context,
      barrierDismissible: dismissible,
      builder: (_) => Listener(
        onPointerDown: (_) => _touch(),
        onPointerSignal: (_) => _touch(),
        child: child,
      ),
    );
    final result = await Navigator.of(context).push<T>(route);
    // Text controllers used by callers must outlive the closing animation.
    await route.completed;
    return result;
  }

  Future<bool> _confirm(
    String title,
    String text, {
    String action = 'Continue',
    bool danger = false,
  }) async =>
      await _dialog<bool>(
        AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(child: Text(text)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: danger
                  ? FilledButton.styleFrom(
                      backgroundColor: dangerColor,
                      foregroundColor: const Color(0xFF3B0A0A),
                    )
                  : null,
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> _clearClipboard() async {
    clipboardTimer?.cancel();
    final value = copiedValue;
    if (value == null) return;
    try {
      if ((await Clipboard.getData(Clipboard.kTextPlain))?.text == value) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
      if (copiedValue == value) {
        copiedValue = null;
        copiedAt = null;
      }
    } catch (_) {}
  }

  Future<void> _copy(String text, {MasterKey? enrollment}) async {
    if (text.isEmpty ||
        !(enrollment == null
            ? vault.unlocked
            : identical(enrollment, generated))) {
      return;
    }
    final epoch = secretEpoch;
    await Clipboard.setData(ClipboardData(text: text));
    copiedValue = text;
    copiedAt = now;
    if (epoch != secretEpoch) {
      await _clearClipboard();
      return;
    }
    clipboardTimer?.cancel();
    clipboardTimer = Timer(
      const Duration(seconds: 20),
      () => unawaited(_clearClipboard()),
    );
    _message(
      'Copied. The clipboard is cleared in 20 seconds if possible.',
      kind: ToastKind.success,
    );
  }

  Future<bool> _save(
    String name,
    Uint8List bytes,
    List<String> extensions, {
    String mime = 'application/octet-stream',
  }) async {
    final title = 'Save $name';
    final linuxOpts = await pickerLinuxOptions(title: title);
    ensureDialogForeground(title);
    final result = await FilePicker.saveFile(
      dialogTitle: title,
      fileName: name,
      type: FileType.custom,
      allowedExtensions: extensions,
      mimeType: mime,
      bytes: bytes,
      linuxOptions: linuxOpts,
    );
    // file_picker_web 4.0.1 returns null after requesting a browser download.
    // Its null result is not proof of cancellation or a completed disk save.
    return kIsWeb || result != null;
  }

  Future<void> _saveKey(MasterKey key) async {
    if (!await _confirm(
      'Save an unencrypted key file?',
      'Anyone with this key and your encrypted backup can open the vault. Choose a private folder, separate from backups. Saving there replaces spar-vault-master-key.txt. Older backups may still need the previous key; keep it separately before replacing it.',
    )) {
      return;
    }
    if (!identical(generated, key)) return;
    final epoch = secretEpoch;
    final bytes = Uint8List.fromList(utf8.encode('${key.display()}\n'));
    try {
      final result = await integrations.saveMasterKey(
        bytes,
        canSave: () =>
            mounted && epoch == secretEpoch && identical(generated, key),
      );
      if (result == KeyFileSaveResult.saved) {
        _message(
          'Key file saved. The selected folder now has the current key.',
          kind: ToastKind.success,
        );
      } else if (result == KeyFileSaveResult.downloadRequested) {
        _message(
          'Key file sent to your downloads. If an older copy is there, make sure you keep the new one.',
        );
      }
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  void _enroll() {
    setState(() {
      generated?.destroy();
      generated = MasterKey.generate();
      acknowledged = false;
      confirmInput.clear();
      passwordInput.clear();
      confirmPassword.clear();
      _clearSetupErrors();
    });
    _touch();
  }

  Future<void> _create() async {
    final key = generated;
    if (key == null) return;
    final result = enrollPassword
        ? checkNewPassword(passwordInput.text, confirmPassword.text)
        : (password: null, confirm: null);
    setState(() {
      keyError = keyMatches(key, confirmInput.text)
          ? null
          : confirmInput.text.trim().isEmpty
          ? 'Re-enter the key, or choose the file you just saved.'
          : 'This isn’t the key shown above.';
      savedError = acknowledged ? null : 'Confirm this to continue.';
      passwordError = result.password;
      repeatError = result.confirm;
    });
    if (keyError != null ||
        savedError != null ||
        passwordError != null ||
        repeatError != null) {
      return;
    }
    generated = null;
    await vault.create(
      key,
      password: enrollPassword ? passwordInput.text : null,
    );
    passwordMode = vault.passwordEnabled;
    unawaited(_protectStorage());
  }

  Future<void> _unlock() async {
    if (vault.busy) return;
    final input = passwordMode ? passwordInput : keyInput;
    if (input.text.trim().isEmpty) {
      setState(
        () => unlockError = passwordMode
            ? 'Enter your unlock password.'
            : 'Enter your secure key.',
      );
      unlockFocus.requestFocus();
      return;
    }
    setState(() => unlockError = null);
    String? problem;
    try {
      if (passwordMode) {
        await vault.unlockWithPassword(input.text);
      } else {
        await vault.unlock(MasterKey.parse(input.text));
      }
    } on VaultOpenFailure {
      problem = passwordMode
          ? 'That password doesn’t open this vault. Try again, or use your secure key.'
          : 'That key doesn’t open this vault. Check that it’s the latest one.';
    } on FormatException catch (e) {
      problem = e.message;
    }
    if (problem == null) {
      passwordInput.clear();
      keyInput.clear();
    } else if (mounted && !vault.unlocked) {
      setState(() => unlockError = problem);
      unlockFocus.requestFocus();
      input.selection = TextSelection(
        baseOffset: 0,
        extentOffset: input.text.length,
      );
    }
  }

  Future<void> _importKey() async {
    final epoch = secretEpoch;
    final key = await pickMasterKey();
    if (key == null) return;
    if (!mounted || epoch != secretEpoch) {
      key.destroy();
      return;
    }
    await vault.unlock(key);
    _touch();
  }

  Future<T> _systemAuthentication<T>(Future<T> Function() operation) async {
    if (authenticationPending) {
      throw const FormatException(
        'A system authentication prompt is already open.',
      );
    }
    final epoch = secretEpoch;
    T? result;
    setState(() => authenticationPending = true);
    try {
      result = await operation();
      if (lifecycle != AppLifecycleState.resumed &&
          epoch == secretEpoch &&
          mounted) {
        foregroundWait ??= Completer<bool>();
        final resumed = await foregroundWait!.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => false,
        );
        if (!resumed) throw const SessionExpired();
      }
      if (!mounted || epoch != secretEpoch || (active && _expired())) {
        throw const SessionExpired();
      }
      return result as T;
    } catch (_) {
      if (result is Uint8List) {
        try {
          result.fillRange(0, result.length, 0);
        } on UnsupportedError {
          /* Read-only platform buffer. */
        }
      }
      rethrow;
    } finally {
      authenticationPending = false;
      if (mounted) {
        if (active &&
            (_expired() ||
                (vault.preferences.lockOnBackground &&
                    lifecycle != AppLifecycleState.resumed))) {
          _lock();
        }
        setState(() {});
      }
    }
  }

  Future<void> _biometricUnlock({bool deviceLock = false}) async {
    if (!await _prepareAuthentication(deviceLock)) return;
    final epoch = secretEpoch;
    final received = await _systemAuthentication(
      () => deviceLock
          ? integrations.unlockDevice(vault.vaultId!)
          : integrations.unlockBiometric(vault.vaultId!),
    );
    if (received == null) return;
    // Platform codecs may return a read-only view. Own the buffer we wipe.
    final bytes = Uint8List.fromList(received);
    try {
      received.fillRange(0, received.length, 0);
    } on UnsupportedError {
      // The native root was erased after encoding this platform response.
    }
    try {
      if (epoch != secretEpoch) return;
      await vault.unlock(MasterKey.fromBytes(bytes));
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Future<void> _exportBackup() async {
    _requireSession();
    final snapshot = vault.encryptedBackup;
    if (snapshot == null) return;
    final bytes = Uint8List.fromList(utf8.encode(snapshot));
    final epoch = secretEpoch;
    try {
      if (await _save('spar-vault-${vault.revision}.svlt', bytes, [
        'svlt',
      ], mime: 'application/json')) {
        _message(
          kIsWeb
              ? 'Backup sent to your downloads. Move it somewhere safe.'
              : 'Encrypted backup saved.',
          kind: ToastKind.success,
        );
        if (vault.unlocked && epoch == secretEpoch) {
          await vault.updatePreferences(
            vault.preferences.copyWith(lastBackupAt: now.toUtc()),
          );
        }
      }
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Returns whether the vault on this device was replaced.
  Future<bool> _restore({
    String? snapshot,
    bool verifyOnly = false,
    bool asNewest = false,
  }) async {
    snapshot ??= await pickBackup();
    if (snapshot == null || !mounted) return false;
    final source = snapshot,
        bundle = VaultBundle.parse(source),
        epoch = secretEpoch;
    final checked = await _dialog<VerifiedBackup>(
      BackupCredentials(
        bundle: bundle,
        touch: _touch,
        verify: (choice) => vault.verifyBackup(
          source,
          key: choice.usePassword ? null : MasterKey.parse(choice.value),
          password: choice.usePassword ? choice.value : null,
        ),
      ),
      dismissible: false,
    );
    if (checked == null) return false;
    if (epoch != secretEpoch) {
      checked.destroy();
      return false;
    }
    staged = checked;
    _touch();
    final items = plural(checked.data.entries.length, 'item');
    try {
      if (verifyOnly) {
        _message(
          'This backup works and holds $items. Your vault was not changed.',
          kind: ToastKind.success,
        );
        return false;
      }
      if (vault.hasVault &&
          (!await _confirm(
                'Replace this vault?',
                'The backup holds $items. Restoring it removes everything in the vault on this device. Export that vault first if you may need it.',
                action: 'Replace vault',
                danger: true,
              ) ||
              epoch != secretEpoch)) {
        return false;
      }
      await vault.restoreVerified(checked, asNewest: asNewest);
      _message('Restored $items.', kind: ToastKind.success);
      unawaited(_protectStorage());
      await _clearDeviceBindings();
      passwordMode = vault.passwordEnabled;
      await _biometricState();
      return true;
    } finally {
      checked.destroy();
      if (identical(staged, checked)) staged = null;
    }
  }

  void _requireSession() {
    if (!vault.unlocked || _expired()) {
      if (vault.unlocked) _lock();
      throw const SessionExpired();
    }
  }

  Future<void> _edit([
    VaultEntry? entry,
    EntryKind initialKind = EntryKind.login,
  ]) async {
    _requireSession();
    final epoch = secretEpoch;
    final value = await _dialog<VaultEntry>(
      EntryEditor(
        entry: entry,
        initialKind: initialKind,
        touch: _touch,
        integrations: integrations,
        copy: (text) => _act(() => _copy(text)),
      ),
    );
    if (value != null && epoch == secretEpoch && vault.unlocked) {
      await vault.upsert(value);
    }
  }

  Future<void> _details(VaultEntry entry) async {
    _requireSession();
    final epoch = secretEpoch;
    await _dialog<void>(
      EntryDetails(
        entry: entry,
        touch: _touch,
        copy: (s) => _act(() => _copy(s)),
        save: (a) async {
          if (epoch != secretEpoch || !vault.unlocked) return;
          final b = base64Decode(a.base64Bytes);
          try {
            await _save(a.name, b, [
              a.name.contains('.') ? a.name.split('.').last : 'bin',
            ]);
          } finally {
            b.fillRange(0, b.length, 0);
          }
        },
        edit: () {
          Navigator.pop(context);
          unawaited(_act(() => _edit(entry)));
        },
        remove: () => _act(() async {
          if (await _confirm(
                'Delete “${entry.title}”?',
                'You can’t undo this. Older backups still contain the item.',
                action: 'Delete',
                danger: true,
              ) &&
              epoch == secretEpoch) {
            await vault.delete(entry.id);
            if (!mounted || epoch != secretEpoch) return;
            Navigator.pop(context);
            _message('Item deleted.', kind: ToastKind.success);
          }
        }),
      ),
    );
  }

  Future<void> _passwordSettings() async {
    _requireSession();
    final epoch = secretEpoch, changing = vault.passwordEnabled;
    final password = await _dialog<String>(
      PasswordDialog(changing: changing, touch: _touch),
      dismissible: false,
    );
    if (password == null || epoch != secretEpoch) return;
    await vault.setPassword(password);
    passwordMode = true;
    _message(
      changing ? 'Unlock password changed.' : 'Password unlock is on.',
      kind: ToastKind.success,
    );
  }

  Future<void> _removePassword() async {
    if (!await _confirm(
      'Turn off password unlock?',
      'You will need your secure key to open this vault. Check that you still have it.',
      action: 'Turn off',
      danger: true,
    )) {
      return;
    }
    await vault.setPassword(null);
    passwordMode = false;
    _message('Password unlock is off.', kind: ToastKind.success);
  }

  Future<void> _rotate() async {
    _requireSession();
    if (!await _confirm(
      'Replace the secure key?',
      'The vault is encrypted again with a new key, and quick unlock is turned off on this device. Older backups still need the old key, so keep it with them.',
    )) {
      return;
    }
    _requireSession();
    // Changes on other devices still come with the old key, so take them first.
    if (_cloudCode != null) await _syncNow();
    _requireSession();
    var committed = false;
    final next = MasterKey.generate(), epoch = secretEpoch;
    final needsPassword = vault.passwordEnabled;
    generated = next;
    _touch();
    try {
      final password = await _dialog<String>(
        RotateKeyDialog(
          display: next.display(),
          matches: (text) => keyMatches(next, text),
          needsPassword: needsPassword,
          touch: _touch,
          copy: () => _act(() => _copy(next.display(), enrollment: next)),
          save: () => _act(() => _saveKey(next)),
        ),
        dismissible: false,
      );
      if (password == null || epoch != secretEpoch) return;
      generated = null;
      await vault.rotateKey(next, password: needsPassword ? password : null);
      committed = true;
      await _clearDeviceBindings();
      await _biometricState();
      _message(
        _cloudCode == null ? 'Secure key replaced. Export a fresh backup now.' : 'Secure key replaced. Delete the older cloud copies under Backups, and restore the newest one on your other devices.',
        kind: ToastKind.success,
      );
    } finally {
      if (identical(generated, next)) generated = null;
      if (!committed) next.destroy();
    }
  }

  Future<bool> _prepareAuthentication(bool deviceLock) async {
    await _refreshDeviceSecurity();
    if (integrationError != null) throw FormatException(integrationError!);
    if (deviceSecurity.authentication(deviceLock) == 'ready') return true;
    if (!deviceSecurity.needsSetup(deviceLock)) {
      throw FormatException(deviceSecurity.explanation(deviceLock));
    }
    if (!await _confirm(
      integrations.isAndroid
          ? 'Set up Android authentication'
          : 'Set up System lock',
      '${deviceSecurity.explanation(deviceLock)} Open system settings now?',
    )) {
      return false;
    }
    await integrations.requestAuthenticationSetup(deviceLock);
    await _refreshDeviceSecurity();
    if (deviceSecurity.authentication(deviceLock) != 'ready') {
      _message(deviceSecurity.explanation(deviceLock));
      return false;
    }
    return true;
  }

  Future<void> _enableBiometrics({bool deviceLock = false}) async {
    _requireSession();
    if (!await _prepareAuthentication(deviceLock)) return;
    if (!await _confirm(
      deviceLock ? 'Enable System lock?' : 'Enable fingerprint / face unlock?',
      deviceLock
          ? '${deviceSecurity.systemDescription} Anyone authorized by this device authentication can unlock this vault. It does not recover a deleted vault or replace your backup key.'
          : 'This device will retain a hardware-wrapped copy of the secure key. Losing the key file alone will no longer remove access on this device. Biometrics do not recover a deleted vault.',
    )) {
      return;
    }
    final epoch = secretEpoch, bytes = vault.copyKeyForBiometrics();
    try {
      await _systemAuthentication(
        () => deviceLock
            ? integrations.enableDeviceUnlock(vault.vaultId!, bytes)
            : integrations.enableBiometric(vault.vaultId!, bytes),
      );
      if (epoch != secretEpoch) {
        return;
      }
      await _biometricState();
      setState(() {});
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      if (epoch != secretEpoch) {
        if (deviceLock) {
          await integrations.clearDeviceUnlock();
        } else {
          await integrations.clearBiometric();
        }
      }
    }
  }

  Future<void> _clearDeviceBindings() async {
    await integrations.clearBiometric();
    await integrations.clearDeviceUnlock();
  }

  Future<void> _setAutofill(bool enabled) async {
    _requireSession();
    if (enabled && integrations.isAndroid) {
      await _refreshDeviceSecurity();
      if (integrationError != null) throw FormatException(integrationError!);
      if (!deviceSecurity.autofillSupported) {
        throw const FormatException(
          'Android autofill is unavailable or disabled by device policy.',
        );
      }
      if (!deviceSecurity.autofillSelected) {
        final selected = await integrations.requestAutofill();
        await _refreshDeviceSecurity();
        if (!selected || !deviceSecurity.autofillSelected) {
          _message(
            'Autofill was not enabled. Select Spar Vault in Android autofill settings to use it.',
          );
          return;
        }
      }
    }
    _requireSession();
    await vault.updatePreferences(
      vault.preferences.copyWith(autofillEnabled: enabled),
    );
  }

  Future<void> _autofillSettings() async {
    final selected = await integrations.requestAutofill();
    await _refreshDeviceSecurity();
    _message(
      selected ? 'Spar Vault is now your autofill service.' : 'Spar Vault is not selected. Autofill stays off until you choose it in Android settings.',
    );
  }

  Future<void> _localBackupCopies() async {
    final names = await integrations.backupCopies(vault.vaultId!);
    if (names.isEmpty) {
      _message('No copies in this browser yet.');
      return;
    }
    final name = await _chooseCopy('Copies in this browser', {
      for (final name in names) name: _copyDate(name),
    });
    if (name != null) {
      await _restore(snapshot: await integrations.readBackupCopy(name));
    }
  }

  /// Shows labels and returns the chosen name.
  Future<String?> _chooseCopy(String title, Map<String, String> copies) =>
      _dialog<String>(
        SimpleDialog(
          title: Text(title),
          children: [
            for (final copy in copies.entries)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.history_rounded, color: dimText),
                title: Text(copy.value),
                onTap: () => Navigator.pop(context, copy.key),
              ),
          ],
        ),
      );

  Future<CloudConnection?> _connectCloud({required bool restoring}) =>
      _dialog<CloudConnection>(
        CloudCodeDialog(
          restoring: restoring,
          askAddress: integrations.cloudNeedsAddress,
          touch: _touch,
          connect: integrations.cloudCopies,
        ),
        dismissible: false,
      );

  Future<void> _useCloud(String code) async {
    _requireSession();
    backupError = null;
    lastAutoSnapshot = null;
    _resetSync();
    await vault.updatePreferences(
      vault.preferences.copyWith(
        backupEnabled: true,
        backupDirectory: 'cloud:$code',
      ),
    );
  }

  Future<void> _turnOnCloud() async {
    _requireSession();
    final epoch = secretEpoch, found = await _connectCloud(restoring: false);
    if (found == null || epoch != secretEpoch) return;
    if (found.copies.isNotEmpty &&
        found.copies.every((copy) => copy.vaultId != vault.vaultId)) {
      final restore = await _dialog<bool>(
        AlertDialog(
          title: const Text('Your cloud has a different vault'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: const SingleChildScrollView(
              child: Text(
                'Devices sync when they hold the same vault. Restore the cloud vault to use it here too. It replaces the vault on this device, so export this one first if you need it.',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep both'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Restore cloud vault'),
            ),
          ],
        ),
      );
      if (restore == null || epoch != secretEpoch) return;
      if (restore) return _restoreCloudCopy(found);
    }
    final prefs = vault.preferences;
    final folder =
        prefs.backupEnabled &&
        prefs.backupDirectory != 'browser-storage' &&
        _cloudCode == null;
    await _useCloud(found.code);
    _message(
      folder
          ? 'Sync and cloud backup are on. Copies already in your folder stay there until you delete them.'
          : 'Sync and cloud backup are on.',
      kind: ToastKind.success,
    );
  }

  static const _cloudFailure =
      'The cloud could not be reached. Check your connection.';

  String _cloudDescription(String? account) {
    if (account == null) {
      return integrations.cloudNeedsAddress
          ? 'Keeps this vault the same on all your devices, and stores encrypted copies in your own cloud. You need a Spar Vault site that you host; the project page explains how to set one up.'
          : 'Keeps this vault the same on all your devices, and stores encrypted copies in your own cloud.';
    }
    final (_, site) = splitCloudAccount(account);
    final last = lastAutomaticBackup;
    return 'Syncs with your other devices${site == null ? '' : ' through $site'} while the vault is open, and stores encrypted copies there. ${last == null ? 'Not synced yet.' : 'Last synced at ${formatTime(last)}.'}';
  }

  Future<void> _replaceCloudVersion() async {
    if (!await _confirm(
      'Use this device’s version?',
      'The vault on this device becomes the newest cloud copy. Do this only on the device that has your newest secure key.',
      action: 'Use this version',
    )) {
      return;
    }
    _requireSession();
    await _sync(overwrite: true);
    if (!_inCloud) throw FormatException(backupError ?? _cloudFailure);
    _message('Your cloud has this version now.', kind: ToastKind.success);
  }

  Future<void> _turnOffAutomaticBackup() async {
    _requireSession();
    await vault.updatePreferences(
      vault.preferences.copyWith(backupEnabled: false, backupDirectory: ''),
    );
  }

  Future<void> _restoreFromCloud() async {
    final epoch = secretEpoch, found = await _connectCloud(restoring: true);
    if (found == null || epoch != secretEpoch) return;
    await _restoreCloudCopy(found);
  }

  Future<void> _restoreCloudCopy(CloudConnection cloud) async {
    if (cloud.copies.isEmpty) {
      _message('There are no copies in the cloud yet.');
      return;
    }
    final epoch = secretEpoch;
    final name = await _chooseCopy('Cloud copies', {
      for (final copy in cloud.copies)
        copy.name: '${formatDateTime(copy.time)} · ${formatBytes(copy.size)}',
    });
    if (name == null || epoch != secretEpoch) return;
    final chosen = cloud.copies.firstWhere((copy) => copy.name == name);
    final newest = cloud.copies.firstWhere(
      (copy) => copy.vaultId == chosen.vaultId,
    );
    final older = newest.name != name;
    if (older &&
        !await _confirm(
          'Go back to an older copy?',
          'Items return to how they were on ${formatDateTime(chosen.time)}, on every device that syncs. Items added since then are kept.',
          action: 'Use older copy',
        )) {
      return;
    }
    if (epoch != secretEpoch) return;
    final snapshot = await integrations.readCloudCopy(cloud.code, name);
    if (epoch != secretEpoch) return;
    if (await _restore(snapshot: snapshot, asNewest: older)) {
      await _useCloud(cloud.code);
    }
  }

  Future<void> _seeCloudCopies(String code) async {
    final epoch = secretEpoch, copies = await integrations.cloudCopies(code);
    if (epoch != secretEpoch) return;
    if (copies == null) {
      _message(
        'Your backup code was changed. Turn cloud backup off and on again.',
        kind: ToastKind.error,
      );
      return;
    }
    await _restoreCloudCopy((code: code, copies: copies));
  }

  Future<void> _trimCloud(String code) async {
    if (!await _confirm(
      'Delete older cloud copies?',
      'The current version of your vault stays in the cloud. Do this after you replace the secure key, because older copies still open with the old key.',
      action: 'Delete older copies',
      danger: true,
    )) {
      return;
    }
    _requireSession();
    final id = vault.vaultId!, epoch = secretEpoch;
    // The newest copy is kept, so make sure it is the current version.
    await _syncNow();
    if (epoch != secretEpoch) return;
    await integrations.trimCloudCopies(code, id);
    _message('Older cloud copies deleted.', kind: ToastKind.success);
  }

  /// Copy names hold their creation time in milliseconds.
  String _copyDate(String name) {
    final time = int.tryParse(
      RegExp(r'-(\d{16})-').firstMatch(name)?.group(1) ?? '',
    );
    return time == null
        ? name
        : formatDateTime(DateTime.fromMillisecondsSinceEpoch(time));
  }

  Future<void> _chooseAutomaticBackup() async {
    _requireSession();
    final epoch = secretEpoch, dir = await integrations.chooseBackupDirectory();
    if (dir == null || epoch != secretEpoch) return;
    if (dir == 'browser-storage' &&
        !await _confirm(
          'Keep copies in this browser?',
          'This browser can’t save to a folder. The three newest encrypted copies stay in browser storage and disappear if you clear site data, so keep exporting backups too.',
        )) {
      return;
    }
    if (epoch != secretEpoch) return;
    lastAutoSnapshot = null;
    await vault.updatePreferences(
      vault.preferences.copyWith(backupEnabled: true, backupDirectory: dir),
    );
  }

  Future<VaultEntry?> _chooseFill(String origin) async {
    final waitingEpoch = secretEpoch;
    if (privacy != null) {
      foregroundWait ??= Completer<bool>();
      final resumed = await foregroundWait!.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => false,
      );
      if (!resumed || waitingEpoch != secretEpoch) return null;
    }
    if (!vault.unlocked || _expired()) return null;
    final epoch = secretEpoch,
        matches = vault.entries
            .where(
              (e) =>
                  e.kind == EntryKind.login &&
                  webOrigin(e.url) == origin &&
                  e.password.isNotEmpty,
            )
            .toList();
    if (matches.isEmpty) {
      _message('No saved login matches $origin.');
      return null;
    }
    final selected = await _dialog<VaultEntry>(
      AlertDialog(
        title: const Text('Approve autofill'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(origin, style: const TextStyle(color: textColor)),
              const SizedBox(height: 4),
              const Text('Only this site receives the login you choose.'),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: matches
                      .map(
                        (e) => ListTile(
                          title: Text(e.title),
                          subtitle: Text(e.username),
                          onTap: () => Navigator.pop(context, e),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (epoch != secretEpoch || !vault.unlocked || _expired()) return null;
    return selected;
  }

  Future<void> _sendNearby() async {
    _requireSession();
    if (vault.entries.isEmpty) {
      throw const FormatException('Add an item before sending.');
    }
    final epoch = secretEpoch;
    final name = await integrations.deviceName();
    if (!mounted || epoch != secretEpoch) return;
    await _dialog<void>(
      NearbySendDialog(
        transfer: nearby,
        name: name,
        entries: vault.entries.toList(),
        touch: _touch,
      ),
    );
  }

  Future<void> _receiveNearby() async {
    _requireSession();
    final epoch = secretEpoch;
    final name = await integrations.deviceName();
    if (!mounted || epoch != secretEpoch) return;
    await _dialog<void>(
      NearbyReceiveDialog(
        transfer: nearby,
        name: name,
        touch: _touch,
        import: (entries) async {
          if (epoch != secretEpoch) throw const SessionExpired();
          _requireSession();
          return vault.importEntries(entries);
        },
      ),
    );
  }

  @override
  void dispose() {
    if (foregroundWait?.isCompleted == false) foregroundWait!.complete(false);
    foregroundWait = null;
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_keyEvent);
    idleTimer?.cancel();
    clipboardTimer?.cancel();
    backupRetryTimer?.cancel();
    syncTimer?.cancel();
    privacy?.remove();
    privacy?.dispose();
    generated?.destroy();
    staged?.destroy();
    vault.removeListener(_changed);
    vault.dispose();
    unawaited(integrations.cancelBiometric().catchError((_) {}));
    unawaited(integrations.clearAutofill());
    unawaited(bridge.stop());
    unawaited(nearby.stop());
    unawaited(_clearClipboard());
    for (final c in [
      keyInput,
      passwordInput,
      confirmInput,
      confirmPassword,
      search,
    ]) {
      c.clear();
      c.dispose();
    }
    unlockFocus.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= railBreakpoint;
  bool get _compact => MediaQuery.sizeOf(context).width < compactBreakpoint;
  String get _appName =>
      integrations.isAndroid && !kReleaseMode ? 'Spar Vault Dev' : 'Spar Vault';

  /// Automatic copies in a folder count; copies inside the browser do not,
  /// because they are lost together with the vault.
  bool get _backupOverdue {
    if (vault.entries.isEmpty) return false;
    final prefs = vault.preferences;
    if (prefs.backupEnabled && prefs.backupDirectory != 'browser-storage') {
      return backupError != null;
    }
    final last = prefs.lastBackupAt;
    return last == null ||
        now.difference(last).inDays >= prefs.backupReminderDays;
  }

  String get _backupSummary {
    if (backupError != null) return backupError!;
    if (_cloudCode != null) {
      return lastAutomaticBackup == null
          ? 'Syncing your vault…'
          : 'Your vault is synced and backed up to your cloud.';
    }
    if (lastAutomaticBackup != null) {
      return 'An automatic copy was saved this session.';
    }
    final last = vault.preferences.lastBackupAt;
    return last == null
        ? 'You haven’t exported a backup yet.'
        : 'Last backup exported ${timeAgo(last, now)}.';
  }

  void _open(int target) {
    _touch();
    setState(() => section = target);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _touch(),
    onPointerSignal: (_) => _touch(),
    // Back returns to the list before it leaves the app.
    child: PopScope(
      canPop: !vault.unlocked || section == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(0);
      },
      child: Scaffold(
        appBar: vault.unlocked
            ? AppBar(
                title: Row(
                  children: [
                    const BrandMark(size: 28),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(_appName, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
                actions: [
                  IconButton(
                    tooltip: 'Lock vault (Ctrl+L)',
                    onPressed: _lock,
                    icon: const Icon(Icons.lock_outline_rounded),
                  ),
                  const SizedBox(width: 8),
                ],
              )
            : null,
        body: !vault.initialized
            ? _starting()
            : vault.unlocked
            ? _workspace()
            : _locked(),
        floatingActionButton:
            vault.unlocked &&
                section == 0 &&
                _compact &&
                vault.entries.isNotEmpty
            ? FloatingActionButton(
                tooltip: 'Add item',
                onPressed: vault.busy ? null : () => _act(_chooseNewItem),
                child: const Icon(Icons.add_rounded),
              )
            : null,
        bottomNavigationBar: vault.unlocked && !_wide
            ? NavigationBar(
                selectedIndex: section,
                onDestinationSelected: _open,
                destinations: [
                  for (final (icon, selected, label) in _sections)
                    NavigationDestination(
                      icon: _sectionIcon(icon, label),
                      selectedIcon: _sectionIcon(selected, label),
                      label: label,
                      tooltip: '',
                    ),
                ],
              )
            : null,
      ),
    ),
  );

  static const _sections = [
    (Icons.key_outlined, Icons.key_rounded, 'Vault'),
    (Icons.timer_outlined, Icons.timer_rounded, 'Codes'),
    (Icons.shield_outlined, Icons.shield_rounded, 'Security'),
    (Icons.backup_outlined, Icons.backup_rounded, 'Backups'),
    (Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
  ];

  Widget _sectionIcon(IconData icon, String label) => Badge(
    isLabelVisible: label == 'Backups' && _backupOverdue,
    backgroundColor: warningColor,
    smallSize: 8,
    child: Icon(icon),
  );

  Widget _starting() => SafeArea(
    child: Center(
      child: startupError == null
          ? const CircularProgressIndicator()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: EmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Your vault didn’t open',
                text: startupError!,
                actions: [
                  FilledButton(
                    onPressed: _initialize,
                    child: const Text('Try again'),
                  ),
                  if (vault.hasVault)
                    OutlinedButton(
                      onPressed: () => _act(() => _restore()),
                      child: const Text('Restore a backup'),
                    ),
                ],
              ),
            ),
    ),
  );

  Widget _locked() => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(0, -0.6),
        radius: 1.1,
        colors: const [Color(0xFF1A1E2C), ink],
      ),
    ),
    child: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: generated == null ? 400 : 520,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: BrandMark(size: generated == null ? 72 : 48)),
                const SizedBox(height: 14),
                Text(
                  _appName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: dimText),
                ),
                const SizedBox(height: 20),
                if (generated != null)
                  ..._setup()
                else if (vault.hasVault)
                  ..._unlockForm()
                else
                  ..._welcome(),
                if (vault.busy) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                ],
                const SizedBox(height: 32),
                const Text(
                  'This release has not had an independent security review. Avoid it for high-value secrets.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, height: 1.5, color: dimText),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _heading(String title, String text) => [
    Semantics(
      container: true,
      header: true,
      child: Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
      ),
    ),
    const SizedBox(height: 8),
    Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: dimText, height: 1.5),
    ),
    const SizedBox(height: 28),
  ];

  List<Widget> _welcome() => [
    ..._heading(
      'Your passwords. Your device.',
      kIsWeb
          ? 'Everything is encrypted and stays in this browser. There is no account, and nobody can reset it for you.'
          : 'Everything is encrypted and stays on this device. There is no account, and nobody can reset it for you.',
    ),
    FilledButton(
      onPressed: vault.busy ? null : _enroll,
      child: const Text('Create a new vault'),
    ),
    const SizedBox(height: 10),
    if (cloudAvailable) ...[
      OutlinedButton(
        onPressed: vault.busy
            ? null
            : () => _act(_restoreFromCloud, failureMessage: _cloudFailure),
        child: const Text('Restore from the cloud'),
      ),
      const SizedBox(height: 10),
    ],
    OutlinedButton(
      onPressed: vault.busy ? null : () => _act(() => _restore()),
      child: const Text('Restore a backup'),
    ),
  ];

  List<Widget> _unlockForm() => [
    ..._heading('Welcome back.', 'Unlock your vault on this device.'),
    if (deviceUnlockReady)
      FilledButton.icon(
        onPressed: vault.busy || authenticationPending
            ? null
            : () => _quickUnlock(deviceLock: true),
        icon: const Icon(Icons.lock_open_rounded, size: 18),
        label: const Text('Unlock with System lock'),
      ),
    if (biometricReady) ...[
      if (deviceUnlockReady) const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: vault.busy || authenticationPending
            ? null
            : () => _quickUnlock(deviceLock: false),
        icon: const Icon(Icons.fingerprint_rounded, size: 18),
        label: const Text('Unlock with biometrics'),
      ),
    ],
    if (_quickUnlockReady && !otherUnlockShown) ...[
      const SizedBox(height: 10),
      TextButton(
        onPressed: vault.busy || authenticationPending
            ? null
            : () => setState(() => otherUnlockShown = true),
        child: Text(
          vault.passwordEnabled
              ? 'Use password or secure key'
              : 'Use secure key',
        ),
      ),
    ] else
      ..._otherUnlock(),
  ];

  List<Widget> _otherUnlock() => [
    if (_quickUnlockReady)
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Row(
          children: [
            Expanded(child: Divider()),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Text('or', style: TextStyle(color: dimText)),
            ),
            Expanded(child: Divider()),
          ],
        ),
      ),
    if (vault.passwordEnabled) ...[
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: true, label: Text('Password')),
          ButtonSegment(value: false, label: Text('Secure key')),
        ],
        selected: {passwordMode},
        onSelectionChanged: vault.busy
            ? null
            : (value) {
                keyInput.clear();
                passwordInput.clear();
                setState(() {
                  passwordMode = value.first;
                  unlockError = null;
                });
                _focusUnlock();
              },
      ),
      const SizedBox(height: 16),
    ],
    VField(
      key: ValueKey(passwordMode),
      controller: passwordMode ? passwordInput : keyInput,
      focusNode: unlockFocus,
      label: passwordMode ? 'Unlock password' : 'Secure key',
      secret: true,
      revealable: true,
      touch: _touch,
      errorText: unlockError,
      onChanged: (_) {
        if (unlockError != null) setState(() => unlockError = null);
      },
      onSubmitted: (_) => _act(_unlock),
    ),
    const SizedBox(height: 14),
    if (_quickUnlockReady)
      OutlinedButton(
        onPressed: vault.busy ? null : () => _act(_unlock),
        child: Text(vault.busy ? 'Opening…' : 'Unlock vault'),
      )
    else
      FilledButton(
        onPressed: vault.busy ? null : () => _act(_unlock),
        child: Text(vault.busy ? 'Opening…' : 'Unlock vault'),
      ),
    const SizedBox(height: 6),
    Wrap(
      alignment: WrapAlignment.center,
      children: [
        if (!passwordMode)
          TextButton(
            onPressed: vault.busy ? null : () => _act(_importKey),
            child: const Text('Use a saved key file'),
          ),
        TextButton(
          onPressed: vault.busy ? null : () => _act(() => _restore()),
          child: const Text('Restore a backup'),
        ),
        if (cloudAvailable)
          TextButton(
            onPressed: vault.busy
                ? null
                : () => _act(_restoreFromCloud, failureMessage: _cloudFailure),
            child: const Text('Restore from the cloud'),
          ),
      ],
    ),
  ];

  Widget _step(int number, String title, String text, List<Widget> children) =>
      Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                container: true,
                header: true,
                child: Text(
                  '$number. $title',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(text, style: const TextStyle(color: dimText, height: 1.5)),
              const SizedBox(height: 14),
              ...children,
            ],
          ),
        ),
      );

  List<Widget> _setup() => [
    ..._heading(
      'Keep your secure key safe',
      'This key always opens your vault. Lose it and every other unlock method, and the vault stays closed for good.',
    ),
    _step(
      1,
      'Save the key',
      'Store it somewhere private, away from this device.',
      [
        KeyPanel(
          value: generated!.display(),
          copy: () =>
              _act(() => _copy(generated!.display(), enrollment: generated)),
          save: () => _act(() => _saveKey(generated!)),
        ),
      ],
    ),
    _step(
      2,
      'Check your copy',
      'This makes sure what you saved really works.',
      [
        KeyField(
          controller: confirmInput,
          label: 'Re-enter the secure key',
          touch: _touch,
          errorText: keyError,
          onError: (error) => setState(() => keyError = error),
        ),
        CheckboxListTile(
          value: acknowledged,
          onChanged: (value) => setState(() {
            acknowledged = value ?? false;
            savedError = null;
          }),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'I saved this key, and I know nobody can reset it.',
          ),
          subtitle: savedError == null
              ? null
              : Text(savedError!, style: const TextStyle(color: dangerColor)),
        ),
      ],
    ),
    _step(
      3,
      'Add a password',
      'Optional. Easier to type every day than the key.',
      [
        SettingSwitch(
          title: 'Unlock with a password too',
          value: enrollPassword,
          onChanged: (value) => setState(() {
            enrollPassword = value;
            passwordInput.clear();
            confirmPassword.clear();
            passwordError = repeatError = null;
          }),
        ),
        if (enrollPassword) ...[
          const SizedBox(height: 8),
          VField(
            controller: passwordInput,
            label: 'Unlock password (15+ characters)',
            secret: true,
            revealable: true,
            touch: _touch,
            errorText: passwordError,
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (passwordError != null) setState(() => passwordError = null);
            },
          ),
          const SizedBox(height: 14),
          VField(
            controller: confirmPassword,
            label: 'Repeat the password',
            secret: true,
            revealable: true,
            touch: _touch,
            errorText: repeatError,
            onChanged: (_) {
              if (repeatError != null) setState(() => repeatError = null);
            },
          ),
        ],
      ],
    ),
    const SizedBox(height: 6),
    FilledButton(
      onPressed: vault.busy ? null : () => _act(_create),
      child: const Text('Create encrypted vault'),
    ),
    const SizedBox(height: 6),
    TextButton(
      onPressed: vault.busy ? null : _lock,
      child: const Text('Cancel'),
    ),
  ];

  Widget _workspace() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_wide)
        NavigationRail(
          selectedIndex: section,
          onDestinationSelected: _open,
          labelType: NavigationRailLabelType.all,
          minWidth: 92,
          destinations: [
            for (final (icon, selected, label) in _sections)
              NavigationRailDestination(
                icon: _sectionIcon(icon, label),
                selectedIcon: _sectionIcon(selected, label),
                label: Text(label),
                padding: const EdgeInsets.symmetric(vertical: 4),
              ),
          ],
        ),
      Expanded(
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                child: KeyedSubtree(
                  key: ValueKey(section),
                  child: switch (section) {
                    0 => _vaultPage(),
                    1 => _codesPage(),
                    2 => _securityPage(),
                    3 => _backupPage(),
                    _ => _settingsPage(),
                  },
                ),
              ),
            ),
            if (vault.busy)
              const Align(
                alignment: Alignment.topCenter,
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _page(
    String title,
    List<Widget> children, {
    String? subtitle,
    List<Widget> actions = const [],
  }) => LayoutBuilder(
    builder: (context, constraints) {
      // The whole width scrolls; only the content is kept to a readable column.
      final side = ((constraints.maxWidth - 840) / 2).clamp(
        _compact ? 16.0 : 28.0,
        double.infinity,
      );
      return ListView(
        padding: EdgeInsets.fromLTRB(side, 20, side, _compact ? 96 : 40),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      container: true,
                      header: true,
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(subtitle, style: const TextStyle(color: dimText)),
                    ],
                  ],
                ),
              ),
              if (!_compact)
                for (final action in actions) ...[
                  const SizedBox(width: 10),
                  action,
                ],
            ],
          ),
          if (_compact && actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 10, children: actions),
          ],
          const SizedBox(height: 20),
          ...children,
        ],
      );
    },
  );

  Widget _addLogin() => FilledButton.icon(
    onPressed: vault.busy ? null : () => _act(() => _edit()),
    icon: const Icon(Icons.add_rounded, size: 20),
    label: const Text('Add login'),
  );

  Widget _addNote() => OutlinedButton.icon(
    onPressed: vault.busy
        ? null
        : () => _act(() => _edit(null, EntryKind.note)),
    icon: const Icon(Icons.note_add_outlined, size: 18),
    label: const Text('Add secure note'),
  );

  /// Phones get one reachable button that asks what to add.
  Future<void> _chooseNewItem() async {
    final kind = await showModalBottomSheet<EntryKind>(
      context: context,
      builder: (context) => Listener(
        onPointerDown: (_) => _touch(),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.key_rounded, color: accent),
                title: const Text('Login'),
                subtitle: const Text('Username, password, website and 2FA'),
                onTap: () => Navigator.pop(context, EntryKind.login),
              ),
              ListTile(
                leading: const Icon(Icons.notes_rounded, color: noteColor),
                title: const Text('Secure note'),
                subtitle: const Text('Private text and files'),
                onTap: () => Navigator.pop(context, EntryKind.note),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
    if (kind != null && mounted && vault.unlocked) await _edit(null, kind);
  }

  /// One line, so the first items stay on screen even on a small phone.
  Widget _backupReminder() {
    final last = vault.preferences.lastBackupAt;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            const Icon(Icons.backup_outlined, size: 20, color: warningColor),
            const SizedBox(width: 12),
            Expanded(
              // The button moves below the text when large text needs the room.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    backupError != null
                        ? 'Automatic backup failed'
                        : last == null
                        ? 'No backup yet'
                        : 'Last backup ${timeAgo(last, now)}',
                  ),
                  TextButton(
                    onPressed: () => _open(3),
                    child: const Text('Back up'),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Hide until next unlock',
              onPressed: () => setState(() => backupReminderHidden = true),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(int index, String label) => ChoiceChip(
    selected: filter == index,
    showCheckmark: false,
    label: Text(label),
    labelStyle: TextStyle(
      fontFamily: 'LocalSans',
      fontSize: 13,
      color: filter == index ? accent : dimText,
      fontWeight: filter == index ? FontWeight.w600 : FontWeight.w400,
    ),
    onSelected: (_) => setState(() {
      filter = index;
      page = 0;
    }),
  );

  Widget _vaultPage() {
    final all = vault.entries;
    if (all.isEmpty) {
      return _page('Your vault', [
        EmptyState(
          icon: Icons.lock_open_rounded,
          title: 'Your vault is empty',
          text: 'Add a login or a private note. Everything you save is encrypted on this device.',
          actions: [_addLogin(), _addNote()],
        ),
      ]);
    }
    final query = search.text.trim().toLowerCase();
    final entries =
        all
            .where(
              (e) =>
                  (filter != 1 || e.kind == EntryKind.login) &&
                  (filter != 2 || e.kind == EntryKind.note) &&
                  (filter != 3 || e.favorite) &&
                  [
                    e.title,
                    e.username,
                    e.url,
                    e.notes,
                  ].any((s) => s.toLowerCase().contains(query)),
            )
            .toList()
          ..sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
    final size = vault.preferences.pageSize,
        pages = (entries.length / size).ceil().clamp(1, 2000);
    page = page.clamp(0, pages - 1);
    final narrowed = query.isNotEmpty || filter != 0;
    final visible = entries.skip(page * size).take(size).toList();

    return _page(
      'Your vault',
      [
        if (_backupOverdue && !backupReminderHidden) _backupReminder(),
        TextField(
          controller: search,
          focusNode: searchFocus,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: 'Search',
            floatingLabelBehavior: FloatingLabelBehavior.never,
            prefixIcon: const Icon(
              Icons.search_rounded,
              size: 20,
              color: dimText,
            ),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    tooltip: 'Clear search',
                    onPressed: () {
                      search.clear();
                      _touch();
                      setState(() => page = 0);
                    },
                  ),
          ),
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) {
            _touch();
            setState(() => page = 0);
          },
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              _filterChip(0, 'All'),
              _filterChip(1, 'Logins'),
              _filterChip(2, 'Notes'),
              _filterChip(3, 'Favorites'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          EmptyState(
            icon: Icons.search_off_rounded,
            title: 'Nothing matches',
            text: query.isEmpty
                ? 'No items in this group yet.'
                : 'Try a different word, or search all items.',
            actions: [
              OutlinedButton(
                onPressed: () {
                  search.clear();
                  setState(() {
                    filter = 0;
                    page = 0;
                  });
                },
                child: const Text('Show all items'),
              ),
            ],
          )
        else
          Card(
            child: Column(
              children: [
                for (final (index, entry) in visible.indexed) ...[
                  if (index > 0) const Divider(indent: 68),
                  EntryRow(
                    entry: entry,
                    onTap: () => _act(() => _details(entry)),
                    onCopy: () => _act(() => _copy(entry.password)),
                  ),
                ],
              ],
            ),
          ),
        if (pages > 1) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Previous page',
                onPressed: page > 0 ? () => setState(() => page--) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              const SizedBox(width: 8),
              Text(
                'Page ${page + 1} of $pages',
                style: const TextStyle(color: dimText),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Next page',
                onPressed: page + 1 < pages
                    ? () => setState(() => page++)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ],
      ],
      subtitle: narrowed
          ? '${entries.length} of ${plural(all.length, 'item')}'
          : plural(all.length, 'item'),
      actions: _compact ? const [] : [_addNote(), _addLogin()],
    );
  }

  Future<void> _importAuthenticators() async {
    _requireSession();
    final epoch = secretEpoch;
    final accounts = await _dialog<List<AuthenticatorAccount>>(
      AuthenticatorImportDialog(integrations: integrations, touch: _touch),
    );
    if (accounts == null || !mounted || epoch != secretEpoch) return;
    _requireSession();
    final identities = <String>{};
    for (final entry in vault.entries.where((entry) => entry.totp.isNotEmpty)) {
      try {
        identities.add(totpIdentity(entry.totp));
      } on FormatException {
        /* Old invalid entries do not block import. */
      }
    }
    final entries = <VaultEntry>[];
    for (final account in accounts) {
      if (!identities.add(totpIdentity(account.uri))) continue;
      entries.add(
        VaultEntry(
          id: randomId(),
          title: account.title,
          username: account.username,
          totp: account.uri,
          kind: EntryKind.note,
          updatedAt: now.toUtc(),
        ),
      );
    }
    final count = await vault.importEntries(entries);
    _message(
      count == 0
          ? 'Those codes are already in your vault.'
          : 'Added ${plural(count, 'code')}.',
      kind: ToastKind.success,
    );
  }

  Widget _codesPage() {
    final codes = vault.entries.where((e) => e.totp.isNotEmpty).toList()
      ..sort(
        (a, b) => '${a.title}\n${a.username}'.toLowerCase().compareTo(
          '${b.title}\n${b.username}'.toLowerCase(),
        ),
      );
    final import = FilledButton.icon(
      onPressed: vault.busy ? null : () => _act(_importAuthenticators),
      icon: Icon(
        integrations.isAndroid
            ? Icons.qr_code_scanner_rounded
            : Icons.add_link_rounded,
        size: 18,
      ),
      label: const Text('Import codes'),
    );
    if (codes.isEmpty) {
      return _page('Authenticator codes', [
        EmptyState(
          icon: Icons.timer_outlined,
          title: 'No codes yet',
          text: 'Import them from Google Authenticator, or add a setup key in the 2FA tab of a login.',
          actions: [import],
        ),
      ]);
    }
    return _page(
      'Authenticator codes',
      [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 620 ? 2 : 1;
            final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final entry in codes)
                  SizedBox(
                    key: ValueKey(entry.id),
                    width: width,
                    child: OtpCard(
                      entry: entry,
                      copy: (code) => _act(() => _copy(code)),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        const InfoBox(
          text: 'Codes depend on this device’s clock being right. Keeping them next to the password is convenient, but it puts both factors in one place.',
        ),
      ],
      subtitle: plural(codes.length, 'code'),
      actions: [import],
    );
  }

  Widget _securityPage() {
    final health = HealthReport(vault.entries);
    final logins = vault.entries
        .where((e) => e.kind == EntryKind.login && e.password.isNotEmpty)
        .length;
    final checks = [
      (
        health.reused,
        'Reused passwords',
        'If one site leaks it, the others are open too.',
        'No reused passwords',
      ),
      (
        health.short,
        'Short passwords',
        'Under $shortPasswordLength characters. Generate a longer one.',
        'No short passwords',
      ),
      (
        health.wordOnly,
        'Letters-only passwords',
        'Add numbers or symbols, or generate a new one.',
        'No letters-only passwords',
      ),
    ];
    final found = checks.where((check) => check.$1.isNotEmpty).toList();
    final passed = checks.where((check) => check.$1.isEmpty).toList();
    final affected = {
      for (final check in found)
        for (final entry in check.$1) entry.id,
    }.length;

    return _page(
      'Security',
      [
        for (final (entries, title, description, _) in found)
          SectionCard(
            title: '$title (${entries.length})',
            icon: Icons.warning_amber_rounded,
            iconColor: warningColor,
            description: description,
            children: [
              for (final (index, entry) in entries.indexed) ...[
                if (index > 0) const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: EntryAvatar(entry: entry, size: 36),
                  title: Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    entry.username.isEmpty ? 'No username' : entry.username,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: dimText,
                  ),
                  onTap: () => _act(() => _edit(entry)),
                ),
              ],
            ],
          ),
        if (passed.isNotEmpty)
          SectionCard(
            title: 'Looking good',
            icon: Icons.verified_user_outlined,
            iconColor: successColor,
            children: [
              for (final (index, check) in passed.indexed) ...[
                if (index > 0) const SizedBox(height: 10),
                InfoBox(
                  icon: Icons.check_rounded,
                  color: successColor,
                  text: check.$4,
                ),
              ],
            ],
          ),
        SectionCard(
          title: 'Backup',
          icon: _backupOverdue
              ? Icons.warning_amber_rounded
              : Icons.backup_outlined,
          iconColor: _backupOverdue ? warningColor : successColor,
          description: _backupSummary,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () => _open(3),
                child: const Text('Open backups'),
              ),
            ),
          ],
        ),
        const InfoBox(
          text: 'These checks run on this device. They can’t tell whether a password has leaked.',
        ),
      ],
      subtitle: logins == 0
          ? 'No passwords to check yet'
          : affected == 0
          ? 'No problems in ${plural(logins, 'password')}'
          : '${plural(affected, 'login needs', 'logins need')} attention',
    );
  }

  Widget _backupPage() {
    final prefs = vault.preferences, cloudCode = _cloudCode;
    final folderOn = prefs.backupEnabled && cloudCode == null;
    final inBrowser = folderOn && prefs.backupDirectory == 'browser-storage';
    return _page(
      'Backups',
      [
        SectionCard(
          title: 'Encrypted backup',
          icon: Icons.shield_outlined,
          description: 'One .svlt file with everything in your vault. Keep it on another device, away from your secure key.',
          children: [
            InfoBox(
              icon: _backupOverdue
                  ? Icons.warning_amber_rounded
                  : Icons.schedule_rounded,
              color: _backupOverdue ? warningColor : dimText,
              text: _backupSummary,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: () => _act(_exportBackup),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Export backup'),
                ),
                OutlinedButton(
                  onPressed: () => _act(() => _restore(verifyOnly: true)),
                  child: const Text('Test a backup'),
                ),
                OutlinedButton(
                  onPressed: () => _act(() => _restore()),
                  child: const Text('Restore a backup'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: prefs.backupReminderDays,
              decoration: const InputDecoration(
                labelText: 'Remind me to export',
              ),
              items: [1, 3, 7, 14, 30]
                  .map(
                    (n) => DropdownMenuItem(
                      value: n,
                      child: Text(n == 1 ? 'Every day' : 'Every $n days'),
                    ),
                  )
                  .toList(),
              onChanged: (v) => _act(
                () => vault.updatePreferences(
                  vault.preferences.copyWith(backupReminderDays: v),
                ),
              ),
            ),
          ],
        ),
        SectionCard(
          title: 'Sync and automatic backup',
          icon: Icons.autorenew_rounded,
          description: 'Everything is encrypted before it leaves the app. Choose where it goes.',
          children: [
            if (prefs.backupEnabled && backupError != null)
              InfoBox(
                icon: cloudCode == null
                    ? Icons.error_outline_rounded
                    : Icons.cloud_off_outlined,
                color: cloudCode == null ? dangerColor : warningColor,
                text: backupError!,
              ),
            if (cloudAvailable || cloudCode != null) ...[
              SettingRow(
                icon: Icons.cloud_outlined,
                title: 'Your own cloud (Cloudflare R2)',
                description: _cloudDescription(cloudCode),
                active: cloudCode != null,
                actions: cloudCode == null
                    ? [
                        FilledButton(
                          onPressed: () => _act(_turnOnCloud),
                          child: const Text('Turn on'),
                        ),
                      ]
                    : [
                        if (syncPaused)
                          OutlinedButton(
                            onPressed: () => _act(_replaceCloudVersion),
                            child: const Text('Use this device’s version'),
                          )
                        else
                          OutlinedButton(
                            onPressed: () => _act(() async {
                              await _syncNow();
                              _message(
                                'Everything is synced.',
                                kind: ToastKind.success,
                              );
                            }),
                            child: const Text('Sync now'),
                          ),
                        OutlinedButton(
                          onPressed: () => _act(
                            () => _seeCloudCopies(cloudCode),
                            failureMessage: _cloudFailure,
                          ),
                          child: const Text('See copies'),
                        ),
                        OutlinedButton(
                          onPressed: () => _act(
                            () => _trimCloud(cloudCode),
                            failureMessage: _cloudFailure,
                          ),
                          child: const Text('Delete older copies'),
                        ),
                        TextButton(
                          onPressed: () => _act(_turnOffAutomaticBackup),
                          child: const Text('Turn off'),
                        ),
                      ],
              ),
              const Divider(),
            ],
            SettingRow(
              icon: Icons.folder_outlined,
              title: kIsWeb
                  ? 'A folder or this browser'
                  : 'A folder on this device',
              description: inBrowser
                  ? 'The three newest copies are in this browser. Clearing site data removes them too, so export a backup as well.'
                  : 'Backup only, no sync. Keeps the seven newest automatic copies, which end in .json. Your secure key, exported .svlt backups and other files are never deleted.',
              active: folderOn,
              actions: [
                OutlinedButton(
                  onPressed: () => _act(_chooseAutomaticBackup),
                  child: Text(folderOn ? 'Change folder' : 'Choose a folder'),
                ),
                if (inBrowser)
                  OutlinedButton(
                    onPressed: () => _act(_localBackupCopies),
                    child: const Text('See copies'),
                  ),
                if (folderOn)
                  TextButton(
                    onPressed: () => _act(_turnOffAutomaticBackup),
                    child: const Text('Turn off'),
                  ),
              ],
            ),
          ],
        ),
        if (storageProtected != null)
          SectionCard(
            title: 'Browser storage',
            icon: Icons.storage_rounded,
            description: storageProtected!
                ? 'This browser won’t clear your vault to free up space. Clearing site data yourself still removes it.'
                : 'This browser may clear your vault when space runs low or after a long break. Protect it, and keep an exported backup.',
            children: [
              if (storageProtected!)
                const InfoBox(
                  icon: Icons.check_circle_outline_rounded,
                  color: successColor,
                  text: 'Storage is protected.',
                )
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: () => _act(() async {
                      await _protectStorage();
                      _message(
                        storageProtected == true ? 'Storage is protected.' : 'The browser declined. Installing this site as an app or bookmarking it can help.',
                        kind: storageProtected == true
                            ? ToastKind.success
                            : ToastKind.info,
                      );
                    }),
                    child: const Text('Protect storage'),
                  ),
                ),
            ],
          ),
        if (nearby.available)
          SectionCard(
            title: 'Send to a nearby device',
            icon: Icons.sync_alt_rounded,
            description: 'Copy items straight to another device running Spar Vault. Both must be unlocked and on the same Wi-Fi or hotspot. Start with Receive on the other device.',
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _act(_sendNearby),
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text('Send'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _act(_receiveNearby),
                    icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                    label: const Text('Receive'),
                  ),
                ],
              ),
            ],
          ),
      ],
      subtitle: cloudCode == null
          ? 'Your vault exists only here until you back it up'
          : 'Synced with your other devices through your own cloud',
    );
  }

  Widget _settingsPage() {
    final prefs = vault.preferences;
    return _page('Settings', [
      SectionCard(
        title: 'Locking and layout',
        icon: Icons.tune_rounded,
        children: [
          SettingSwitch(
            title: kIsWeb
                ? 'Lock when I leave this tab'
                : 'Lock as soon as I leave the app',
            subtitle: 'When off, the vault stays open until the idle limit.',
            value: prefs.lockOnBackground,
            onChanged: (v) => _act(
              () => vault.updatePreferences(
                vault.preferences.copyWith(lockOnBackground: v),
              ),
            ),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<int>(
            isExpanded: true,
            key: ValueKey('idle-${prefs.idleMinutes}'),
            initialValue: prefs.idleMinutes,
            decoration: const InputDecoration(labelText: 'Lock when idle for'),
            items: [1, 2, 5, 10, 15, 30]
                .map(
                  (n) => DropdownMenuItem(
                    value: n,
                    child: Text(plural(n, 'minute')),
                  ),
                )
                .toList(),
            onChanged: (v) => _act(() async {
              await vault.updatePreferences(
                vault.preferences.copyWith(idleMinutes: v),
              );
              _touch();
            }),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: prefs.pageSize,
            decoration: const InputDecoration(labelText: 'Items per page'),
            items: [10, 20, 50]
                .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                .toList(),
            onChanged: (v) => _act(
              () => vault.updatePreferences(
                vault.preferences.copyWith(pageSize: v),
              ),
            ),
          ),
        ],
      ),
      SectionCard(
        title: 'Ways to unlock',
        icon: Icons.lock_open_rounded,
        children: [
          SettingRow(
            icon: Icons.key_rounded,
            title: 'Secure key',
            description: 'Always works. Nobody can reset it for you.',
            active: true,
            actions: [
              OutlinedButton(
                onPressed: () => _act(_rotate),
                child: const Text('Replace key'),
              ),
            ],
          ),
          const Divider(),
          SettingRow(
            icon: Icons.password_rounded,
            title: 'Password',
            description: 'At least 15 characters.',
            active: vault.passwordEnabled,
            actions: [
              OutlinedButton(
                onPressed: () => _act(_passwordSettings),
                child: Text(
                  vault.passwordEnabled ? 'Change password' : 'Set a password',
                ),
              ),
              if (vault.passwordEnabled)
                TextButton(
                  onPressed: () => _act(_removePassword),
                  child: const Text('Turn off'),
                ),
            ],
          ),
          if (integrations.isAndroid) ...[
            const Divider(),
            SettingRow(
              icon: Icons.fingerprint_rounded,
              title: 'Fingerprint or face',
              description: deviceSecurity.explanation(false),
              active: biometricReady,
              actions: [
                OutlinedButton(
                  onPressed: authenticationPending
                      ? null
                      : () => _act(_enableBiometrics),
                  child: Text(
                    biometricReady ? 'Set up again' : 'Enable biometric unlock',
                  ),
                ),
                if (biometricReady)
                  TextButton(
                    onPressed: authenticationPending
                        ? null
                        : () => _act(() async {
                            await integrations.clearBiometric();
                            await _refreshDeviceSecurity();
                          }),
                    child: const Text('Remove biometric unlock'),
                  ),
              ],
            ),
          ],
          if (integrations.isAndroid || integrations.isDesktop) ...[
            const Divider(),
            SettingRow(
              icon: Icons.phonelink_lock_rounded,
              title: 'System lock',
              description: deviceSecurity.explanation(true),
              active: deviceUnlockReady,
              actions: [
                OutlinedButton(
                  onPressed: authenticationPending
                      ? null
                      : () => _act(() => _enableBiometrics(deviceLock: true)),
                  child: Text(
                    deviceUnlockReady ? 'Set up again' : 'Enable System lock',
                  ),
                ),
                if (deviceUnlockReady)
                  TextButton(
                    onPressed: authenticationPending
                        ? null
                        : () => _act(() async {
                            await integrations.clearDeviceUnlock();
                            await _refreshDeviceSecurity();
                          }),
                    child: const Text('Remove System lock'),
                  ),
              ],
            ),
            if (integrationError != null)
              InfoBox(
                icon: Icons.error_outline_rounded,
                color: dangerColor,
                text: integrationError!,
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _act(_refreshDeviceSecurity),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Check again'),
              ),
            ),
          ],
        ],
      ),
      SectionCard(
        title: 'Autofill',
        icon: Icons.input_rounded,
        children: [
          SettingSwitch(
            title: 'Allow confirmed autofill while unlocked',
            subtitle: 'You approve every request.',
            value: prefs.autofillEnabled,
            onChanged: (v) => _act(() => _setAutofill(v)),
          ),
          if (integrations.isAndroid)
            ..._androidAutofill()
          else if (prefs.autofillEnabled)
            ..._browserAutofill(),
        ],
      ),
      SectionCard(
        title: 'About',
        icon: Icons.info_outline_rounded,
        description: 'Spar Vault $appVersion. No telemetry, no account.',
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (AppUpdater().supported)
                OutlinedButton(
                  onPressed: () => _act(
                    () => _dialog<void>(
                      UpdateDialog(updater: AppUpdater(), touch: _touch),
                      dismissible: false,
                    ),
                  ),
                  child: const Text('Check for updates'),
                ),
              OutlinedButton(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'Spar Vault',
                  applicationVersion: appVersion,
                ),
                child: const Text('Open-source licenses'),
              ),
            ],
          ),
        ],
      ),
    ]);
  }

  List<Widget> _androidAutofill() => [
    const SizedBox(height: 12),
    InfoBox(
      icon: deviceSecurity.autofillSelected
          ? Icons.check_circle_outline_rounded
          : Icons.warning_amber_rounded,
      color: deviceSecurity.autofillSelected ? successColor : warningColor,
      text: deviceSecurity.autofillSelected
          ? 'Android service: Spar Vault selected'
          : vault.preferences.autofillEnabled
          ? 'Autofill is paused. Choose Spar Vault as the autofill service in Android settings.'
          : 'Spar Vault is not your Android autofill service yet.',
    ),
    const SizedBox(height: 12),
    const InfoBox(
      text: 'Works in apps you link to a login. Websites in Android browsers can’t be verified, so they are never filled.',
    ),
    const SizedBox(height: 16),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton(
        onPressed: () => _act(_autofillSettings),
        child: const Text('Open Android autofill settings'),
      ),
    ),
  ];

  List<Widget> _browserAutofill() {
    final id = vault.preferences.desktopExtensionId;
    return [
      const SizedBox(height: 12),
      SettingRow(
        icon: Icons.extension_outlined,
        title: 'Browser extension',
        description: id.isEmpty
            ? 'For Chrome and Edge. Download Browser_Extension.zip from the Spar Vault releases page, follow its README, then enter the extension’s ID here.'
            : 'Linked to $id',
        active: id.isNotEmpty,
        actions: [
          OutlinedButton(
            onPressed: () => _act(_configureExtension),
            child: Text(id.isEmpty ? 'Enter extension ID' : 'Change ID'),
          ),
        ],
      ),
      if (kIsWeb)
        const InfoBox(
          text: 'Keep this tab open and unlocked while you use the extension.',
        )
      else if (bridge.statePath != null) ...[
        const Text(
          'The extension’s setup asks for this file:',
          style: TextStyle(color: dimText),
        ),
        const SizedBox(height: 4),
        SelectableText(
          bridge.statePath!,
          style: monoText.copyWith(fontSize: 12.5, color: textColor),
        ),
      ],
    ];
  }

  Future<void> _configureExtension() async {
    final id = await _dialog<String>(
      ExtensionIdDialog(
        value: vault.preferences.desktopExtensionId,
        touch: _touch,
      ),
      dismissible: false,
    );
    if (id == null || !vault.unlocked) return;
    await vault.updatePreferences(
      vault.preferences.copyWith(desktopExtensionId: id),
    );
  }
}
