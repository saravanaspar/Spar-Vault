import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vault_core/vault_core.dart';

import 'format.dart';
import 'widgets.dart';

class EntryDetails extends StatefulWidget {
  const EntryDetails({
    super.key,
    required this.entry,
    required this.touch,
    required this.copy,
    required this.save,
    required this.edit,
    required this.remove,
  });
  final VaultEntry entry;
  final VoidCallback touch, edit;
  final Future<void> Function(String) copy;
  final Future<void> Function(VaultAttachment) save;
  final Future<void> Function() remove;
  @override
  State<EntryDetails> createState() => _EntryDetailsState();
}

class _EntryDetailsState extends State<EntryDetails> {
  bool revealed = false;
  Timer? timer;
  void reveal() {
    widget.touch();
    setState(() => revealed = !revealed);
    timer?.cancel();
    if (revealed) {
      timer = Timer(const Duration(seconds: 20), () {
        if (mounted) setState(() => revealed = false);
      });
    }
  }

  void copy(String text) {
    widget.touch();
    unawaited(widget.copy(text));
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Widget row(String label, String text, {List<Widget> trailing = const []}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontSize: 12.5, color: dimText),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    text,
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.45,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing.isNotEmpty) ...[const SizedBox(width: 8), ...trailing],
          ],
        ),
      );

  Widget copyRow(String label, String text) => row(
    label,
    text,
    trailing: [
      IconButton(
        tooltip: 'Copy $label',
        onPressed: () => copy(text),
        icon: const Icon(Icons.copy_rounded, size: 19),
      ),
    ],
  );

  Widget passwordRow(String password) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Password',
                    style: TextStyle(fontSize: 12.5, color: dimText),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    revealed ? password : '••••••••••••',
                    semanticsLabel: revealed ? null : 'Hidden',
                    style: monoText.copyWith(
                      fontSize: 15,
                      height: 1.45,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: revealed
                  ? 'Hide password'
                  : 'Show password for 20 seconds',
              onPressed: reveal,
              icon: Icon(
                revealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => copy(password),
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text('Copy password'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
      title: Row(
        children: [
          EntryAvatar(entry: e),
          const SizedBox(width: 14),
          Expanded(
            child: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          IconButton(
            tooltip: 'Delete item',
            onPressed: widget.remove,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (e.username.isNotEmpty) copyRow('Username', e.username),
              if (e.password.isNotEmpty) passwordRow(e.password),
              if (e.totp.isNotEmpty) ...[
                const SizedBox(height: 8),
                OtpCard(entry: e, copy: widget.copy, showAccount: false),
                const SizedBox(height: 8),
              ],
              if (e.url.isNotEmpty) copyRow('Website', e.url),
              if (e.notes.isNotEmpty) copyRow('Notes', e.notes),
              if (e.attachments.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  'Files. Saved copies are not encrypted.',
                  style: TextStyle(fontSize: 12.5, color: dimText),
                ),
                ...e.attachments.map(
                  (a) => row(
                    formatBytes(a.byteLength),
                    a.name,
                    trailing: [
                      IconButton(
                        tooltip: 'Save ${a.name}',
                        onPressed: () => widget.save(a),
                        icon: const Icon(Icons.download_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
              ],
              if (e.history.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Password history (${e.history.length})',
                    style: const TextStyle(fontSize: 14, color: textColor),
                  ),
                  children: e.history
                      .map(
                        (v) => row(
                          'Replaced ${formatDateTime(v.changedAt)}',
                          '••••••••••••',
                          trailing: [
                            IconButton(
                              tooltip: 'Copy previous password',
                              onPressed: () => copy(v.password),
                              icon: const Icon(Icons.copy_rounded, size: 19),
                            ),
                          ],
                        ),
                      )
                      .toList(),
                ),
              const SizedBox(height: 12),
              Text(
                'Updated ${formatDateTime(e.updatedAt)}',
                style: const TextStyle(fontSize: 12.5, color: dimText),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          onPressed: widget.edit,
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Edit item'),
        ),
      ],
    );
  }
}
