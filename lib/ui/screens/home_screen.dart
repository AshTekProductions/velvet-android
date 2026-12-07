import 'dart:math' as math;
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../engine/core_state.dart';
import '../../engine/session_controller.dart';
import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/pineapples_button.dart';
import '../components/profile_widgets.dart';
import '../components/status_summary.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../echo/echo_screen.dart';
import '../echo/echo_widgets.dart';
import '../layout/responsive.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'pairing_screen.dart';
import 'session_launcher.dart';

/// Home: brand, device status, active profile and the session sigil.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final SessionController sessions = AppScope.of(context).sessions;
    final VelvetStyle style = VelvetStyle.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        // Portrait: the bottom navigation bar owns the bottom inset.
        // Landscape: the rail is at the side, so respect it here.
        bottom: isLandscape(context),
        child: GothicFrame(
          chains: true,
          child: ListenableBuilder(
            listenable: sessions,
            builder: (BuildContext context, _) {
              final DeviceState device = sessions.device;
              final List<Widget> header = <Widget>[
                Semantics(
                  header: true,
                  child: Text('Velvet', style: style.text.brand),
                ),
                const SizedBox(height: 10),
                _DeviceStatus(device: device),
                const SizedBox(height: 4),
                const ProfileChip(),
                // Only takes space while a voice plays, so it is never hidden.
                const EchoNowPlaying(compact: true),
                if (sessions.hasInterruptedNotice) ...<Widget>[
                  const SizedBox(height: 10),
                  NoticePanel(
                    title: 'A session was interrupted',
                    body:
                        'Android closed Velvet during a session. It has ended and will not restart. '
                        'Please check that your device is switched off.',
                    tone: NoticeTone.warning,
                    action: TextButton(
                      onPressed: sessions.dismissInterruptedNotice,
                      child: const Text('Dismiss'),
                    ),
                  ),
                ],
              ];
              // Below the sigil (progressive disclosure): the session stays the
              // focus, the summary and secondary actions are one scroll away.
              final List<Widget> details = <Widget>[
                if (device.isReady) ...<Widget>[
                  PineapplesButton(
                    onStop: sessions.emergencyStop,
                    compact: true,
                  ),
                  const SizedBox(height: 10),
                ],
                StatusSummary(services: AppScope.of(context)),
                const SizedBox(height: 10),
                _Shortcuts(
                  followMusic: device.followMusicAvailable,
                  simulated: device.simulated,
                ),
              ];
              final Widget? hint = device.isReady
                  ? null
                  : Text(
                      'Connect a compatible device to begin.',
                      style: style.text.caption,
                      textAlign: TextAlign.center,
                    );
              void begin() => unawaited(beginSession(context));
              // Content starts below the chain drape (anchors ~20 plus the
              // scaled sag, with margin) so the chains never cross it.
              final double chainClearance =
                  20 + 70 * ornamentScale(context) + 6;
              return LayoutBuilder(
                builder: (BuildContext context, BoxConstraints c) {
                  if (isLandscape(context)) {
                    // Dedicated landscape layout: details left, sigil right,
                    // sized to the height so nothing is clipped.
                    final double sigil = math
                        .min(
                          c.maxHeight - chainClearance - 12,
                          c.maxWidth * 0.46,
                        )
                        .clamp(160.0, 380.0);
                    return Padding(
                      padding: EdgeInsets.fromLTRB(20, chainClearance, 20, 12),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Center(
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    ...header,
                                    if (hint != null) ...<Widget>[
                                      const SizedBox(height: 14),
                                      hint,
                                    ],
                                    const SizedBox(height: 14),
                                    ...details,
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Center(
                            child: _SessionSigil(
                              ready: device.isReady,
                              size: sigil,
                              onTap: begin,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: c.maxHeight),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 96, 20, 16),
                        child: Column(
                          children: <Widget>[
                            ...header,
                            const SizedBox(height: 18),
                            _SessionSigil(
                              ready: device.isReady,
                              // Unchanged portrait sizing from the approved design.
                              size: (MediaQuery.sizeOf(context).width - 48)
                                  .clamp(220.0, 380.0),
                              onTap: begin,
                            ),
                            const SizedBox(height: 12),
                            ?hint,
                            const SizedBox(height: 16),
                            ...details,
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DeviceStatus extends StatelessWidget {
  const _DeviceStatus({required this.device});
  final DeviceState device;

  @override
  Widget build(BuildContext context) {
    final (String text, Color colour) = switch (device.linkState) {
      DeviceLinkState.ready => (
        '${device.displayName} · Connected${device.batteryPercent == null ? '' : ' · ${device.batteryPercent}%'}',
        VelvetColors.ok,
      ),
      DeviceLinkState.connecting ||
      DeviceLinkState.identifying => ('Connecting…', VelvetColors.warning),
      DeviceLinkState.unsupported => (
        'Device not supported',
        VelvetColors.danger,
      ),
      DeviceLinkState.disconnected => (
        'No device connected',
        VelvetColors.muted,
      ),
    };
    return Semantics(
      button: true,
      label: 'Device status: $text. Open device connection',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(40),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const PairingScreen())),
        child: StatusPill(
          text: text,
          colour: colour,
          icon: device.isReady ? VelvetIcons.battery : VelvetIcons.bluetooth,
        ),
      ),
    );
  }
}

/// The ornate ring from the mockup with "Spank Me / BEGIN SESSION".
class _SessionSigil extends StatelessWidget {
  const _SessionSigil({
    required this.ready,
    required this.size,
    required this.onTap,
  });

  final bool ready;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Semantics(
      button: true,
      label: ready ? 'Begin session' : 'Connect a device to begin',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              Container(
                width: size * 0.78,
                height: size * 0.78,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: <Color>[
                      VelvetColors.crimson.withValues(
                        alpha: ready ? 0.55 : 0.25,
                      ),
                      const Color(0x00000000),
                    ],
                  ),
                ),
              ),
              RepaintBoundary(child: Ornament(Ornament.sigilRing, width: size)),
              Positioned(
                top: size * 0.17,
                child: ColorFiltered(
                  colorFilter: const ColorFilter.mode(
                    VelvetColors.crimsonBright,
                    BlendMode.srcIn,
                  ),
                  child: Ornament(Ornament.pentagram, width: size * 0.24),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(top: size * 0.12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Spank Me',
                        style: style.text.brand.copyWith(fontSize: size * 0.15),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      ready ? 'BEGIN SESSION' : 'CONNECT DEVICE',
                      style: style.text.label.copyWith(
                        fontSize: 14,
                        letterSpacing: 3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Secondary actions, kept small so the session sigil stays the focus.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.followMusic, required this.simulated});

  /// Offer the music-following session (simulated device, or a model whose
  /// stop has been physically validated).
  final bool followMusic;
  final bool simulated;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        VelvetButton(
          label: 'Echo voice',
          icon: VelvetIcons.voice,
          kind: VelvetButtonKind.quiet,
          expand: false,
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const EchoScreen())),
        ),
        if (followMusic)
          VelvetButton(
            label: simulated
                ? 'Follow music (simulated)'
                : 'Follow music (beta)',
            icon: VelvetIcons.music,
            kind: VelvetButtonKind.quiet,
            expand: false,
            semanticLabel: simulated
                ? 'Begin a simulated session that follows the music. Nothing physical is controlled.'
                : 'Begin a session that follows the music playing in Resonance.',
            onPressed: () =>
                unawaited(beginSession(context, followMusic: true)),
          ),
      ],
    );
  }
}
