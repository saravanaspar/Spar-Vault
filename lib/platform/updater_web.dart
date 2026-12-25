import 'dart:js_interop';

import 'package:vault_core/vault_core.dart';

@JS('sparUpdateCheck')
external JSPromise<JSString> _check();
@JS('sparUpdateApply')
external JSPromise<JSAny?> _apply();

/// A hosted vault updates from its own host, which already supplies its code.
class AppUpdater {
  static const _offline = UpdateFailure(
    'The site could not be reached. Check your connection.',
  );
  bool get supported => true;

  /// Browsers put off installing the new files while a page keeps animating.
  bool get showsProgress => false;
  String get actionLabel => 'Update and reload';

  Future<String?> check(String installed) async {
    final String hosted;
    try {
      hosted = (await _check().toDart).toDart;
    } catch (_) {
      throw _offline;
    }
    return hosted == installed ? null : hosted.split('+').first;
  }

  Future<String> install(void Function(double progress) onProgress) async {
    try {
      await _apply().toDart;
    } catch (_) {
      throw _offline;
    }
    return 'Reloading…';
  }

  void cancel() {}
}
