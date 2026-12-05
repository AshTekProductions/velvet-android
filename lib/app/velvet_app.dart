import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_log.dart';
import '../services/core_bridge.dart';
import '../services/system_bridge.dart';
import '../storage/database_key_store.dart';
import '../storage/velvet_database.dart';
import '../ui/animations/velvet_background.dart';
import '../ui/screens/app_lock_screen.dart';
import '../ui/screens/data_unavailable_screen.dart';
import '../ui/screens/onboarding_screen.dart';
import '../ui/theme/velvet_theme.dart';
import 'app_scope.dart';
import 'app_services.dart';
import 'app_settings.dart';
import 'app_shell.dart';

/// Root widget. Owns the [AppServices] lifecycle, including rebuilding them
/// from scratch after Wipe All Data.
class VelvetApp extends StatefulWidget {
  const VelvetApp({
    super.key,
    required this.core,
    required this.system,
    required this.keyStore,
    this.servicesOverride,
  });

  final CoreBridge core;
  final SystemBridge system;
  final DatabaseKeyStore keyStore;

  /// Tests inject pre-built services.
  final AppServices? servicesOverride;

  @override
  State<VelvetApp> createState() => VelvetAppState();

  static VelvetAppState of(BuildContext context) =>
      context.findAncestorStateOfType<VelvetAppState>()!;
}

enum _Phase { loading, ready, unavailable }

class VelvetAppState extends State<VelvetApp> {
  _Phase _phase = _Phase.loading;
  AppServices? _services;
  String? _unavailableReason;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    setState(() => _phase = _Phase.loading);
    AppServices? created;
    try {
      final AppServices services =
          widget.servicesOverride ??
          await AppServices.create(
            core: widget.core,
            system: widget.system,
            keyStore: widget.keyStore,
          );
      created = services;
      await services.start();
      if (!mounted) return;
      setState(() {
        _services = services;
        _phase = _Phase.ready;
      });
    } on DatabaseUnavailableException catch (e) {
      logDiagnostic('app.open.unavailable', e);
      if (!mounted) return;
      setState(() {
        _unavailableReason = e.reason;
        _phase = _Phase.unavailable;
      });
    } on Object catch (e) {
      // Any other failure (for example a platform channel error) must not
      // leave the person on an endless spinner. Data is left untouched.
      logDiagnostic('app.open.failed', e);
      if (widget.servicesOverride == null && created != null) {
        try {
          await created.dispose();
        } on Object catch (e) {
          logDiagnostic('app.open.dispose', e);
        }
      }
      if (!mounted) return;
      setState(() {
        _unavailableReason = DataUnavailableScreen.startupFailed;
        _phase = _Phase.unavailable;
      });
    }
  }

  /// Wipe All Data, then return to first-run onboarding.
  Future<void> wipeAndRestart() async {
    final AppServices? services = _services;
    if (services == null) return;
    setState(() {
      _services = null;
      _phase = _Phase.loading;
    });
    await services.wipeAll();
    await _open();
  }

  Future<void> resetUnreadable() async {
    await AppServices.resetUnreadableData(
      system: widget.system,
      core: widget.core,
      keyStore: widget.keyStore,
    );
    await _open();
  }

  @override
  void dispose() {
    unawaited(_services?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppServices? services = _services;
    if (services == null) {
      return _themed(AppSettings.defaults, switch (_phase) {
        _Phase.unavailable => DataUnavailableScreen(
          reason: _unavailableReason ?? 'unknown',
          onRetry: _open,
          onReset: resetUnreadable,
          onEmergencyStop: () => unawaited(widget.core.emergencyStop()),
        ),
        _ => const _LoadingView(),
      });
    }
    return AppScope(
      services: services,
      child: ListenableBuilder(
        listenable: services.settings,
        builder: (BuildContext context, _) {
          final AppSettings settings = services.settings.app;
          return _themed(
            settings,
            AppLockGate(
              enabled: settings.appLockEnabled,
              child: settings.onboardingComplete
                  ? const AppShell()
                  : const OnboardingScreen(),
            ),
            energy: services.sessions.energy,
          );
        },
      ),
    );
  }

  Widget _themed(
    AppSettings settings,
    Widget home, {
    ValueListenable<double>? energy,
  }) {
    return MaterialApp(
      title: 'Velvet',
      debugShowCheckedModeBanner: false,
      theme: velvetTheme(
        highLegibility: settings.highLegibility,
        reduceMotion: settings.reduceMotion,
      ),
      builder: (BuildContext context, Widget? child) => VelvetBackground(
        effects: settings.ambientEffects,
        reduceMotion: settings.reduceMotion,
        energy: energy,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: Center(
      child: Semantics(
        label: 'Opening Velvet',
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    ),
  );
}
