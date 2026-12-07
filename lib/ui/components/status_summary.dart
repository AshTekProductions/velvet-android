import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../engine/core_state.dart';
import '../../engine/pattern_spec.dart';
import '../../engine/session_preferences.dart';
import '../../resonance/resonance_models.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'panels.dart';
import 'velvet_icon.dart';

/// One plain-language line per thing that matters before a session: which
/// device (and whether it is real), which profile, music, voice, and anything
/// that would stop a session from starting. Always icon + text, never colour
/// alone.
class StatusSummary extends StatelessWidget {
  const StatusSummary({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        services.sessions,
        services.profiles,
        services.resonance,
        services.echo,
      ]),
      builder: (BuildContext context, _) {
        final List<_Line> lines = <_Line>[
          _deviceLine(services.sessions.device),
          _Line(
            VelvetIcons.profile,
            'Profile: ${services.profiles.active.name}',
            VelvetColors.silver,
          ),
          _preferencesLine(),
          _musicLine(services.resonance.player),
          _echoLine(),
          if (services.sessions.restriction case final String r)
            _Line(VelvetIcons.warning, r, VelvetColors.warning),
        ];
        return VelvetPanel(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final _Line line in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Semantics(
                    container: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        VelvetIcon(line.icon, color: line.colour, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(line.text, style: style.text.caption),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  _Line _deviceLine(DeviceState d) {
    if (d.simulated) {
      return const _Line(
        VelvetIcons.info,
        'Simulated device: nothing physical is connected or controlled',
        VelvetColors.warning,
      );
    }
    return switch (d.linkState) {
      DeviceLinkState.ready => _Line(
        VelvetIcons.bluetooth,
        '${d.displayName} connected'
        '${d.batteryPercent == null ? '' : ' · battery ${d.batteryPercent}%'}'
        '${d.capabilities?.safetyValidated == true ? ' · stop checked on this model' : ' · not yet physically validated'}',
        VelvetColors.ok,
      ),
      DeviceLinkState.connecting || DeviceLinkState.identifying => const _Line(
        VelvetIcons.bluetooth,
        'Connecting to your device…',
        VelvetColors.warning,
      ),
      DeviceLinkState.unsupported => const _Line(
        VelvetIcons.warning,
        'The connected device is not one Velvet can control',
        VelvetColors.danger,
      ),
      DeviceLinkState.disconnected => const _Line(
        VelvetIcons.bluetooth,
        'No device connected',
        VelvetColors.muted,
      ),
    };
  }

  /// What the next session will use, in plain words.
  _Line _preferencesLine() {
    final SessionPreferences p = services.profiles.active.preferences;
    final DeviceState d = services.sessions.device;
    final int motors = d.capabilities?.channels.length ?? 0;
    String motorText = '';
    if (d.isReady && motors > 1) {
      final int on = p
          .channelsFor(d.modelCode, motors)
          .where((ChannelSetting s) => s.enabled)
          .length;
      motorText = ' · $on of $motors motors on';
    }
    return _Line(
      VelvetIcons.info,
      'Preferences: ${p.style.label} · ${p.waveform.detail.toLowerCase()} · '
      '${p.transition.label.toLowerCase()} changes · '
      'starts at ${p.startingIntensityPercent}% of your limit$motorText',
      VelvetColors.silver,
    );
  }

  _Line _musicLine(PlayerSnapshot p) {
    // Same name as the mini-player shows (falls back to the file name).
    final String? title = services.resonance.current?.name;
    if (title == null) {
      return const _Line(
        VelvetIcons.music,
        'No music playing',
        VelvetColors.muted,
      );
    }
    final bool silent = services.resonance.settings.muted;
    final String state = p.playing
        ? (silent ? 'Silent Resonance (playing silently)' : 'Playing')
        : (silent ? 'Paused · Silent Resonance on' : 'Paused');
    return _Line(
      VelvetIcons.music,
      'Music: $state · $title',
      VelvetColors.silver,
    );
  }

  _Line _echoLine() {
    final echo = services.echo;
    if (!echo.consented) {
      return const _Line(
        VelvetIcons.voice,
        'Voice (Echo): off',
        VelvetColors.muted,
      );
    }
    final String state = echo.playingName != null
        ? 'playing "${echo.playingName}"'
        : echo.settings.muted
        ? 'muted'
        : 'ready · volume ${echo.settings.masterPercent}%';
    return _Line(
      VelvetIcons.voice,
      'Voice (Echo): $state',
      VelvetColors.silver,
    );
  }
}

class _Line {
  const _Line(this.icon, this.text, this.colour);
  final VelvetIcons icon;
  final String text;
  final Color colour;
}
