import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../core/formatting.dart';
import '../../engine/core_state.dart';
import '../../engine/pattern_spec.dart';
import '../../engine/session_controller.dart';
import '../../profiles/profile.dart';
import '../../safety/safety_limits.dart';
import '../components/ornaments.dart';
import '../layout/responsive.dart';
import '../components/panels.dart';
import '../components/pineapples_button.dart';
import '../components/profile_widgets.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../echo/echo_widgets.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import '../resonance/resonance_widgets.dart';

/// Active session. Full view follows the mockup; the minimal view hides
/// graphics and pattern controls but never status, time, batteries,
/// connection, profile, warnings, check-ins or the stop control.
class ActiveSessionScreen extends StatefulWidget {
  const ActiveSessionScreen({super.key});

  @override
  State<ActiveSessionScreen> createState() => _ActiveSessionScreenState();
}

class _ActiveSessionScreenState extends State<ActiveSessionScreen> {
  bool? _minimalOverride;

  bool _isMinimal(Profile p) => _minimalOverride ?? p.minimalSessionView;

  void _toggleView(AppServices services) {
    final Profile p = services.profiles.active;
    final bool next = !_isMinimal(p);
    setState(() => _minimalOverride = next);
    // Remember the choice for this profile. Saving preferences never touches the session.
    services.profiles.save(p.copyWith(minimalSessionView: next));
  }

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final SessionController sessions = services.sessions;
    final VelvetStyle style = VelvetStyle.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) {
          showVelvetMessage(
            context,
            'The session continues in the background. Use Pineapples to stop.',
          );
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: GothicFrame(
            crest: false,
            child: ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                sessions,
                services.profiles,
                services.echo,
              ]),
              builder: (BuildContext context, _) {
                final SessionSnapshot s = sessions.session;
                final Profile profile = services.profiles.active;
                final bool minimal = _isMinimal(profile);
                final bool stopping = s.phase == SessionPhase.stopping;
                final Widget topBar = _TopBar(
                  stopping: stopping,
                  phoneBattery: sessions.state.phoneBatteryPercent,
                );
                final Widget pineapples = PineapplesButton(
                  onStop: sessions.emergencyStop,
                );
                if (isLandscape(context)) {
                  // Two columns. Pineapples is pinned (never inside a scroll
                  // view) with status, batteries and time directly above it.
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Expanded(
                          flex: 11,
                          child: SingleChildScrollView(
                            child: _details(
                              services,
                              sessions,
                              s,
                              profile,
                              minimal,
                              stopping,
                              style,
                              includeClock: false,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 9,
                          child: Column(
                            children: <Widget>[
                              Expanded(
                                child: SingleChildScrollView(
                                  child: Column(
                                    children: <Widget>[
                                      topBar,
                                      _SessionClock(sessions: sessions),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              pineapples,
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return Column(
                  children: <Widget>[
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                        child: Column(
                          children: <Widget>[
                            topBar,
                            const SizedBox(height: 6),
                            _details(
                              services,
                              sessions,
                              s,
                              profile,
                              minimal,
                              stopping,
                              style,
                              includeClock: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                      child: pineapples,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _details(
    AppServices services,
    SessionController sessions,
    SessionSnapshot s,
    Profile profile,
    bool minimal,
    bool stopping,
    VelvetStyle style, {
    required bool includeClock,
  }) => Column(
    children: <Widget>[
      Row(
        children: <Widget>[
          const Expanded(
            child: Align(alignment: Alignment.centerLeft, child: ProfileChip()),
          ),
          if (services.echo.consented && services.echo.recordings.isNotEmpty)
            VelvetIconButton(
              icon: VelvetIcons.voice,
              label: 'Play a voice recording',
              onPressed: () => showEchoPicker(context),
              bordered: true,
            ),
          const SizedBox(width: 6),
          VelvetIconButton(
            icon: minimal ? VelvetIcons.eye : VelvetIcons.eyeOff,
            label: minimal
                ? 'Show full session view'
                : 'Show minimal session view',
            onPressed: () => _toggleView(services),
            bordered: true,
          ),
        ],
      ),
      const SizedBox(height: 4),
      if (s.sessionName != null && !minimal)
        Text(s.sessionName!, style: style.text.title.copyWith(fontSize: 30)),
      if (includeClock) _SessionClock(sessions: sessions),
      _Warnings(sessions: sessions),
      if (s.spec?.source == PatternSource.music)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            sessions.device.simulated
                ? 'Following the music · simulated device only, nothing physical is controlled'
                : 'Following the music · music timing on this device is still being checked; Pineapples stops at once',
            style: style.text.caption,
            textAlign: TextAlign.center,
          ),
        ),
      const EchoNowPlaying(compact: true),
      if (sessions.pendingCheckIn != null) ...<Widget>[
        const SizedBox(height: 10),
        _CheckInCard(sessions: sessions),
      ],
      if (minimal)
        _MinimalDetails(sessions: sessions)
      else
        _FullDetails(sessions: sessions, enabled: !stopping),
      const _MusicStrip(),
    ],
  );
}

/// Compact music controls at the end of the scrollable details, never near
/// Pineapples. It controls music only: nothing here touches the session, and
/// it doesn't open other screens, so Pineapples always stays on screen.
class _MusicStrip extends StatelessWidget {
  const _MusicStrip();

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    return ListenableBuilder(
      listenable: services.resonance,
      builder: (BuildContext context, _) {
        if (!services.resonance.enabled || !services.resonance.hasQueue) {
          return const SizedBox.shrink();
        }
        return const Padding(
          padding: EdgeInsets.only(top: 16),
          child: MiniPlayer(onOpen: null),
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.stopping, required this.phoneBattery});
  final bool stopping;
  final int? phoneBattery;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Row(
      children: <Widget>[
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: stopping ? VelvetColors.warning : VelvetColors.ok,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: Semantics(
            liveRegion: true,
            child: Text(
              stopping ? 'Stopping…' : 'Session active',
              style: style.text.serifBody,
            ),
          ),
        ),
        const VelvetIcon(VelvetIcons.battery, size: 18),
        const SizedBox(width: 6),
        Flexible(
          flex: 2,
          child: Text(
            phoneBattery == null ? 'Phone —' : 'Phone $phoneBattery%',
            textAlign: TextAlign.right,
            style: style.text.serifBody.copyWith(fontSize: 16),
          ),
        ),
      ],
    );
  }
}

/// Elapsed and remaining time. Repaints once per second only while visible.
class _SessionClock extends StatefulWidget {
  const _SessionClock({required this.sessions});
  final SessionController sessions;

  @override
  State<_SessionClock> createState() => _SessionClockState();
}

class _SessionClockState extends State<_SessionClock>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  int _shownSecond = -1;

  @override
  void initState() {
    super.initState();
    // A Ticker (not a Timer) so nothing runs while the screen is off or the app is hidden.
    _ticker = createTicker((_) {
      final int second = widget.sessions.elapsedNow().inSeconds;
      if (second != _shownSecond) setState(() => _shownSecond = second);
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final Duration elapsed = widget.sessions.elapsedNow();
    final Duration remaining = widget.sessions.remainingNow();
    return Semantics(
      label:
          'Elapsed ${formatDurationShort(elapsed)}. ${formatDurationShort(remaining)} remaining.',
      excludeSemantics: true,
      child: Column(
        children: <Widget>[
          Text(formatClock(elapsed), style: style.text.numeral),
          Text(
            '${formatClock(remaining)} remaining',
            style: style.text.serifBody,
          ),
        ],
      ),
    );
  }
}

/// Safety-relevant warnings. Shown in both views.
class _Warnings extends StatelessWidget {
  const _Warnings({required this.sessions});
  final SessionController sessions;

  @override
  Widget build(BuildContext context) {
    final List<Widget> notes = <Widget>[];
    final int? phone = sessions.state.phoneBatteryPercent;
    final DeviceState device = sessions.device;
    if (phone != null && phone <= SafetyPolicy.lowBatteryPercent + 10) {
      notes.add(
        NoticePanel(
          title: 'Phone battery $phone%',
          body:
              'The session will end automatically at ${SafetyPolicy.lowBatteryPercent}%.',
          tone: NoticeTone.warning,
        ),
      );
    }
    if (!device.isReady) {
      notes.add(
        const NoticePanel(
          title: 'Device connection lost',
          body:
              'The session is ending. Please switch your device off manually.',
          tone: NoticeTone.warning,
        ),
      );
    }
    final int? deviceBattery = device.batteryPercent;
    if (deviceBattery != null && deviceBattery <= 15) {
      notes.add(
        NoticePanel(
          title: 'Device battery $deviceBattery%',
          body: 'Your device may switch off soon.',
          tone: NoticeTone.warning,
        ),
      );
    }
    if (notes.isEmpty) return const SizedBox.shrink();
    return Column(
      children: <Widget>[
        for (final Widget n in notes)
          Padding(padding: const EdgeInsets.only(top: 10), child: n),
      ],
    );
  }
}

class _CheckInCard extends StatelessWidget {
  const _CheckInCard({required this.sessions});
  final SessionController sessions;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final PendingCheckIn checkIn = sessions.pendingCheckIn!;
    return Semantics(
      liveRegion: true,
      container: true,
      child: VelvetPanel(
        highlighted: true,
        child: Column(
          children: <Widget>[
            Text('A gentle check-in 🖤', style: style.text.bodyStrong),
            const SizedBox(height: 6),
            Text(
              checkIn.message,
              style: style.text.serifBody,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            VelvetButton(
              label: "I'm okay",
              onPressed: () =>
                  unawaited(sessions.respondToCheckIn(CheckInResponse.okay)),
            ),
            const SizedBox(height: 8),
            VelvetButton(
              label: "I'd like a break",
              subtitle: 'Ends the session',
              onPressed: () => unawaited(
                sessions.respondToCheckIn(CheckInResponse.takeBreak),
              ),
            ),
            const SizedBox(height: 8),
            VelvetButton(
              label: "I don't feel right",
              subtitle: 'Uncomfortable or disoriented: ends the session',
              onPressed: () => unawaited(
                sessions.respondToCheckIn(CheckInResponse.uncomfortable),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MinimalDetails extends StatelessWidget {
  const _MinimalDetails({required this.sessions});
  final SessionController sessions;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final DeviceState device = sessions.device;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: VelvetPanel(
        child: Column(
          children: <Widget>[
            _InfoLine(
              icon: VelvetIcons.bluetooth,
              label: 'Connection',
              value: device.isReady
                  ? '${device.displayName} · connected'
                  : 'Not connected',
            ),
            _InfoLine(
              icon: VelvetIcons.battery,
              label: 'Device battery',
              value: device.batteryPercent == null
                  ? 'Not reported'
                  : '${device.batteryPercent}%',
            ),
            _InfoLine(
              icon: VelvetIcons.pulse,
              label: 'Intensity',
              value:
                  '${sessions.session.currentPercent}% of ${sessions.session.capPercent}% limit',
            ),
            const SizedBox(height: 6),
            Text(
              'Graphs and pattern controls are hidden.',
              style: style.text.caption,
            ),
          ],
        ),
      ),
    );
  }
}

class _FullDetails extends StatelessWidget {
  const _FullDetails({required this.sessions, required this.enabled});
  final SessionController sessions;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final SessionSnapshot s = sessions.session;
    final DeviceState device = sessions.device;
    return Column(
      children: <Widget>[
        const SizedBox(height: 8),
        const _Ribbon(),
        Row(
          children: <Widget>[
            Expanded(
              child: _Metric(
                label: 'INTENSITY',
                value: '${s.currentPercent}%',
                leading: VelvetIconButton(
                  icon: VelvetIcons.minus,
                  label: 'Lower intensity',
                  onPressed: enabled
                      ? () => unawaited(sessions.adjustTarget(-0.05))
                      : null,
                ),
                trailing: VelvetIconButton(
                  icon: VelvetIcons.plus,
                  label: 'Raise intensity (never above your limit)',
                  onPressed: enabled
                      ? () => unawaited(sessions.adjustTarget(0.05))
                      : null,
                ),
              ),
            ),
            Expanded(
              child: _Metric(label: 'YOUR LIMIT', value: '${s.capPercent}%'),
            ),
          ],
        ),
        if (s.channelPercents.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              key: const ValueKey<String>('channel-readout'),
              <String>[
                for (int i = 0; i < s.channelPercents.length; i++)
                  '${_channelLabel(device, i)} ${s.channelPercents[i]}%',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: style.text.caption,
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: VelvetButton(
                label: 'More Like That',
                icon: VelvetIcons.thumbUp,
                onPressed: enabled
                    ? () {
                        sessions.moreLikeThis();
                        showVelvetMessage(context, 'Noted for this profile.');
                      }
                    : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: VelvetButton(
                label: 'Never Again',
                icon: VelvetIcons.thumbDown,
                onPressed: enabled
                    ? () {
                        unawaited(sessions.neverAgain());
                        showVelvetMessage(
                          context,
                          'Changed. Velvet will avoid that.',
                        );
                      }
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        VelvetButton(
          label: 'Surprise Me',
          subtitle: 'Try something different',
          icon: VelvetIcons.shuffle,
          onPressed: enabled ? () => unawaited(sessions.surpriseMe()) : null,
        ),
        const SizedBox(height: 10),
        Text(
          device.isReady
              ? '${device.displayName} · connected${device.batteryPercent == null ? '' : ' · battery ${device.batteryPercent}%'}'
              : 'Device not connected',
          style: style.text.caption,
        ),
      ],
    );
  }
}

class _Ribbon extends StatelessWidget {
  const _Ribbon();

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: SizedBox(
      height: 96,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Ornament(Ornament.moon, width: 18, mirror: true),
          SizedBox(width: 14),
          Expanded(child: Ornament(Ornament.divider, height: 20)),
          SizedBox(width: 6),
          Ornament(Ornament.pentagram, width: 56),
          SizedBox(width: 6),
          Expanded(child: Ornament(Ornament.divider, height: 20)),
          SizedBox(width: 14),
          Ornament(Ornament.moon, width: 18),
        ],
      ),
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    this.leading,
    this.trailing,
  });
  final String label;
  final String value;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Column(
      children: <Widget>[
        Text(label, style: style.text.label),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            ?leading,
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: style.text.numeral.copyWith(fontSize: 40),
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({
    required this.icon,
    required this.label,
    required this.value,
  });
  final VelvetIcons icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: <Widget>[
            VelvetIcon(icon, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: style.text.body)),
            Flexible(
              child: Text(
                value,
                style: style.text.bodyStrong,
                textAlign: TextAlign.right,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _channelLabel(DeviceState device, int index) {
  final List<ActuatorChannelInfo> channels =
      device.capabilities?.channels ?? const <ActuatorChannelInfo>[];
  return index < channels.length ? channels[index].label : 'Motor ${index + 1}';
}
