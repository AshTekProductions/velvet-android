import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import 'music_library_screen.dart';

/// The Resonance tab: the music library, like any music player. What is
/// playing is in the mini-player above the navigation bar, which opens Now
/// Playing. Music here is independent of device sessions.
class ResonanceScreen extends StatefulWidget {
  const ResonanceScreen({super.key});

  @override
  State<ResonanceScreen> createState() => _ResonanceScreenState();
}

class _ResonanceScreenState extends State<ResonanceScreen> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once per launch (the controller remembers), when the tab is first shown.
    if (TickerMode.valuesOf(context).enabled) {
      unawaited(AppScope.read(context).resonance.refreshAvailability());
    }
  }

  @override
  Widget build(BuildContext context) =>
      const MusicLibraryScreen(embedded: true);
}
