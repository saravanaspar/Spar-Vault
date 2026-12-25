import 'package:flutter/material.dart';
import 'package:vault_core/vault_core.dart';

import '../app/vault_controller.dart';
import '../features/files.dart';
import '../platform/cloud_copy.dart';
import 'widgets.dart';

bool keyMatches(MasterKey key, String text) {
  MasterKey? other;
  try {
    other = MasterKey.parse(text);
    return key.matches(other);
  } on FormatException {
    return false;
  } finally {
    other?.destroy();
  }
}

/// Messages for a new unlock password, or nulls when both fields are valid.
({String? password, String? confirm}) checkNewPassword(
  String password,
  String confirm,
) {
  try {
    validateUnlockPassword(password);
  } on FormatException catch (e) {
    return (password: e.message, confirm: null);
  }
  return (
    password: null,
    confirm: password == confirm ? null : 'The passwords don’t match.',
  );
}

/// The full secure key with its copy and save actions.
class KeyPanel extends StatelessWidget {
  const KeyPanel({
    super.key,
    required this.value,
    required this.copy,
    required this.save,
  });
  final String value;
  final VoidCallback copy, save;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(controlRadius),
          border: Border.all(color: accent.withAlpha(70)),
        ),
        child: Semantics(
          container: true,
          child: Text(
            value,
            textAlign: TextAlign.center,
            style: monoText.copyWith(
              fontSize: 16,
              height: 1.7,
              color: textColor,
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          OutlinedButton.icon(
            onPressed: save,
            icon: const Icon(Icons.save_alt_rounded, size: 18),
            label: const Text('Save key file'),
          ),
          OutlinedButton.icon(
            onPressed: copy,
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copy key'),
          ),
        ],
      ),
    ],
  );
}

/// Secure-key entry that can also read a saved key file.
class KeyField extends StatelessWidget {
  const KeyField({
    super.key,
    required this.controller,
    required this.label,
    required this.touch,
    required this.onError,
    this.errorText,
    this.onSubmitted,
  });
  final TextEditingController controller;
  final String label;
  final VoidCallback touch;
  final ValueChanged<String?> onError;
  final String? errorText;
  final ValueChanged<String>? onSubmitted;

  Future<void> _choose(BuildContext context) async {
    touch();
    try {
      final key = await pickMasterKey();
      if (key == null) return;
      if (context.mounted) {
        controller.text = key.display();
        touch();
        onError(null);
      }
      key.destroy();
    } catch (_) {
      if (context.mounted) {
        onError('That file doesn’t contain a complete secure key.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      VField(
        controller: controller,
        label: label,
        secret: true,
        revealable: true,
        touch: touch,
        errorText: errorText,
        onChanged: (_) {
          if (errorText != null) onError(null);
        },
        onSubmitted: onSubmitted,
      ),
      const SizedBox(height: 4),
      TextButton.icon(
        onPressed: () => _choose(context),
        icon: const Icon(Icons.upload_file_rounded, size: 18),
        label: const Text('Use a saved key file'),
      ),
    ],
  );
}

/// Asks for a new unlock password twice and returns it once both match.
class PasswordDialog extends StatefulWidget {
  const PasswordDialog({
    super.key,
    required this.changing,
    required this.touch,
  });
  final bool changing;
  final VoidCallback touch;
  @override
  State<PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<PasswordDialog> {
  final input = TextEditingController(), confirm = TextEditingController();
  String? inputError, confirmError;

  void submit() {
    widget.touch();
    final result = checkNewPassword(input.text, confirm.text);
    setState(() {
      inputError = result.password;
      confirmError = result.confirm;
    });
    if (inputError == null && confirmError == null) {
      Navigator.pop(context, input.text);
    }
  }

  @override
  void dispose() {
    for (final c in [input, confirm]) {
      c.clear();
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: dialogTitle(
      widget.changing ? 'Change unlock password' : 'Turn on password unlock',
      Icons.password_rounded,
    ),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Use a passphrase of at least 15 characters that you use nowhere else. Your secure key keeps working. Nobody can reset either one.',
            ),
            const SizedBox(height: 20),
            VField(
              controller: input,
              label: 'New unlock password',
              secret: true,
              revealable: true,
              autofocus: true,
              touch: widget.touch,
              errorText: inputError,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() => inputError = null),
            ),
            const SizedBox(height: 14),
            VField(
              controller: confirm,
              label: 'Repeat the password',
              secret: true,
              revealable: true,
              touch: widget.touch,
              errorText: confirmError,
              onChanged: (_) => setState(() => confirmError = null),
              onSubmitted: (_) => submit(),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: submit, child: const Text('Save password')),
    ],
  );
}

/// Shows a replacement key and returns once the user has proven they kept it.
/// The result is the new unlock password, or '' when none is in use.
class RotateKeyDialog extends StatefulWidget {
  const RotateKeyDialog({
    super.key,
    required this.display,
    required this.matches,
    required this.needsPassword,
    required this.touch,
    required this.copy,
    required this.save,
  });
  // Text, not the key itself: locking destroys the key while this closes.
  final String display;
  final bool Function(String) matches;
  final bool needsPassword;
  final VoidCallback touch, copy, save;
  @override
  State<RotateKeyDialog> createState() => _RotateKeyDialogState();
}

class _RotateKeyDialogState extends State<RotateKeyDialog> {
  final typed = TextEditingController(),
      password = TextEditingController(),
      confirm = TextEditingController();
  String? keyError, passwordError, confirmError;

  void submit() {
    widget.touch();
    final result = widget.needsPassword
        ? checkNewPassword(password.text, confirm.text)
        : (password: null, confirm: null);
    setState(() {
      keyError = widget.matches(typed.text)
          ? null
          : 'This isn’t the new key shown above.';
      passwordError = result.password;
      confirmError = result.confirm;
    });
    if (keyError == null && passwordError == null && confirmError == null) {
      Navigator.pop(context, password.text);
    }
  }

  @override
  void dispose() {
    for (final c in [typed, password, confirm]) {
      c.clear();
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: dialogTitle('Save your new secure key', Icons.key_rounded),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Nothing changes until you confirm the new key.'),
            const SizedBox(height: 16),
            KeyPanel(
              value: widget.display,
              copy: widget.copy,
              save: widget.save,
            ),
            const SizedBox(height: 20),
            KeyField(
              controller: typed,
              label: 'Re-enter the new key',
              touch: widget.touch,
              errorText: keyError,
              onError: (error) => setState(() => keyError = error),
            ),
            if (widget.needsPassword) ...[
              const SizedBox(height: 12),
              VField(
                controller: password,
                label: 'New unlock password (15+ characters)',
                secret: true,
                revealable: true,
                touch: widget.touch,
                errorText: passwordError,
                onChanged: (_) => setState(() => passwordError = null),
              ),
              const SizedBox(height: 14),
              VField(
                controller: confirm,
                label: 'Repeat the password',
                secret: true,
                revealable: true,
                touch: widget.touch,
                errorText: confirmError,
                onChanged: (_) => setState(() => confirmError = null),
                onSubmitted: (_) => submit(),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: submit, child: const Text('Replace key')),
    ],
  );
}

/// [code] is a cloud account, see [splitCloudAccount].
typedef CloudConnection = ({String code, List<CloudCopy> copies});

/// Asks for the owner's backup code, and in apps also for the address of their
/// site. Returns them once the cloud accepts the code.
class CloudCodeDialog extends StatefulWidget {
  const CloudCodeDialog({
    super.key,
    required this.restoring,
    required this.touch,
    required this.connect,
    this.askAddress = false,
  });
  final bool restoring, askAddress;
  final VoidCallback touch;

  /// Null means the code was refused.
  final Future<List<CloudCopy>?> Function(String code) connect;
  @override
  State<CloudCodeDialog> createState() => _CloudCodeDialogState();
}

class _CloudCodeDialogState extends State<CloudCodeDialog> {
  final input = TextEditingController(), address = TextEditingController();
  bool checking = false;
  String? error, addressError;

  Future<void> submit() async {
    if (checking) return;
    widget.touch();
    final code = normalizeBackupCode(input.text);
    final site = widget.askAddress ? normalizeSite(address.text) : null;
    setState(() {
      error = code == null ? 'The code has 20 letters and numbers.' : null;
      addressError = widget.askAddress && site == null
          ? 'Enter an address like vault.example.com.'
          : null;
      checking = error == null && addressError == null;
    });
    if (!checking) return;
    final account = site == null ? code! : '$code@$site';
    String? problem, addressProblem;
    try {
      final copies = await widget.connect(account);
      // Locking may have closed this dialog while the check was running.
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (copies != null) {
        Navigator.pop<CloudConnection>(context, (
          code: account,
          copies: copies,
        ));
        return;
      }
      problem = 'That code was not accepted. Check it and try again.';
    } catch (_) {
      if (widget.askAddress) {
        addressProblem = 'No cloud backup answered at this address. Check it and your connection.';
      } else {
        problem = 'The cloud could not be reached. Check your connection.';
      }
    }
    if (mounted) {
      setState(() {
        checking = false;
        error = problem;
        addressError = addressProblem;
      });
    }
  }

  @override
  void dispose() {
    input.clear();
    input.dispose();
    address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: dialogTitle(
      widget.restoring ? 'Restore from the cloud' : 'Turn on sync and backup',
      Icons.cloud_outlined,
    ),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.askAddress
                  ? widget.restoring
                        ? 'Enter the address of the Spar Vault site you host and its backup code. You also need the password or secure key of the vault. Sync stays on afterwards.'
                        : 'Enter the address of the Spar Vault site you host and its backup code. Use the same ones on every device to keep them in sync. Only encrypted copies leave this device.'
                  : widget.restoring
                  ? 'Enter your backup code to see your copies. You also need the password or secure key of the vault. Sync stays on afterwards.'
                  : 'Enter your backup code. Use the same one on every device to keep them in sync. Only encrypted copies leave this device.',
            ),
            const SizedBox(height: 20),
            if (widget.askAddress) ...[
              VField(
                controller: address,
                label: 'Site address',
                autofocus: true,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                touch: widget.touch,
                errorText: addressError,
                helperText: 'For example vault.example.com',
                onChanged: (_) {
                  if (addressError != null) {
                    setState(() => addressError = null);
                  }
                },
              ),
              const SizedBox(height: 14),
            ],
            VField(
              controller: input,
              label: 'Backup code',
              autofocus: !widget.askAddress,
              touch: widget.touch,
              errorText: error,
              onChanged: (_) {
                if (error != null) setState(() => error = null);
              },
              onSubmitted: (_) => submit(),
            ),
            if (checking) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: checking ? null : submit,
        child: Text(
          checking
              ? 'Checking…'
              : widget.restoring
              ? 'Show copies'
              : 'Turn on',
        ),
      ),
    ],
  );
}

/// Links the vault to one browser extension. An empty ID unlinks it.
class ExtensionIdDialog extends StatefulWidget {
  const ExtensionIdDialog({
    super.key,
    required this.value,
    required this.touch,
  });
  final String value;
  final VoidCallback touch;
  @override
  State<ExtensionIdDialog> createState() => _ExtensionIdDialogState();
}

class _ExtensionIdDialogState extends State<ExtensionIdDialog> {
  late final input = TextEditingController(text: widget.value);
  String? error;

  void submit() {
    widget.touch();
    final id = input.text.trim();
    if (id.isEmpty || RegExp(r'^[a-p]{32}$').hasMatch(id)) {
      Navigator.pop(context, id);
    } else {
      setState(
        () => error = 'An extension ID is 32 letters from a to p. Copy it from the extension’s options page.',
      );
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: dialogTitle('Browser extension', Icons.extension_outlined),
    content: SizedBox(
      width: 420,
      child: VField(
        controller: input,
        label: 'Extension ID',
        autofocus: true,
        touch: widget.touch,
        errorText: error,
        helperText: 'Shown on the extension’s options page.',
        onChanged: (_) {
          if (error != null) setState(() => error = null);
        },
        onSubmitted: (_) => submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: submit, child: const Text('Save')),
    ],
  );
}

class UnlockChoice {
  const UnlockChoice(this.value, this.usePassword);
  final String value;
  final bool usePassword;
}

/// Unlocks a chosen backup. Wrong credentials keep the dialog open, so the
/// file does not have to be picked again.
class BackupCredentials extends StatefulWidget {
  const BackupCredentials({
    super.key,
    required this.bundle,
    required this.touch,
    required this.verify,
  });
  final VaultBundle bundle;
  final VoidCallback touch;
  final Future<VerifiedBackup> Function(UnlockChoice) verify;
  @override
  State<BackupCredentials> createState() => _BackupCredentialsState();
}

class _BackupCredentialsState extends State<BackupCredentials> {
  final input = TextEditingController();
  late bool password = widget.bundle.passwordSlot != null;
  bool checking = false;
  String? error;

  Future<void> submit() async {
    if (checking) return;
    widget.touch();
    if (input.text.trim().isEmpty) {
      setState(
        () => error = password
            ? 'Enter this backup’s password.'
            : 'Enter this backup’s secure key.',
      );
      return;
    }
    setState(() {
      checking = true;
      error = null;
    });
    String? problem;
    try {
      final checked = await widget.verify(UnlockChoice(input.text, password));
      // Locking may have closed this dialog while the check was running.
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, checked);
      } else {
        checked.destroy();
      }
      return;
    } on VaultOpenFailure {
      problem = password
          ? 'That password doesn’t open this backup. Use the one that was active when it was exported.'
          : 'That key doesn’t open this backup. Use the one that was active when it was exported.';
    } on FormatException catch (e) {
      problem = e.message;
    } catch (_) {
      problem = 'The backup could not be checked. Try again.';
    }
    if (mounted) {
      setState(() {
        checking = false;
        error = problem;
      });
    }
  }

  @override
  void dispose() {
    input.clear();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: dialogTitle('Unlock this backup', Icons.lock_open_rounded),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Use the password or secure key that was active when the backup was exported.',
            ),
            const SizedBox(height: 18),
            if (widget.bundle.passwordSlot != null) ...[
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: true, label: Text('Password')),
                  ButtonSegment(value: false, label: Text('Secure key')),
                ],
                selected: {password},
                onSelectionChanged: checking
                    ? null
                    : (value) {
                        input.clear();
                        setState(() {
                          password = value.first;
                          error = null;
                        });
                      },
              ),
              const SizedBox(height: 16),
            ],
            if (password)
              VField(
                controller: input,
                label: 'Backup password',
                secret: true,
                revealable: true,
                autofocus: true,
                touch: widget.touch,
                errorText: error,
                onChanged: (_) {
                  if (error != null) setState(() => error = null);
                },
                onSubmitted: (_) => submit(),
              )
            else
              KeyField(
                controller: input,
                label: 'Backup secure key',
                touch: widget.touch,
                errorText: error,
                onError: (value) => setState(() => error = value),
                onSubmitted: (_) => submit(),
              ),
            if (checking) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: checking ? null : submit,
        child: Text(checking ? 'Checking…' : 'Unlock backup'),
      ),
    ],
  );
}
