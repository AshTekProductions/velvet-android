import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../updates/update_bridge.dart';
import '../../updates/update_controller.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'connectivity_screen.dart';

String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024).ceil()} KB';
}

String formatCheckTime(DateTime? t) {
  if (t == null) return 'Never';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// Android API level → version name, for compatibility text.
String androidVersionFor(int sdk) => switch (sdk) {
  30 => 'Android 11',
  31 || 32 => 'Android 12',
  33 => 'Android 13',
  34 => 'Android 14',
  35 => 'Android 15',
  36 => 'Android 16',
  _ => 'Android API $sdk',
};

/// Settings › Connectivity › Software updates.
class UpdatesScreen extends StatelessWidget {
  const UpdatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final UpdateController updates = AppScope.of(context).updates;
    return ListenableBuilder(
      listenable: updates,
      builder: (BuildContext context, _) => VelvetPage(
        title: 'Software updates',
        showBack: true,
        children: _content(context, updates, updates.status),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    UpdateController updates,
    UpdateStatus s,
  ) {
    final VelvetStyle style = VelvetStyle.of(context);
    final ReleaseInfo? latest = s.latest;
    final String installed = s.installedVersionName.isEmpty
        ? AppScope.of(context).appInfo.versionName
        : s.installedVersionName;

    Future<void> report(Future<String?> action) async {
      final String? code = await action;
      if (code != null && context.mounted) {
        showVelvetMessage(context, updateMessage(code));
      }
    }

    Future<void> check() async {
      if (!s.online && !await requestConnectivity(context)) return;
      await report(updates.check());
    }

    Future<void> download() async {
      bool confirmed = false;
      if (s.stopUnconfirmed) {
        confirmed = await confirmAction(
          context,
          title: 'Is your device switched off?',
          message:
              "Velvet couldn't confirm that your device stopped last time. Please switch it off by hand "
              'before updating. The updater never sends commands to your device.',
          confirmLabel: "I've switched it off",
        );
        if (!confirmed) return;
      }
      await report(updates.download(deviceOffConfirmed: confirmed));
    }

    return <Widget>[
      Center(child: ConnectivityPill(online: s.online)),
      const SizedBox(height: 14),
      VelvetPanel(
        child: Column(
          children: <Widget>[
            _Fact(label: 'Installed version', value: 'Velvet $installed'),
            _Fact(
              label: 'Latest verified version',
              value: latest == null
                  ? (s.phase == UpdatePhase.upToDate
                        ? 'Velvet $installed (up to date)'
                        : 'Not checked')
                  : 'Velvet ${latest.versionName}',
            ),
            _Fact(
              label: 'Last successful check',
              value: formatCheckTime(s.lastCheck),
            ),
            if (latest != null) ...<Widget>[
              _Fact(
                label: 'Download size',
                value: formatBytes(latest.sizeBytes),
              ),
              _Fact(
                label: 'Compatibility',
                value: s.latestCompatible
                    ? 'Works on this phone (needs ${androidVersionFor(latest.minSdk)} or newer)'
                    : 'Needs ${androidVersionFor(latest.minSdk)} or newer',
                warn: !s.latestCompatible,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (!s.configured)
        const NoticePanel(
          title: 'Updates are not set up',
          body:
              "This copy of Velvet wasn't built with an official update source, so it can't check for updates. "
              'Everything else works normally.',
          tone: NoticeTone.warning,
        )
      else ...<Widget>[
        if (s.sessionBusy)
          const NoticePanel(
            title: 'Session in progress',
            body:
                'Updates are paused while a session is running. Stop the session first; '
                'Pineapples always works.',
            tone: NoticeTone.safety,
          ),
        if (s.errorCode != null)
          NoticePanel(
            title: s.errorCode == 'install-declined'
                ? 'Installation cancelled'
                : 'Update stopped',
            body: updateMessage(s.errorCode!),
            tone: NoticeTone.warning,
          ),
        if (s.phase == UpdatePhase.upToDate)
          const NoticePanel(
            title: 'Velvet is up to date',
            body: 'Internet access has been switched off again.',
          ),
        if (latest != null) ...<Widget>[
          const SectionHeader("What's new"),
          VelvetPanel(
            child: Text(
              latest.notes.isEmpty ? 'No release notes.' : latest.notes,
              style: style.text.body,
            ),
          ),
        ],
        if (s.phase == UpdatePhase.downloading ||
            s.phase == UpdatePhase.verifying ||
            s.phase == UpdatePhase.checking) ...<Widget>[
          const SizedBox(height: 14),
          _Progress(status: s),
        ],
        if (s.phase == UpdatePhase.installing)
          const NoticePanel(
            title: 'Waiting for Android',
            body:
                'Android will ask you to confirm the update. Your data stays on this phone and is kept. '
                'Velvet restarts offline afterwards.',
          ),
        const SizedBox(height: 16),
        ..._actions(context, updates, s, check, download, report),
      ],
      const SizedBox(height: 18),
      Text(
        'Updates come only from the official Velvet GitHub releases. Each one must carry a valid Velvet '
        "signature, match its checksum and be signed with Velvet's own signing key, or it is rejected.",
        style: style.text.caption,
        textAlign: TextAlign.center,
      ),
    ];
  }

  List<Widget> _actions(
    BuildContext context,
    UpdateController updates,
    UpdateStatus s,
    Future<void> Function() check,
    Future<void> Function() download,
    Future<void> Function(Future<String?>) report,
  ) {
    final List<Widget> out = <Widget>[];
    void add(Widget w) {
      if (out.isNotEmpty) out.add(const SizedBox(height: 10));
      out.add(w);
    }

    switch (s.phase) {
      case UpdatePhase.idle ||
          UpdatePhase.upToDate ||
          UpdatePhase.failed ||
          UpdatePhase.checking:
        add(
          VelvetButton(
            label: s.phase == UpdatePhase.checking
                ? 'Checking…'
                : 'Check for updates',
            icon: VelvetIcons.refresh,
            kind: VelvetButtonKind.primary,
            onPressed: s.phase == UpdatePhase.checking ? null : check,
          ),
        );
      case UpdatePhase.available:
        add(
          VelvetButton(
            label: 'Download update',
            icon: VelvetIcons.download,
            kind: VelvetButtonKind.primary,
            onPressed: s.latestCompatible && s.online && !s.sessionBusy
                ? download
                : null,
          ),
        );
      case UpdatePhase.ready:
        if (!s.canRequestInstalls) {
          add(
            const NoticePanel(
              title: 'One-time permission',
              body:
                  "Android needs you to allow Velvet to install updates. This opens Android's settings; "
                  'come back to Velvet afterwards.',
            ),
          );
          add(
            VelvetButton(
              label: 'Allow installing updates',
              kind: VelvetButtonKind.primary,
              onPressed: () =>
                  unawaited(updates.openInstallPermissionSettings()),
            ),
          );
        } else {
          add(
            VelvetButton(
              label: 'Install update',
              icon: VelvetIcons.check,
              kind: VelvetButtonKind.primary,
              onPressed: s.sessionBusy ? null : () => report(updates.install()),
            ),
          );
        }
      case UpdatePhase.downloading ||
          UpdatePhase.verifying ||
          UpdatePhase.installing:
        break;
    }
    if (s.phase != UpdatePhase.idle &&
        s.phase != UpdatePhase.upToDate &&
        s.phase != UpdatePhase.failed) {
      add(
        VelvetButton(
          label: 'Cancel',
          icon: VelvetIcons.close,
          onPressed: () => unawaited(updates.cancel()),
        ),
      );
    }
    if (s.online) {
      add(
        VelvetButton(
          label: 'Return to offline mode',
          icon: VelvetIcons.globe,
          kind: VelvetButtonKind.quiet,
          onPressed: () => unawaited(updates.goOffline()),
        ),
      );
    }
    return out;
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, this.warn = false});
  final String label;
  final String value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(child: Text(label, style: style.text.caption)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: style.text.bodyStrong.copyWith(
                color: warn ? VelvetColors.warning : null,
              ),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.status});
  final UpdateStatus status;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final ReleaseInfo? r = status.latest;
    final String label = switch (status.phase) {
      UpdatePhase.checking => 'Checking GitHub for official releases…',
      UpdatePhase.verifying => 'Verifying signature and checksum…',
      _ when r != null =>
        'Downloading ${formatBytes(status.downloadedBytes)} of ${formatBytes(r.sizeBytes)}',
      _ => 'Working…',
    };
    final double? value = status.progress;
    return Semantics(
      label: label,
      value: value == null ? null : '${(value * 100).round()}%',
      liveRegion: true,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(label, style: style.text.body, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 6,
              color: VelvetColors.crimsonBright,
              backgroundColor: VelvetColors.burgundy,
            ),
          ),
        ],
      ),
    );
  }
}
