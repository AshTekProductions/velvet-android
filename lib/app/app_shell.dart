import 'package:material_ui/material_ui.dart';

import '../engine/core_state.dart';
import '../engine/session_controller.dart';
import '../ui/components/gothic_nav_bar.dart';
import '../ui/layout/responsive.dart';
import '../ui/components/velvet_icon.dart';
import '../ui/screens/active_session_screen.dart';
import '../ui/screens/archive_screen.dart';
import '../ui/screens/home_screen.dart';
import '../ui/resonance/now_playing_screen.dart';
import '../ui/resonance/resonance_screen.dart';
import '../ui/resonance/resonance_widgets.dart';
import '../ui/screens/preferences_screen.dart';
import '../ui/screens/settings_screen.dart';
import '../ui/screens/stopped_screen.dart';
import '../ui/screens/whats_new_screen.dart';
import 'app_scope.dart';
import 'app_services.dart';
import 'changelog.dart';

/// Main navigation. While a session is active (or stopping) the active
/// session view replaces everything, so the stop control is always on
/// screen. After a session ends, the Stopped view is shown until dismissed.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  /// Body index of the selected tab (see [_bodies]).
  int _tab = 0;
  final GlobalKey _tabsKey = GlobalKey(debugLabel: 'tabs');

  static const int _resonanceTab = 4;

  /// Navigation order, as body indices. Resonance sits in the middle when
  /// shown; hiding it in Audio settings removes it from the bar.
  static List<int> _order(bool resonance) => resonance
      ? const <int>[0, 1, _resonanceTab, 2, 3]
      : const <int>[0, 1, 2, 3];

  static const List<NavDestination> _all = <NavDestination>[
    NavDestination('Home', VelvetIcons.home),
    NavDestination('Archive', VelvetIcons.archive),
    NavDestination('Preferences', VelvetIcons.sliders),
    NavDestination('Settings', VelvetIcons.gear),
    NavDestination('Resonance', VelvetIcons.music),
  ];

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final SessionController sessions = services.sessions;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        sessions,
        services.settings,
        services.resonance,
      ]),
      builder: (BuildContext context, _) {
        final SessionPhase phase = sessions.session.phase;
        if (phase == SessionPhase.active || phase == SessionPhase.stopping) {
          return const ActiveSessionScreen();
        }
        if (sessions.endedAwaitingAcknowledgement != null) {
          return const StoppedScreen();
        }
        // After the session checks, so it can never cover a stop control.
        final ChangelogEntry latest = changelog.first;
        if (services.settings.shouldShowChangelog(latest.versionCode)) {
          return WhatsNewScreen(
            entry: latest,
            onContinue: () =>
                services.settings.markChangelogSeen(latest.versionCode),
          );
        }
        // Same element in both orientations (GlobalKey), so rotating keeps
        // every tab's state: scroll positions, selections, open dialogs.
        final Widget tabs = IndexedStack(
          key: _tabsKey,
          index: _tab,
          children: <Widget>[
            for (int i = 0; i < _all.length; i++)
              // Hidden tabs keep state but run no animations.
              TickerMode(enabled: i == _tab, child: _tabBody(i)),
          ],
        );
        final bool landscape = isLandscape(context);
        final bool showResonance = services.resonance.enabled;
        final List<int> order = _order(showResonance);
        if (!order.contains(_tab)) _tab = 0;
        GothicNavBar nav() => GothicNavBar(
          destinations: <NavDestination>[for (final int i in order) _all[i]],
          selectedIndex: order.indexOf(_tab),
          onSelected: (int i) => setState(() => _tab = order[i]),
          vertical: landscape,
        );
        // Compact player while music is queued, except on the Resonance tab
        // (which shows the full card). Never shown during a session: the
        // active session screen replaces the shell entirely.
        final bool mini =
            showResonance &&
            services.resonance.hasQueue &&
            _tab != _resonanceTab;
        final Widget? miniPlayer = mini
            ? Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: MiniPlayer(
                  onOpen: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const NowPlayingScreen(),
                    ),
                  ),
                ),
              )
            : null;
        return PopScope(
          canPop: _tab == 0,
          onPopInvokedWithResult: (bool didPop, Object? _) {
            if (!didPop) setState(() => _tab = 0);
          },
          child: landscape
              ? Scaffold(
                  backgroundColor: Colors.transparent,
                  body: Row(
                    children: <Widget>[
                      // Rail on the leading edge, clear of cutouts and the
                      // system bars.
                      SafeArea(right: false, child: nav()),
                      Expanded(
                        // The rail already covers the left inset.
                        child: MediaQuery.removePadding(
                          context: context,
                          removeLeft: true,
                          child: Column(
                            children: <Widget>[
                              Expanded(child: tabs),
                              if (miniPlayer != null)
                                SafeArea(top: false, child: miniPlayer),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Scaffold(
                  backgroundColor: Colors.transparent,
                  body: tabs,
                  bottomNavigationBar: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[?miniPlayer, nav()],
                    ),
                  ),
                ),
        );
      },
    );
  }

  Widget _tabBody(int i) => switch (i) {
    0 => const HomeScreen(),
    1 => const ArchiveScreen(),
    2 => const PreferencesScreen(),
    3 => const SettingsScreen(),
    _ => const ResonanceScreen(),
  };
}
