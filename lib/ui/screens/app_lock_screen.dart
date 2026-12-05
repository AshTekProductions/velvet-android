import 'dart:async';

import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/app_log.dart';
import '../../engine/session_controller.dart';
import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/pineapples_button.dart';
import '../components/velvet_button.dart';
import '../layout/responsive.dart';

/// Optional biometric / device-credential lock. Locks on launch and after
/// 30 s in the background. While a session runs, Pineapples stays usable on
/// the lock screen: stopping never requires authentication.
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  static const Duration _relockAfter = Duration(seconds: 30);
  final LocalAuthentication _auth = LocalAuthentication();
  late bool _locked = widget.enabled;
  DateTime? _backgroundedAt;
  bool _authenticating = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_unlock()));
    }
  }

  @override
  void didUpdateWidget(AppLockGate old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _locked = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.enabled) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgroundedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final DateTime? since = _backgroundedAt;
      _backgroundedAt = null;
      if (since != null &&
          DateTime.now().difference(since) >= _relockAfter &&
          !_locked) {
        setState(() => _locked = true);
        unawaited(_unlock());
      }
    }
  }

  Future<void> _unlock() async {
    if (_authenticating) return;
    setState(() {
      _authenticating = true;
      _message = null;
    });
    try {
      final bool ok = await _auth.authenticate(
        localizedReason: 'Unlock Velvet',
        persistAcrossBackgrounding: true,
      );
      if (mounted && ok) setState(() => _locked = false);
    } on PlatformException catch (e) {
      logDiagnostic('lock.authenticate', e);
      if (mounted) {
        setState(
          () => _message = 'Unlock is unavailable right now. Check that a screen lock is set up on this phone.',
        );
      }
    } on LocalAuthException catch (e) {
      logDiagnostic('lock.authenticate', e);
      if (mounted) setState(() => _message = 'Unlock was not completed.');
    } finally {
      if (mounted) setState(() => _authenticating = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_locked) return widget.child;
    final SessionController sessions = AppScope.of(context).sessions;
    final List<Widget> unlock = <Widget>[
      const ScreenTitle('Velvet', subtitle: 'Locked', brand: true),
      const SizedBox(height: 28),
      VelvetButton(
        label: 'Unlock',
        kind: VelvetButtonKind.primary,
        onPressed: _authenticating ? null : _unlock,
      ),
      if (_message != null) ...<Widget>[
        const SizedBox(height: 16),
        NoticePanel(
          title: 'Not unlocked',
          body: _message!,
          tone: NoticeTone.warning,
        ),
      ],
    ];
    final Widget stop = _sessionStop(sessions);
    if (isLandscape(context)) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: GothicFrame(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                28,
                titleTopForCrest(context),
                28,
                16,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: unlock,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(child: Center(child: stop)),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: GothicFrame(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 90, 28, 28),
            child: Column(children: <Widget>[...unlock, const Spacer(), stop]),
          ),
        ),
      ),
    );
  }

  /// Stopping never requires unlocking.
  Widget _sessionStop(SessionController sessions) => ListenableBuilder(
    listenable: sessions,
    builder: (BuildContext context, _) => sessions.session.isActive
        ? Column(
            children: <Widget>[
              Text(
                'A session is running. You can stop it without unlocking.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              PineapplesButton(onStop: sessions.emergencyStop),
            ],
          )
        : const SizedBox.shrink(),
  );
}
