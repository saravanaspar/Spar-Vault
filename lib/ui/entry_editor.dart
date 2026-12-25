import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:vault_core/vault_core.dart';

import '../features/files.dart';
import '../platform/integrations.dart';
import 'app_picker.dart';
import 'format.dart';
import 'widgets.dart';

class EntryEditor extends StatefulWidget {
  const EntryEditor({
    super.key,
    this.entry,
    this.initialKind = EntryKind.login,
    required this.touch,
    required this.integrations,
    required this.copy,
  });
  final VaultEntry? entry;
  final EntryKind initialKind;
  final VoidCallback touch;
  final PlatformIntegrations integrations;
  final Future<void> Function(String) copy;
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor>
    with SingleTickerProviderStateMixin {
  late final TabController sections;
  final scroll = ScrollController();
  int section = 0;
  late final title = TextEditingController(text: widget.entry?.title),
      username = TextEditingController(text: widget.entry?.username),
      password = TextEditingController(text: widget.entry?.password),
      url = TextEditingController(text: widget.entry?.url),
      notes = TextEditingController(text: widget.entry?.notes),
      totp = TextEditingController(text: widget.entry?.totp),
      package = TextEditingController(text: widget.entry?.androidPackage);
  late EntryKind kind = widget.entry?.kind ?? widget.initialKind;
  String? appName;
  List<int> get sectionKinds => [
    0,
    if (kind == EntryKind.login) 1,
    2,
    3,
    if (widget.integrations.isAndroid && kind == EntryKind.login) 4,
  ];
  late bool favorite = widget.entry?.favorite ?? false;
  late List<VaultAttachment> attachments = [...?widget.entry?.attachments];
  late List<String> certs = [...?widget.entry?.androidCertificates];
  String? error;
  bool working = false;
  bool passwordRevealed = false;
  Timer? passwordRevealTimer;
  @override
  void initState() {
    super.initState();
    sections = TabController(length: sectionKinds.length, vsync: this)
      ..addListener(sectionChanged);
    if (widget.integrations.isAndroid &&
        kind == EntryKind.login &&
        package.text.isNotEmpty) {
      unawaited(loadAppName());
    }
  }

  Future<void> loadAppName() async {
    final requested = package.text;
    try {
      final apps = await widget.integrations.installedApps();
      if (!mounted || package.text != requested) return;
      final matches = apps.where((app) => app.package == requested);
      if (matches.isNotEmpty) setState(() => appName = matches.first.name);
    } catch (_) {
      /* A saved binding stays intact if the app is no longer visible. */
    }
  }

  bool get changed {
    final old = widget.entry;
    return title.text != (old?.title ?? '') ||
        username.text != (old?.username ?? '') ||
        password.text != (old?.password ?? '') ||
        url.text != (old?.url ?? '') ||
        notes.text != (old?.notes ?? '') ||
        totp.text != (old?.totp ?? '') ||
        package.text != (old?.androidPackage ?? '') ||
        favorite != (old?.favorite ?? false) ||
        !listEquals(
          attachments.map((a) => a.id).toList(),
          (old?.attachments ?? []).map((a) => a.id).toList(),
        ) ||
        !listEquals(certs, old?.androidCertificates ?? const []);
  }

  /// Cancel, Esc, Back and a click outside all end here.
  Future<void> close() async {
    widget.touch();
    if (changed) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard your changes?'),
          content: const Text('What you typed here has not been saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: dangerColor),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  void sectionChanged() {
    final next = sectionKinds[sections.index];
    if (section == next) return;
    FocusScope.of(context).unfocus();
    passwordRevealTimer?.cancel();
    setState(() {
      section = next;
      passwordRevealed = false;
    });
  }

  void togglePasswordReveal() {
    widget.touch();
    passwordRevealTimer?.cancel();
    setState(() => passwordRevealed = !passwordRevealed);
    if (passwordRevealed) {
      passwordRevealTimer = Timer(const Duration(seconds: 20), () {
        if (mounted) setState(() => passwordRevealed = false);
      });
    }
  }

  void _generatePassword(int length) {
    widget.touch();
    passwordRevealTimer?.cancel();
    setState(() {
      password.text = generatePassword(length: length);
      passwordRevealed = false;
    });
  }

  void showError(String message, int target) {
    setState(() => error = message);
    sections.index = sectionKinds.indexOf(target);
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget field(
    TextEditingController c,
    String label, {
    bool secret = false,
    int lines = 1,
    IconData? prefixIcon,
    Widget? suffixIcon,
    String? helperText,
    TextInputType? keyboardType,
    bool revealable = false,
    bool autofocus = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: VField(
      controller: c,
      label: label,
      secret: secret,
      maxLines: lines,
      touch: widget.touch,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      helperText: helperText,
      keyboardType: keyboardType,
      revealable: revealable,
      autofocus: autofocus,
    ),
  );

  Future<void> attach() async {
    widget.touch();
    setState(() {
      working = true;
      error = null;
    });
    try {
      if (attachments.length >= 10) {
        throw const FormatException('An item can hold ten files.');
      }
      final name = TextEditingController();
      try {
        final picked = await pickNamedBytes(
          limit: maxAttachmentBytes,
          title: 'Choose a file (2 MB at most)',
        );
        if (picked == null) return;
        final bytes = picked.bytes;
        if (!mounted) {
          bytes.fillRange(0, bytes.length, 0);
          return;
        }
        name.text = picked.name;
        try {
          final n = await showDialog<String>(
            context: context,
            builder: (_) => AlertDialog(
              title: dialogTitle('Name this file', Icons.attach_file_rounded),
              content: VField(
                controller: name,
                label: 'File name',
                touch: widget.touch,
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, name.text.trim()),
                  child: const Text('Add file'),
                ),
              ],
            ),
          );
          if (n == null || !mounted) return;
          final a = VaultAttachment(
            id: randomId(),
            name: n,
            base64Bytes: base64Encode(bytes),
          );
          setState(() => attachments.add(a));
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
      } finally {
        name.dispose();
      }
    } on FormatException catch (e) {
      if (mounted) showError(e.message, 3);
    } catch (_) {
      if (mounted) showError('That file could not be read.', 3);
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  void save() {
    widget.touch();
    if (title.text.trim().isEmpty) {
      showError('Give this item a title.', 0);
      return;
    }
    if (totp.text.trim().isNotEmpty) {
      try {
        final c = TotpConfig.parse(totp.text.trim());
        c.destroy();
      } on FormatException catch (e) {
        showError(e.message, 2);
        return;
      }
    }
    try {
      final binding = package.text.trim();
      final old = widget.entry;
      final value = VaultEntry(
        id: old?.id ?? randomId(),
        title: title.text.trim(),
        username: username.text,
        password: password.text,
        url: normalizeWebsite(url.text),
        notes: notes.text,
        totp: totp.text.trim(),
        favorite: favorite,
        kind: kind,
        updatedAt: DateTime.now().toUtc(),
        history: old?.history ?? [],
        attachments: attachments,
        androidPackage: binding,
        androidCertificates: certs,
      );
      Navigator.pop(context, value);
    } on FormatException catch (e) {
      showError(
        e.message,
        e.message == 'Invalid Android package.' &&
                widget.integrations.isAndroid &&
                kind == EntryKind.login
            ? 4
            : section,
      );
    }
  }

  @override
  void dispose() {
    passwordRevealTimer?.cancel();
    sections.removeListener(sectionChanged);
    sections.dispose();
    scroll.dispose();
    for (final c in [title, username, password, url, notes, totp, package]) {
      c.clear();
      c.dispose();
    }
    attachments = [];
    certs = [];
    super.dispose();
  }

  Future<void> chooseApp() async {
    widget.touch();
    final app = await showDialog<InstalledApp>(
      context: context,
      builder: (_) =>
          AppPicker(integrations: widget.integrations, touch: widget.touch),
    );
    if (app == null || !mounted) return;
    setState(() {
      working = true;
      error = null;
    });
    try {
      final values = await widget.integrations.certificates(app.package);
      if (values.isEmpty) {
        throw const FormatException('Could not verify this installed app.');
      }
      if (!mounted) return;
      setState(() {
        package.text = app.package;
        appName = app.name;
        certs = values;
      });
    } catch (_) {
      if (mounted) {
        showError(
          'Could not verify this app. Check that it is still installed and try again.',
          4,
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> scanTotp(bool image) async {
    widget.touch();
    setState(() {
      working = true;
      error = null;
    });
    try {
      final values = await widget.integrations.scanTotpQr(image: image);
      if (!mounted || values == null) return;
      final accounts = values
          .expand((v) => AuthenticatorImport.parse(v).accounts)
          .toList();
      if (accounts.length != 1) {
        throw const FormatException(
          'This QR holds several accounts. Import it from the Codes page instead.',
        );
      }
      setState(() => totp.text = accounts.single.uri);
    } on FormatException catch (e) {
      if (mounted) showError(e.message, 2);
    } catch (_) {
      if (mounted) {
        showError(
          'Could not scan the QR. Allow camera access or choose a clear QR image.',
          2,
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  List<Widget> sectionFields() => switch (section) {
    0 => [
      field(
        title,
        'Title',
        prefixIcon: Icons.label_outline_rounded,
        autofocus: widget.entry == null,
      ),
      if (kind == EntryKind.login) ...[
        field(
          username,
          'Email / username',
          prefixIcon: Icons.person_outline_rounded,
          keyboardType: TextInputType.emailAddress,
        ),
        field(
          password,
          'Password',
          secret: !passwordRevealed,
          prefixIcon: Icons.lock_outline_rounded,
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: passwordRevealed
                    ? 'Hide password'
                    : 'Show password for 20 seconds',
                onPressed: togglePasswordReveal,
                icon: Icon(
                  passwordRevealed
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                ),
              ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: password,
                builder: (context, value, _) => IconButton(
                  tooltip: 'Copy password',
                  onPressed: value.text.isEmpty
                      ? null
                      : () {
                          widget.touch();
                          unawaited(widget.copy(value.text));
                        },
                  icon: const Icon(Icons.copy_rounded, size: 19),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Generate',
              style: TextStyle(color: dimText, fontSize: 13),
            ),
            for (final length in const [12, 20])
              ActionChip(
                tooltip: 'Generate a $length-character password',
                label: Text('$length characters'),
                onPressed: () => _generatePassword(length),
              ),
          ],
        ),
        const SizedBox(height: 14),
        field(
          url,
          'Website',
          prefixIcon: Icons.language_rounded,
          helperText: 'Used to match this login for autofill.',
          keyboardType: TextInputType.url,
        ),
      ] else
        field(notes, 'Secure note', lines: 7),
      SettingSwitch(
        title: 'Favorite',
        value: favorite,
        onChanged: (value) {
          widget.touch();
          setState(() => favorite = value);
        },
      ),
    ],
    1 => [field(notes, 'Extra notes', lines: 7)],
    2 => [
      InfoBox(
        text: widget.integrations.isAndroid
            ? 'Scan the QR code the website shows you, or enter its setup key.'
            : 'Enter the setup key the website shows next to its QR code. Scanning needs the Android app.',
      ),
      const SizedBox(height: 16),
      if (widget.integrations.isAndroid) ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: working ? null : () => scanTotp(false),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text('Scan QR'),
            ),
            OutlinedButton.icon(
              onPressed: working ? null : () => scanTotp(true),
              icon: const Icon(Icons.image_outlined, size: 18),
              label: const Text('Choose QR image'),
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      field(totp, 'Setup key or otpauth link', secret: true, revealable: true),
    ],
    3 => [
      const InfoBox(
        text: 'Up to ten files of 2 MB each, and 8 MB across the whole vault. Files are encrypted here, but copies you save elsewhere are not.',
      ),
      const SizedBox(height: 12),
      ...attachments.map(
        (attachment) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.insert_drive_file_outlined, color: dimText),
          title: Text(
            attachment.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(formatBytes(attachment.byteLength)),
          trailing: IconButton(
            tooltip: 'Remove ${attachment.name}',
            onPressed: () {
              widget.touch();
              setState(() => attachments.remove(attachment));
            },
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: working ? null : attach,
        icon: const Icon(Icons.attach_file_rounded, size: 18),
        label: Text(working ? 'Reading file…' : 'Add a file'),
      ),
    ],
    _ => [
      const InfoBox(
        text: 'Choose the Android app that may receive this login. You approve every fill.',
      ),
      const SizedBox(height: 16),
      if (package.text.isNotEmpty)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.android_rounded, color: dimText),
          title: Text(appName ?? 'Selected Android app'),
          subtitle: Text(
            appName == null
                ? 'Previously saved app binding'
                : 'Verified installed app',
          ),
          trailing: IconButton(
            tooltip: 'Remove app binding',
            onPressed: working
                ? null
                : () => setState(() {
                    package.clear();
                    appName = null;
                    certs = [];
                  }),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      OutlinedButton.icon(
        onPressed: working ? null : chooseApp,
        icon: const Icon(Icons.apps_rounded, size: 18),
        label: Text(working ? 'Verifying app…' : 'Choose installed app'),
      ),
      if (certs.isNotEmpty) ...[
        const SizedBox(height: 12),
        const InfoBox(
          icon: Icons.check_circle_outline_rounded,
          color: successColor,
          text: 'App verified. This login can be used for autofill.',
        ),
      ],
    ],
  };

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(close());
    },
    child: Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final header = Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.entry != null
                          ? 'Edit item'
                          : kind == EntryKind.note
                          ? 'Add secure note'
                          : 'Add login',
                      style: Theme.of(context).dialogTheme.titleTextStyle,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close editor',
                    onPressed: close,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            );
            final tabs = TabBar(
              controller: sections,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              onTap: (_) => widget.touch(),
              tabs: [
                Tab(text: kind == EntryKind.login ? 'Login' : 'Note'),
                if (kind == EntryKind.login) const Tab(text: 'Extra notes'),
                const Tab(text: '2FA'),
                Tab(
                  text: attachments.isEmpty
                      ? 'Files'
                      : 'Files (${attachments.length})',
                ),
                if (widget.integrations.isAndroid && kind == EntryKind.login)
                  const Tab(text: 'Autofill'),
              ],
            );
            final content = Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: InfoBox(
                        icon: Icons.error_outline_rounded,
                        color: dangerColor,
                        text: error!,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  ...sectionFields(),
                ],
              ),
            );
            final actions = Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 24, 16),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: [
                  TextButton(onPressed: close, child: const Text('Cancel')),
                  FilledButton(
                    onPressed: working ? null : save,
                    child: const Text('Save item'),
                  ),
                ],
              ),
            );
            // On short screens or with a large keyboard, let the entire dialog
            // scroll so that the tabs and Save button remain reachable.
            if (constraints.maxHeight < 360 ||
                MediaQuery.textScalerOf(context).scale(14) > 21) {
              return SingleChildScrollView(
                controller: scroll,
                primary: false,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [header, tabs, content, actions],
                ),
              );
            }
            return Column(
              children: [
                header,
                tabs,
                Expanded(
                  child: SingleChildScrollView(
                    key: ValueKey(section),
                    controller: scroll,
                    primary: false,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    child: content,
                  ),
                ),
                actions,
              ],
            );
          },
        ),
      ),
    ),
  );
}
