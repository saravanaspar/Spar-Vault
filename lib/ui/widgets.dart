import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vault_core/vault_core.dart';

import 'theme.dart';

export 'theme.dart';

/// Icon and title shared by every dialog.
Widget dialogTitle(String text, IconData icon, {Color? color}) => Row(
  children: [
    Icon(icon, color: color ?? accent, size: 24),
    const SizedBox(width: 12),
    Expanded(child: Text(text)),
  ],
);

/// The app icon on a soft, still glow.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 64});
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.22),
    child: Image.asset(
      'assets/branding/app_icon.png',
      width: size,
      height: size,
      excludeFromSemantics: true,
    ),
  );
}

/// Text field with inline errors. Secret fields can offer a timed reveal.
class VField extends StatefulWidget {
  const VField({
    super.key,
    required this.controller,
    required this.label,
    required this.touch,
    this.secret = false,
    this.revealable = false,
    this.autofocus = false,
    this.maxLines = 1,
    this.focusNode,
    this.errorText,
    this.helperText,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.prefixIcon,
    this.suffixIcon,
  });
  final TextEditingController controller;
  final String label;
  final VoidCallback touch;
  final bool secret, revealable, autofocus;
  final int maxLines;
  final FocusNode? focusNode;
  final String? errorText, helperText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged, onSubmitted;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  @override
  State<VField> createState() => _VFieldState();
}

class _VFieldState extends State<VField> {
  bool revealed = false;
  Timer? timer;

  void toggle() {
    widget.touch();
    timer?.cancel();
    setState(() => revealed = !revealed);
    if (revealed) {
      timer = Timer(const Duration(seconds: 20), () {
        if (mounted) setState(() => revealed = false);
      });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    // Its own node, so nearby text is not read as part of the label.
    container: true,
    child: TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      decoration: InputDecoration(
        labelText: widget.label,
        errorText: widget.errorText,
        helperText: widget.helperText,
        prefixIcon: widget.prefixIcon == null
            ? null
            : Icon(widget.prefixIcon, size: 20, color: dimText),
        suffixIcon: widget.secret && widget.revealable
            ? IconButton(
                tooltip: revealed ? 'Hide' : 'Show for 20 seconds',
                onPressed: toggle,
                icon: Icon(
                  revealed
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              )
            : widget.suffixIcon,
      ),
      obscureText: widget.secret && !revealed,
      maxLines: widget.secret ? 1 : widget.maxLines,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      onChanged: (value) {
        widget.touch();
        widget.onChanged?.call(value);
      },
      onSubmitted: widget.onSubmitted,
    ),
  );
}

/// A titled group on a page.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.children,
    this.icon,
    this.iconColor = dimText,
    this.description,
  });
  final String title;
  final String? description;
  final List<Widget> children;
  final IconData? icon;
  final Color iconColor;
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: iconColor),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Semantics(
                  container: true,
                  header: true,
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (description != null) ...[
            const SizedBox(height: 6),
            Text(
              description!,
              style: const TextStyle(color: dimText, height: 1.5),
            ),
          ],
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
}

/// One quiet line of explanation.
class InfoBox extends StatelessWidget {
  const InfoBox({
    super.key,
    required this.text,
    this.icon = Icons.info_outline_rounded,
    this.color = dimText,
  });
  final String text;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Icon(icon, size: 18, color: color),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          text,
          style: TextStyle(fontSize: 13.5, height: 1.45, color: color),
        ),
      ),
    ],
  );
}

/// What a page shows before it has any content.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.actions = const [],
  });
  final IconData icon;
  final String title, text;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      children: [
        Icon(icon, size: 40, color: accent),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: dimText, height: 1.5),
          ),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: actions,
          ),
        ],
      ],
    ),
  );
}

/// A setting with its actions beside it, or below it on a narrow screen.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.active = false,
    this.actions = const [],
  });
  final IconData icon;
  final String title, description;
  final bool active;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (active) ...[const SizedBox(width: 8), const _OnBadge()],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            description,
            style: const TextStyle(
              color: dimText,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
        ],
      );
      final buttons = Wrap(spacing: 8, runSpacing: 8, children: actions);
      final narrow = constraints.maxWidth < 560;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 20, color: active ? accent : dimText),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: narrow && actions.isNotEmpty
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [text, const SizedBox(height: 12), buttons],
                    )
                  : text,
            ),
            if (!narrow && actions.isNotEmpty) ...[
              const SizedBox(width: 16),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.55,
                ),
                child: buttons,
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _OnBadge extends StatelessWidget {
  const _OnBadge();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: successColor.withAlpha(28),
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Text(
      'On',
      style: TextStyle(
        color: successColor,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// A switch whose text lines up with the rest of its card.
class SettingSwitch extends StatelessWidget {
  const SettingSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    // A highlight would end flush with the text, because there is no padding.
    hoverColor: Colors.transparent,
    value: value,
    onChanged: onChanged,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
  );
}

/// First letter of a login, or a note icon.
class EntryAvatar extends StatelessWidget {
  const EntryAvatar({super.key, required this.entry, this.size = 40});
  final VaultEntry entry;
  final double size;
  @override
  Widget build(BuildContext context) {
    final note = entry.kind == EntryKind.note;
    final color = note ? noteColor : accent;
    final icon = note
        ? (entry.totp.isNotEmpty && entry.notes.isEmpty
              ? Icons.timer_outlined
              : Icons.notes_rounded)
        : null;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withAlpha(28),
          borderRadius: BorderRadius.circular(10),
        ),
        child: icon != null
            ? Icon(icon, color: color, size: size / 2)
            : Text(
                entry.title.characters.first.toUpperCase(),
                style: TextStyle(
                  color: color,
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}

/// One line in the vault list.
class EntryRow extends StatelessWidget {
  const EntryRow({
    super.key,
    required this.entry,
    required this.onTap,
    required this.onCopy,
  });
  final VaultEntry entry;
  final VoidCallback onTap, onCopy;
  @override
  Widget build(BuildContext context) {
    final note = entry.kind == EntryKind.note;
    final detail = entry.username.isNotEmpty
        ? entry.username
        : note
        ? 'Secure note'
        : 'No username';
    return ListTile(
      minTileHeight: 68,
      contentPadding: const EdgeInsets.only(left: 14, right: 8),
      leading: EntryAvatar(entry: entry),
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
      subtitle: Text(
        detail,
        // Reads the icons after the name instead of before it.
        semanticsLabel: [
          detail,
          if (entry.favorite) 'favorite',
          if (entry.totp.isNotEmpty) 'has a 2FA code',
          if (entry.attachments.isNotEmpty) 'has files',
        ].join(', '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry.attachments.isNotEmpty)
            const _Marker(Icons.attach_file_rounded, 'Has files'),
          if (entry.totp.isNotEmpty)
            const _Marker(Icons.timer_outlined, 'Has a 2FA code'),
          if (entry.favorite)
            const _Marker(Icons.star_rounded, 'Favorite', color: accent),
          if (entry.password.isNotEmpty && !note)
            IconButton(
              tooltip: 'Copy password',
              icon: const Icon(Icons.copy_rounded, size: 19),
              onPressed: onCopy,
            )
          else
            const SizedBox(width: 8),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _Marker extends StatelessWidget {
  const _Marker(this.icon, this.label, {this.color = dimText});
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: ExcludeSemantics(
      child: Tooltip(
        message: label,
        child: Icon(icon, size: 18, color: color),
      ),
    ),
  );
}

/// A live authenticator code. Tap anywhere on it to copy.
class OtpCard extends StatefulWidget {
  const OtpCard({
    super.key,
    required this.entry,
    required this.copy,
    this.showAccount = true,
  });
  final VaultEntry entry;
  final Future<void> Function(String) copy;
  final bool showAccount;
  @override
  State<OtpCard> createState() => _OtpCardState();
}

class _OtpCardState extends State<OtpCard> {
  TotpConfig? config;
  Timer? timer;
  String? code, problem;
  int remaining = 0;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    _configure();
  }

  @override
  void didUpdateWidget(covariant OtpCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.totp != widget.entry.totp) _configure();
  }

  void _configure() {
    generation++;
    timer?.cancel();
    config?.destroy();
    config = null;
    code = problem = null;
    remaining = 0;
    try {
      config = TotpConfig.parse(widget.entry.totp);
      unawaited(_tick());
      timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_tick()),
      );
    } catch (_) {
      problem = 'Invalid secret';
    }
  }

  Future<void> _tick() async {
    final c = config;
    if (c == null) return;
    final epoch = ++generation;
    final time = DateTime.now();
    try {
      final value = await c.code(time);
      if (mounted && generation == epoch) {
        setState(() {
          code = value;
          problem = null;
          remaining = c.remaining(time);
        });
      }
    } catch (_) {
      if (mounted && generation == epoch) {
        setState(() {
          code = null;
          problem = 'Code unavailable';
        });
      }
    }
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    config?.destroy();
    code = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final low = remaining <= 5;
    final color = low ? warningColor : accent;
    final period = config?.period ?? 30;
    final value = code;
    final copy = value == null ? null : () => unawaited(widget.copy(value));
    final half = (value?.length ?? 0) ~/ 2;
    return Card(
      child: InkWell(
        onTap: copy,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.showAccount) ...[
                      Text(
                        widget.entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      if (widget.entry.username.isNotEmpty)
                        Text(
                          widget.entry.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: dimText, fontSize: 13),
                        ),
                      const SizedBox(height: 6),
                    ],
                    if (problem != null)
                      Text(problem!, style: const TextStyle(color: dangerColor))
                    else
                      Text(
                        value == null
                            ? '••• •••'
                            : '${value.substring(0, half)} ${value.substring(half)}',
                        semanticsLabel: value?.split('').join(' '),
                        style: monoText.copyWith(
                          fontSize: 24,
                          letterSpacing: 2,
                          color: low && value != null ? warningColor : null,
                        ),
                      ),
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                SizedBox.square(
                  dimension: 34,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: remaining.clamp(0, period) / period,
                        strokeWidth: 2.5,
                        color: color,
                        backgroundColor: borderSubtle,
                      ),
                      Center(
                        child: Text(
                          '${remaining}s',
                          style: TextStyle(
                            fontSize: 11,
                            color: low ? warningColor : dimText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              IconButton(
                tooltip: 'Copy authenticator code',
                onPressed: copy,
                icon: const Icon(Icons.copy_rounded, size: 19),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
