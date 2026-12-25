import 'package:flutter/material.dart';
import 'package:vault_core/vault_core.dart';

import '../app/version.dart';
import '../platform/updater.dart';
import 'widgets.dart';

enum _Step { checking, current, available, working, done, failed }

/// Checks for a new version as soon as it opens.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.updater, required this.touch});
  final AppUpdater updater;
  final VoidCallback touch;
  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  _Step step = _Step.checking;
  String message = '';
  String? version;
  double progress = 0;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    widget.updater.cancel();
    super.dispose();
  }

  void _show(_Step next, [String text = '']) {
    if (!mounted) return;
    setState(() {
      step = next;
      message = text;
    });
  }

  Future<void> _attempt(Future<void> Function() work) async {
    try {
      await work();
    } on UpdateFailure catch (failure) {
      _show(_Step.failed, failure.message);
    } catch (_) {
      _show(_Step.failed, 'Something went wrong. Try again.');
    }
  }

  Future<void> _check() => _attempt(() async {
    _show(_Step.checking);
    version = await widget.updater.check(appVersion);
    _show(version == null ? _Step.current : _Step.available);
  });

  Future<void> _install() => _attempt(() async {
    widget.touch();
    progress = 0;
    _show(_Step.working);
    final result = await widget.updater.install((value) {
      // Whole percents are enough, and keep the dialog calm.
      if (mounted && (value * 100).floor() != (progress * 100).floor()) {
        setState(() => progress = value);
      }
    });
    _show(_Step.done, result);
  });

  @override
  Widget build(BuildContext context) {
    final installed = appVersion.split('+').first;
    return AlertDialog(
      title: dialogTitle('App update', Icons.system_update_alt_rounded),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Semantics(
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: switch (step) {
                _Step.checking => const [
                  Text('Checking for a new version…'),
                  SizedBox(height: 16),
                  LinearProgressIndicator(),
                ],
                _Step.current => [
                  Text('You have the newest version, $installed.'),
                ],
                _Step.available => [
                  Text(
                    'Version $version is available. You have $installed.\n\nYour vault stays on this device. It locks when the app restarts, so have your password or secure key ready.',
                  ),
                ],
                _Step.working when !widget.updater.showsProgress => [
                  Text('Loading version $version… The page reloads by itself.'),
                ],
                _Step.working => [
                  Text(
                    progress >= 1
                        ? 'Checking the signature and installing…'
                        : 'Downloading version $version…',
                  ),
                  const SizedBox(height: 16),
                  LinearProgressIndicator(
                    value: progress > 0 && progress < 1 ? progress : null,
                  ),
                ],
                _Step.done => [Text(message)],
                _Step.failed => [
                  InfoBox(
                    icon: Icons.warning_amber_rounded,
                    color: warningColor,
                    text: message,
                  ),
                ],
              },
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(switch (step) {
            _Step.current || _Step.done || _Step.failed => 'Close',
            _ => 'Cancel',
          }),
        ),
        if (step == _Step.available)
          FilledButton(
            onPressed: _install,
            child: Text(widget.updater.actionLabel),
          ),
        if (step == _Step.failed)
          FilledButton(
            onPressed: version == null ? _check : _install,
            child: const Text('Try again'),
          ),
      ],
    );
  }
}
