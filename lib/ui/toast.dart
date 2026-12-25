import 'dart:async';

import 'package:flutter/material.dart';

import 'theme.dart';

enum ToastKind { info, success, error }

/// Shows one short message above every page and dialog.
///
/// A SnackBar belongs to the page Scaffold, so it is dimmed behind an open
/// dialog, and repeated messages queue up. Here a new message replaces the old
/// one at once.
class ToastHost extends StatefulWidget {
  const ToastHost({super.key, required this.child});
  final Widget child;
  static ToastHostState? of(BuildContext context) =>
      context.findAncestorStateOfType<ToastHostState>();
  @override
  State<ToastHost> createState() => ToastHostState();
}

class ToastHostState extends State<ToastHost> {
  Timer? _timer;
  String? _text;
  ToastKind _kind = ToastKind.info;
  int _id = 0;

  void show(String text, {ToastKind kind = ToastKind.info}) {
    _timer?.cancel();
    setState(() {
      _text = text;
      _kind = kind;
      _id++;
    });
    // Longer messages and errors stay long enough to read.
    final seconds = (text.length / 18).ceil().clamp(
      kind == ToastKind.error ? 6 : 4,
      12,
    );
    _timer = Timer(Duration(seconds: seconds), clear);
  }

  void clear() {
    _timer?.cancel();
    if (mounted && _text != null) setState(() => _text = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // In small windows a dialog's buttons reach the bottom, so use the top.
    final compact =
        media.size.width < compactBreakpoint || media.size.height < 800;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          left: 16,
          right: 16,
          top: compact ? media.padding.top + 8 : null,
          bottom: compact
              ? null
              : media.viewInsets.bottom + media.padding.bottom + 24,
          child: Center(
            heightFactor: 1,
            child: AnimatedSwitcher(
              duration: media.disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              child: _text == null
                  ? const SizedBox.shrink()
                  : _Toast(
                      key: ValueKey(_id),
                      text: _text!,
                      kind: _kind,
                      onTap: clear,
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Toast extends StatelessWidget {
  const _Toast({
    super.key,
    required this.text,
    required this.kind,
    required this.onTap,
  });
  final String text;
  final ToastKind kind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (kind) {
      ToastKind.info => (Icons.info_outline_rounded, accent),
      ToastKind.success => (Icons.check_circle_outline_rounded, successColor),
      ToastKind.error => (Icons.error_outline_rounded, dangerColor),
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Material(
          color: surface,
          elevation: 12,
          shadowColor: Colors.black,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(controlRadius),
            side: BorderSide(color: color.withAlpha(110)),
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 18, 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      text,
                      style: const TextStyle(
                        color: textColor,
                        fontSize: 14,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
