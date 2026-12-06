import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../backup/backup_format.dart';
import '../../backup/backup_service.dart';
import '../../core/formatting.dart';
import '../../profiles/profile.dart';
import '../../services/system_bridge.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

const int _minPassword = 8;

String? _validatePassword(String v) =>
    v.length < _minPassword ? 'Use at least $_minPassword characters.' : null;

/// Export and import of encrypted, portable backups via the Storage Access
/// Framework. No broad file access is requested.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _settings = true;
  bool _safety = true;
  bool _history = true;
  bool _learning = true;
  bool _echo = true;
  Set<int>? _profiles;
  bool _busy = false;

  Future<void> _export(AppServices services) async {
    final String? password = await promptText(
      context,
      title: 'Backup password',
      label: 'Password',
      obscure: true,
      confirmLabel: 'Continue',
      validate: _validatePassword,
    );
    if (password == null || !mounted) return;
    final String? again = await promptText(
      context,
      title: 'Confirm password',
      label: 'Password again',
      obscure: true,
      confirmLabel: 'Encrypt and save',
      validate: (String v) => v == password ? null : 'Passwords do not match.',
    );
    if (again == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bool saved = await services.backup.export(
        BackupSelection(
          settings: _settings,
          safetyLimits: _safety,
          sessionHistory: _history,
          learning: _learning,
          echo: _echo,
          profileIds:
              _profiles ??
              services.profiles.profiles.map((Profile p) => p.id).toSet(),
        ),
        password,
        appVersion: services.appInfo.versionName,
      );
      if (mounted) {
        showVelvetMessage(
          context,
          saved ? 'Backup saved.' : 'Backup cancelled.',
        );
      }
    } on BackupCryptoException {
      if (mounted) {
        showVelvetMessage(context, 'The backup could not be encrypted.');
      }
    } on BackupFormatException catch (e) {
      if (mounted) showVelvetMessage(context, e.message);
    } on DocumentException {
      if (mounted) showVelvetMessage(context, 'The file could not be written.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(AppServices services) async {
    final String? password = await promptText(
      context,
      title: 'Backup password',
      label: 'Password',
      obscure: true,
      confirmLabel: 'Choose file',
      validate: _validatePassword,
    );
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    BackupContents? contents;
    try {
      contents = await services.backup.open(password);
    } on BackupCryptoException catch (e) {
      if (mounted) {
        showVelvetMessage(context, switch (e.failure) {
          BackupCryptoFailure.wrongPasswordOrCorrupt =>
            'Wrong password, or the file is damaged.',
          BackupCryptoFailure.unsupportedVersion =>
            'This backup was made by a newer Velvet.',
          BackupCryptoFailure.tooLarge =>
            'That file is too large to be a Velvet backup.',
          _ => 'That file is not a Velvet backup.',
        });
      }
    } on BackupFormatException {
      if (mounted) {
        showVelvetMessage(
          context,
          'The backup contents are invalid. Nothing was changed.',
        );
      }
    } on DocumentException catch (e) {
      if (mounted) {
        showVelvetMessage(
          context,
          e.code == 'TOO_LARGE'
              ? 'That file is too large.'
              : 'The file could not be read.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (contents == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _RestoreReview(contents: contents!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    final List<Profile> profiles = services.profiles.profiles;
    final Set<int> chosen = _profiles ??= profiles
        .map((Profile p) => p.id)
        .toSet();
    return VelvetPage(
      title: 'Backup',
      subtitle: 'Encrypted, portable, yours.',
      showBack: true,
      children: <Widget>[
        const SectionHeader('Include'),
        CheckboxListTile(
          value: _settings,
          onChanged: (bool? v) => setState(() => _settings = v!),
          title: Text(
            'Settings, check-ins & appearance',
            style: style.text.body,
          ),
        ),
        CheckboxListTile(
          value: _safety,
          onChanged: (bool? v) => setState(() => _safety = v!),
          title: Text('Safety limits', style: style.text.body),
        ),
        CheckboxListTile(
          value: _history,
          onChanged: (bool? v) => setState(() => _history = v!),
          title: Text('Session history', style: style.text.body),
        ),
        CheckboxListTile(
          value: _learning,
          onChanged: (bool? v) => setState(() => _learning = v!),
          title: Text(
            'Learning data (for included profiles)',
            style: style.text.body,
          ),
        ),
        CheckboxListTile(
          value: _echo,
          onChanged: (bool? v) => setState(() => _echo = v!),
          title: Text(
            'Echo voice settings and recordings (for included profiles)',
            style: style.text.body,
          ),
          subtitle: Text(
            'Recordings are included while their audio totals up to 8 MB; the rest are listed but not restored.',
            style: style.text.caption,
          ),
        ),
        const SectionHeader('Profiles'),
        for (final Profile p in profiles)
          CheckboxListTile(
            value: chosen.contains(p.id),
            onChanged: (bool? v) =>
                setState(() => v! ? chosen.add(p.id) : chosen.remove(p.id)),
            title: Text(p.name, style: style.text.body),
            subtitle: Text(
              'Preferences, stricter limits, view options',
              style: style.text.caption,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            "Your Resonance music library isn't included: it points to files on this phone, which another "
            "phone couldn't open. After restoring, add your music folders again.",
            style: style.text.caption,
          ),
        ),
        const SizedBox(height: 12),
        VelvetButton(
          label: 'Export Backup',
          icon: VelvetIcons.download,
          kind: VelvetButtonKind.primary,
          onPressed: _busy ? null : () => _export(services),
        ),
        const SizedBox(height: 8),
        VelvetButton(
          label: 'Import Backup',
          icon: VelvetIcons.upload,
          onPressed: _busy ? null : () => _import(services),
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
        const SizedBox(height: 14),
        const NoticePanel(
          title: 'About backups',
          body:
              'Backups are encrypted with AES-256-GCM using a key derived from your password (PBKDF2, 600,000 rounds). '
              'Velvet cannot recover a forgotten password. Files are saved only where you choose and work on another phone. '
              'Restoring never loosens your safety limits and never starts a device.',
        ),
      ],
    );
  }
}

class _RestoreReview extends StatefulWidget {
  const _RestoreReview({required this.contents});
  final BackupContents contents;

  @override
  State<_RestoreReview> createState() => _RestoreReviewState();
}

class _RestoreReviewState extends State<_RestoreReview> {
  late bool _settings = widget.contents.appSettings != null;
  late bool _safety = widget.contents.safety != null;
  late bool _history = widget.contents.sessions.isNotEmpty;
  late bool _learning = widget.contents.hasLearning;
  late bool _echo = widget.contents.profiles.any(
    (BackupProfile p) => p.echo != null,
  );
  late final Set<String> _profiles = widget.contents.profiles
      .map((BackupProfile p) => p.profile.name)
      .toSet();

  void _restore(AppServices services) {
    try {
      final RestoreReport report = services.backup.restore(
        widget.contents,
        settings: _settings,
        safetyLimits: _safety,
        sessionHistory: _history,
        learning: _learning,
        profileNames: _profiles,
        echo: _echo,
      );
      services.settings.reload();
      services.profiles.reload();
      services.echo.reload();
      services.sessions.notifyArchiveChanged();
      showVelvetMessage(
        context,
        'Restored ${report.profilesRestored} profiles and ${report.sessionsRestored} sessions.'
        '${report.safetyLimitsKeptStricter ? ' Your stricter safety limits were kept.' : ''}'
        '${report.echoRecordingsRestored + report.echoRecordingsSkipped == 0 ? '' : ' Echo: ${report.echoRecordingsRestored} recordings restored${report.echoRecordingsSkipped == 0 ? '' : ', ${report.echoRecordingsSkipped} not included or already present'}.'}',
      );
      Navigator.of(context).pop();
    } on Exception {
      showVelvetMessage(context, 'Restore failed. Nothing was changed.');
    } on StateError {
      // e.g. the profile limit would be exceeded; the transaction was rolled back.
      showVelvetMessage(
        context,
        'Restore failed: too many profiles. Nothing was changed.',
      );
    } on ArgumentError {
      showVelvetMessage(
        context,
        'Restore failed: invalid values. Nothing was changed.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    final BackupContents c = widget.contents;
    return VelvetPage(
      title: 'Restore',
      subtitle: 'Backup from ${formatDateTime(c.createdAt)}',
      showBack: true,
      children: <Widget>[
        if (c.appSettings != null)
          CheckboxListTile(
            value: _settings,
            onChanged: (bool? v) => setState(() => _settings = v!),
            title: Text('Settings', style: style.text.body),
          ),
        if (c.safety != null)
          CheckboxListTile(
            value: _safety,
            onChanged: (bool? v) => setState(() => _safety = v!),
            title: Text(
              'Safety limits (stricter values are always kept)',
              style: style.text.body,
            ),
          ),
        if (c.sessions.isNotEmpty)
          CheckboxListTile(
            value: _history,
            onChanged: (bool? v) => setState(() => _history = v!),
            title: Text(
              '${c.sessions.length} sessions',
              style: style.text.body,
            ),
          ),
        if (c.hasLearning)
          CheckboxListTile(
            value: _learning,
            onChanged: (bool? v) => setState(() => _learning = v!),
            title: Text('Learning data', style: style.text.body),
          ),
        if (c.profiles.any((BackupProfile p) => p.echo != null))
          CheckboxListTile(
            value: _echo,
            onChanged: (bool? v) => setState(() => _echo = v!),
            title: Text(
              'Echo voice settings and recordings',
              style: style.text.body,
            ),
          ),
        for (final BackupProfile p in c.profiles)
          CheckboxListTile(
            value: _profiles.contains(p.profile.name),
            onChanged: (bool? v) => setState(
              () => v!
                  ? _profiles.add(p.profile.name)
                  : _profiles.remove(p.profile.name),
            ),
            title: Text('Profile: ${p.profile.name}', style: style.text.body),
            subtitle: Text(
              'Replaces a profile with the same name',
              style: style.text.caption,
            ),
          ),
        const SizedBox(height: 12),
        VelvetButton(
          label: 'Restore selected',
          kind: VelvetButtonKind.primary,
          onPressed: () => _restore(services),
        ),
      ],
    );
  }
}
