import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../echo/echo_controller.dart';
import '../../echo/echo_models.dart';
import '../components/panels.dart';
import '../components/pineapples_button.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// Shows Echo notices (refusals, disconnects) as messages, once each.
class EchoNotices extends StatefulWidget {
  const EchoNotices({super.key, required this.child});
  final Widget child;

  @override
  State<EchoNotices> createState() => _EchoNoticesState();
}

class _EchoNoticesState extends State<EchoNotices> {
  EchoController? _echo;
  int _shown = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final EchoController e = AppScope.of(context).echo;
    if (!identical(e, _echo)) {
      _echo?.removeListener(_onChange);
      _echo = e..addListener(_onChange);
      _shown = e.notice?.seq ?? 0;
    }
  }

  void _onChange() {
    final EchoNotice? n = _echo?.notice;
    if (n == null || n.seq == _shown || !mounted) return;
    _shown = n.seq;
    showVelvetMessage(context, n.text);
  }

  @override
  void dispose() {
    _echo?.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// What the voice is doing right now, with a stop button. Shown wherever a
/// voice can be playing (Echo, the active session), so playback is never
/// hidden. Renders nothing when no voice plays.
class EchoNowPlaying extends StatelessWidget {
  const EchoNowPlaying({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final EchoController echo = AppScope.of(context).echo;
    return ListenableBuilder(
      listenable: echo,
      builder: (BuildContext context, _) {
        final String? name = echo.playingName;
        if (name == null) return const SizedBox.shrink();
        final VelvetStyle style = VelvetStyle.of(context);
        final int queued = echo.playback.queued.length;
        return Padding(
          padding: EdgeInsets.symmetric(vertical: compact ? 4 : 8),
          child: VelvetPanel(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: <Widget>[
                const VelvetIcon(
                  VelvetIcons.voice,
                  color: VelvetColors.silverBright,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      '${echo.playback.preview ? 'Previewing' : 'Voice playing'}: $name'
                      '${queued > 0 ? ' · $queued queued' : ''}',
                      style: style.text.caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                VelvetIconButton(
                  icon: VelvetIcons.close,
                  label: 'Stop voice',
                  bordered: true,
                  onPressed: echo.stop,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A labelled 0–100% loudness slider with 1% steps (fine control at low
/// volume) and the resulting decibels for clarity.
class EchoLevelSlider extends StatelessWidget {
  const EchoLevelSlider({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.help,
  });

  final String label;
  final int value;
  final int min;
  final String? help;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final String db = EchoMixer.describeDb(EchoMixer.percentToDb(value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: <Widget>[
            Text(label, style: style.text.body),
            Text('$value% · $db', style: style.text.caption),
          ],
        ),
        Row(
          children: <Widget>[
            VelvetIconButton(
              icon: VelvetIcons.minus,
              label: 'Lower $label by 1%',
              onPressed: onChanged == null || value <= min
                  ? null
                  : () => onChanged!(value - 1),
            ),
            Expanded(
              child: Slider(
                value: value.toDouble(),
                min: min.toDouble(),
                max: 100,
                divisions: 100 - min,
                label: '$value%',
                semanticFormatterCallback: (double v) =>
                    '$label ${v.round()} percent',
                onChanged: onChanged == null
                    ? null
                    : (double v) => onChanged!(v.round()),
              ),
            ),
            VelvetIconButton(
              icon: VelvetIcons.plus,
              label: 'Raise $label by 1%',
              onPressed: onChanged == null || value >= 100
                  ? null
                  : () => onChanged!(value + 1),
            ),
          ],
        ),
        if (help != null) Text(help!, style: style.text.caption),
      ],
    );
  }
}

/// Echo's consent explanation and choice, for one profile.
class EchoConsentPanel extends StatelessWidget {
  const EchoConsentPanel({
    super.key,
    required this.profileName,
    this.readOnly = false,
  });

  final String profileName;

  /// Shown again from Echo settings: the explanation without the button.
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final EchoController echo = AppScope.of(context).echo;
    final VelvetStyle style = VelvetStyle.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Echo plays voice recordings you choose, such as your own or a partner\'s, '
          'at a volume you control. Before turning it on for $profileName, here is exactly what it does and doesn\'t do.',
          style: style.text.body,
        ),
        const SizedBox(height: 12),
        const NoticePanel(
          title: 'What Echo does',
          body:
              '• Plays a recording only when you press play, and shows what is playing with a stop button.\n'
              '• Keeps copies of the recordings you import privately on this phone, for this profile only.\n'
              '• Starts previews at 10% volume and never raises the volume by itself.\n'
              '• Stops at once when you press Pineapples, switch profile, or your headphones disconnect.',
        ),
        const SizedBox(height: 8),
        const NoticePanel(
          title: 'What Echo never does',
          body:
              '• Never records: Velvet has no microphone access.\n'
              '• Never plays on its own, on a schedule, or in response to a session or music.\n'
              '• Never hides sounds below hearing or uses any hidden or conditioning technique.\n'
              '• Never uploads or shares recordings. Encrypted backups include them only if you export one.',
        ),
        const SizedBox(height: 8),
        const NoticePanel(
          title: 'Worth knowing',
          tone: NoticeTone.warning,
          body:
              'Hearing a voice often during intimate moments can build an association '
              'with that voice. Associations like this can last after you turn Echo off, '
              'delete recordings or uninstall Velvet. Use Echo only if you are comfortable with that.',
        ),
        const SizedBox(height: 8),
        Text(
          'Only import recordings you have the right to use, and of people who agreed to them being used this way. '
          'You can turn Echo off again at any time in Echo › Voice settings.',
          style: style.text.caption,
        ),
        if (!readOnly) ...<Widget>[
          const SizedBox(height: 16),
          VelvetButton(
            label: 'I understand, turn on Echo',
            kind: VelvetButtonKind.primary,
            icon: VelvetIcons.voice,
            onPressed: echo.giveConsent,
          ),
        ],
      ],
    );
  }
}

String formatClipLength(int ms) {
  final int s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// A quick list of this profile's recordings (for the session screen). Each
/// plays only when tapped; nothing is queued automatically.
Future<void> showEchoPicker(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: VelvetColors.backgroundDeep,
  builder: (BuildContext context) {
    final AppServices services = AppScope.of(context);
    final EchoController echo = services.echo;
    final VelvetStyle style = VelvetStyle.of(context);
    // Playing a clip closes the sheet, so Pineapples is back in view at once.
    void play(EchoRecording r) {
      unawaited(echo.play(r));
      Navigator.of(context).pop();
    }

    return SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[echo, services.sessions]),
        builder: (BuildContext context, _) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          children: <Widget>[
            // The sheet covers the session screen's Pineapples, so it carries
            // its own while a session runs.
            if (services.sessions.session.isActive) ...<Widget>[
              PineapplesButton(
                onStop: () {
                  services.sessions.emergencyStop();
                  Navigator.of(context).maybePop();
                },
                compact: true,
              ),
              const SizedBox(height: 10),
            ],
            Text('Voice', style: style.text.heading),
            const EchoNowPlaying(compact: true),
            for (final EchoRecording r in echo.recordings)
              SettingsRow(
                icon: VelvetIcons.voice,
                title: r.name,
                description: formatClipLength(r.playedMs),
                onTap: () => play(r),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    VelvetIconButton(
                      icon: VelvetIcons.play,
                      label: 'Play ${r.name}',
                      onPressed: () => play(r),
                    ),
                    if (echo.playback.playing)
                      VelvetIconButton(
                        icon: VelvetIcons.queue,
                        label: 'Play ${r.name} next',
                        onPressed: () => echo.enqueue(r),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  },
);
