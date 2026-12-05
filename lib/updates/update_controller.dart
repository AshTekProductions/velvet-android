import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_log.dart';
import 'update_bridge.dart';

/// UI state for connectivity and software updates. Depends only on
/// [UpdateBridge]: it has no access to storage, profiles, preferences,
/// learning, sessions or devices. The native updater enforces every rule
/// (session interlock, verification, offline defaults); this mirrors it.
class UpdateController extends ChangeNotifier {
  UpdateController({required UpdateBridge bridge}) : _bridge = bridge;

  final UpdateBridge _bridge;
  StreamSubscription<UpdateStatus>? _sub;
  AppLifecycleListener? _lifecycle;
  UpdateStatus _status = UpdateStatus.initial;

  UpdateStatus get status => _status;

  Future<void> attach() async {
    // Returning from Android's settings (for example after allowing Velvet to
    // install updates) must show the current state, not a stale one.
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(_refresh()));
    _sub ??= _bridge.statuses.listen(
      _apply,
      onError: (Object e) => logDiagnostic('updates.stream', e),
    );
    try {
      _apply(await _bridge.status());
    } on Exception catch (e) {
      logDiagnostic('updates.status', e);
    }
  }

  void _apply(UpdateStatus next) {
    _status = next;
    notifyListeners();
  }

  /// Only after the person confirmed the explicit consent dialog.
  Future<void> enableConnectivity() =>
      _bridge.setConnectivity(enabled: true).then((_) => _refresh());

  /// Always available. Cancels any check or download in progress.
  Future<void> goOffline() =>
      _bridge.setConnectivity(enabled: false).then((_) => _refresh());

  Future<String?> check() => _run(_bridge.check);

  Future<String?> download({required bool deviceOffConfirmed}) =>
      _run(() => _bridge.download(deviceOffConfirmed: deviceOffConfirmed));

  Future<String?> install() => _run(_bridge.install);

  Future<void> cancel() => _bridge.cancel().then((_) => _refresh());

  Future<void> openInstallPermissionSettings() =>
      _bridge.openInstallPermissionSettings();

  Future<String?> _run(Future<String?> Function() action) async {
    final String? refusal = await action();
    await _refresh();
    return refusal;
  }

  Future<void> _refresh() async {
    try {
      _apply(await _bridge.status());
    } on Exception catch (e) {
      logDiagnostic('updates.refresh', e);
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    unawaited(_sub?.cancel());
    super.dispose();
  }
}

/// Plain-language text for updater codes. Never blames the person.
String updateMessage(String code) => switch (code) {
  'offline' => 'Internet access is off. Turn it on to check for updates.',
  'not-configured' =>
    "This copy of Velvet hasn't been set up with an official update source, "
        'so it cannot check for updates.',
  'busy' => 'An update step is already running.',
  'no-update' => 'There is no update to download.',
  'session-active' =>
    'Updates are paused during a session. Stop the session first.',
  'confirm-device-off' =>
    'Please confirm your device is switched off before continuing.',
  'incompatible' => 'This update needs a newer version of Android.',
  'install-permission' =>
    'Android needs your permission for Velvet to install updates.',
  'install-declined' => 'The installation was cancelled. Nothing changed.',
  'not-found' || 'no-stable-release' => 'No official release was found.',
  'unsigned-release' =>
    "The latest release isn't a signed Velvet release, so it was ignored.",
  'signature-invalid' => "The release couldn't be verified as an official Velvet release. Nothing was installed.",
  'untrusted-signer' =>
    "The update isn't signed with Velvet's signing key. Nothing was installed.",
  'wrong-package' => 'The download is a different app. Nothing was installed.',
  'checksum-mismatch' =>
    'The download was corrupted or modified, so it was deleted.',
  'size-mismatch' ||
  'interrupted' => 'The download was incomplete, so it was deleted.',
  'not-newer' ||
  'version-mismatch' => "This release isn't newer than your version.",
  'insufficient-storage' => 'There is not enough free storage for the update.',
  'network' => "Velvet couldn't reach GitHub. Check your connection.",
  'host-not-allowed' ||
  'insecure-url' ||
  'port-not-allowed' ||
  'bad-redirect' =>
    'The update server pointed somewhere unexpected, so Velvet stopped.',
  _ => 'The update could not be completed. Nothing was changed.',
};
