import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/core/json_read.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/engine/session_controller.dart';
import 'package:velvet/engine/session_preferences.dart';
import 'package:velvet/learning/preference_learner.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/ui/screens/active_session_screen.dart';
import 'package:velvet/ui/screens/diagnostics_screen.dart';
import 'package:velvet/ui/screens/preferences_screen.dart';
import 'package:velvet/ui/screens/session_launcher.dart';
import 'package:velvet/ui/screens/settings_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

const DeviceState edgeDevice = DeviceState(
  linkState: DeviceLinkState.ready,
  address: 'AA:BB:CC:DD:EE:01',
  modelCode: 'P',
  modelName: 'Lovense Edge',
  batteryPercent: 70,
  capabilities: DeviceCapabilities(
    maxIntensityStep: 20,
    reportsBattery: true,
    acknowledgesCommands: true,
    verifiedDeviceSideTimeout: false,
    safetyValidated: false,
    vibrationMotors: 2,
    channels: <ActuatorChannelInfo>[
      ActuatorChannelInfo(label: 'Motor 1', maxStep: 20),
      ActuatorChannelInfo(label: 'Motor 2', maxStep: 20),
    ],
  ),
);

CoreState _idleWith(DeviceState device) => CoreState(
  session: SessionSnapshot.idle,
  device: device,
  phoneBatteryPercent: 80,
);

Future<(AppServices, FakeCoreBridge)> _setup({DeviceState? device}) async {
  final FakeCoreBridge core = FakeCoreBridge();
  if (device != null) core.state = _idleWith(device);
  final AppServices s = buildServices(core: core);
  await s.sessions.attach();
  return (s, core);
}

Future<void> _pump(WidgetTester tester, AppServices s, Widget screen) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      services: s,
      child: MaterialApp(
        theme: velvetTheme(highLegibility: false, reduceMotion: true),
        home: screen,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void _setChannels(AppServices s, List<ChannelSetting> settings) {
  final Profile p = s.profiles.active;
  SessionPreferences prefs = p.preferences;
  for (int i = 0; i < settings.length; i++) {
    prefs = prefs.withChannelSetting('P', settings.length, i, settings[i]);
  }
  s.profiles.save(p.copyWith(preferences: prefs));
}

void main() {
  group('preferences storage', () {
    test('transition and per-motor settings round-trip', () {
      final SessionPreferences p = SessionPreferences.defaults
          .copyWith(transition: TransitionStyle.flowing)
          .withChannelSetting(
            'P',
            2,
            1,
            const ChannelSetting(enabled: false, limitPercent: 40),
          );
      final SessionPreferences back = SessionPreferences.fromJson(
        asJsonMap(p.toJson(), 'p'),
      );
      expect(back, p);
      expect(back.transition, TransitionStyle.flowing);
      expect(back.channelsFor('P', 2), <ChannelSetting>[
        ChannelSetting.full,
        const ChannelSetting(enabled: false, limitPercent: 40),
      ]);
    });

    test('preferences saved by older versions read as the defaults', () {
      final SessionPreferences p = SessionPreferences.fromJson(
        <String, Object?>{
          'style': 'medium',
          'waveform': 'steady',
          'flow': 'rising',
          'mode': 'adaptive',
          'startingIntensityPercent': 50,
        },
      );
      expect(p.transition, TransitionStyle.smooth);
      expect(p.channelSettings, isEmpty);
      expect(p.channelsFor('P', 2), <ChannelSetting>[
        ChannelSetting.full,
        ChannelSetting.full,
      ]);
    });

    test('out of range motor limits are rejected', () {
      expect(
        () => SessionPreferences.fromJson(<String, Object?>{
          'style': 'medium',
          'waveform': 'steady',
          'flow': 'rising',
          'mode': 'adaptive',
          'startingIntensityPercent': 50,
          'channels': <String, Object?>{
            'P': <Object?>[
              <String, Object?>{'enabled': true, 'limitPercent': 150},
            ],
          },
        }),
        throwsFormatException,
      );
    });
  });

  group('wire format', () {
    test(
      'channel capabilities and percents parse, and older payloads still do',
      () {
        final CoreState s = CoreState.fromWire(<String, Object?>{
          'session': <String, Object?>{
            'phase': 'ACTIVE',
            'elapsedMs': 1000,
            'effectiveLimitMs': 60000,
            'currentPercent': 40,
            'capPercent': 60,
            'breakReminderCount': 0,
            'channelPercents': <Object?>[40, 25],
          },
          'device': <String, Object?>{
            'linkState': 'READY',
            'capabilities': <String, Object?>{
              'maxIntensityStep': 20,
              'reportsBattery': true,
              'acknowledgesCommands': true,
              'verifiedDeviceSideTimeout': false,
              'safetyValidated': false,
              'vibrationMotors': 2,
              'channels': <Object?>[
                <String, Object?>{'label': 'Motor 1', 'maxStep': 20},
                <String, Object?>{'label': 'Motor 2', 'maxStep': 20},
              ],
            },
          },
        });
        expect(s.session.channelPercents, <int>[40, 25]);
        expect(s.device.capabilities!.channels.length, 2);
        final CoreState old = CoreState.fromWire(<String, Object?>{
          'session': <String, Object?>{
            'phase': 'IDLE',
            'elapsedMs': 0,
            'effectiveLimitMs': 0,
            'currentPercent': 0,
            'capPercent': 0,
            'breakReminderCount': 0,
          },
          'device': <String, Object?>{'linkState': 'DISCONNECTED'},
        });
        expect(old.session.channelPercents, isEmpty);
      },
    );

    test('a bad channel percent is rejected', () {
      expect(
        () => SessionSnapshot.fromWire(<String, Object?>{
          'phase': 'ACTIVE',
          'elapsedMs': 0,
          'effectiveLimitMs': 0,
          'currentPercent': 0,
          'capPercent': 0,
          'breakReminderCount': 0,
          'channelPercents': <Object?>[140],
        }),
        throwsFormatException,
      );
    });

    test('the native refusal for all motors off has plain text', () {
      expect(
        refusalText(StartRefusal.noOutputEnabled),
        contains('Switch at least one on'),
      );
    });
  });

  group('session requests', () {
    test('single-motor devices send no per-motor shares', () async {
      final (AppServices s, _) = await _setup(device: readyDevice);
      expect(s.sessions.buildLimits().channelShares, isNull);
      expect(
        s.sessions.buildLimits().toWire().containsKey('channelShares'),
        isFalse,
      );
    });

    test(
      'an Edge session carries the profile\'s motor settings and transition',
      () async {
        final (AppServices s, FakeCoreBridge core) = await _setup(
          device: edgeDevice,
        );
        _setChannels(s, const <ChannelSetting>[
          ChannelSetting(enabled: true, limitPercent: 50),
          ChannelSetting(enabled: false, limitPercent: 100),
        ]);
        s.profiles.save(
          s.profiles.active.copyWith(
            preferences: s.profiles.active.preferences.copyWith(
              transition: TransitionStyle.gentle,
            ),
          ),
        );
        await s.sessions.start();
        expect(core.starts.single.limits.channelShares, <double>[0.5, 0]);
        expect(core.lastTransition, TransitionStyle.gentle);
      },
    );

    test(
      'changing a motor setting mid-session sends new limits at once',
      () async {
        final (AppServices s, FakeCoreBridge core) = await _setup(
          device: edgeDevice,
        );
        await s.sessions.start();
        core.emit(
          CoreState(
            session: activeState().session,
            device: edgeDevice,
            phoneBatteryPercent: 80,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        _setChannels(s, const <ChannelSetting>[
          ChannelSetting.full,
          ChannelSetting(enabled: true, limitPercent: 30),
        ]);
        expect(core.limitUpdates.last.channelShares, <double>[1, 0.3]);
      },
    );

    test(
      'learned preferences never change motor limits or the overall cap',
      () async {
        final (AppServices s, _) = await _setup(device: edgeDevice);
        _setChannels(s, const <ChannelSetting>[
          ChannelSetting(enabled: true, limitPercent: 40),
          ChannelSetting(enabled: true, limitPercent: 20),
        ]);
        final before = s.sessions.buildLimits();
        // Strong explicit positive feedback for this profile's own style.
        for (int i = 0; i < 30; i++) {
          s.profileRepository.addFeedback(
            s.profiles.active.id,
            FeedbackEvent(
              kind: FeedbackKind.moreLikeThis,
              style: s.profiles.active.preferences.style,
              waveform: Waveform.intense,
              flow: PatternFlow.rising,
              createdAt: DateTime.now(),
            ),
          );
        }
        final PatternSpec learned = s.sessions.buildSpec(s.profiles.active);
        expect(
          learned.targetLevel,
          greaterThan(0.6),
        ); // learning did nudge the target...
        final after = s.sessions.buildLimits();
        expect(after.channelShares, before.channelShares);
        expect(after.intensityCap, before.intensityCap);
        expect(
          SessionController.channelSharesFor(s.profiles.active, edgeDevice),
          <double>[0.4, 0.2],
        );
      },
    );
  });

  group('screens', () {
    testWidgets('Preferences shows Motors only for a multi-motor device', (
      WidgetTester tester,
    ) async {
      final (AppServices s, _) = await _setup(device: readyDevice);
      await _pump(tester, s, const PreferencesScreen());
      expect(
        find.byKey(const ValueKey<String>('motor-switch-0')),
        findsNothing,
      );
      await tester.scrollUntilVisible(find.text('Transitions'), 200);
      expect(find.text('Transitions'), findsOneWidget);
    });

    testWidgets('an Edge motor can be switched off and saved per profile', (
      WidgetTester tester,
    ) async {
      final (AppServices s, _) = await _setup(device: edgeDevice);
      await _pump(tester, s, const PreferencesScreen());
      final Finder motor2 = find.byKey(
        const ValueKey<String>('motor-switch-1'),
      );
      await tester.scrollUntilVisible(motor2, 200);
      expect(
        find.textContaining('hasn’t yet confirmed which motor'),
        findsOneWidget,
      );
      tester.widget<SwitchListTile>(motor2).onChanged!(false);
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('motor-limit-1')), findsNothing);
      await tester.scrollUntilVisible(find.text('Save Preferences'), 200);
      await tester.tap(find.text('Save Preferences'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        s.profiles.active.preferences.channelsFor('P', 2)[1].enabled,
        isFalse,
      );
    });

    testWidgets('the active session shows each motor\'s level', (
      WidgetTester tester,
    ) async {
      final (AppServices s, FakeCoreBridge core) = await _setup(
        device: edgeDevice,
      );
      final SessionSnapshot base = activeState().session;
      core.emit(
        CoreState(
          session: SessionSnapshot(
            phase: base.phase,
            sessionId: base.sessionId,
            sessionName: base.sessionName,
            startedAt: base.startedAt,
            elapsed: base.elapsed,
            effectiveLimit: base.effectiveLimit,
            spec: base.spec,
            currentPercent: 40,
            capPercent: 60,
            breakReminderCount: 0,
            channelPercents: const <int>[40, 25],
          ),
          device: edgeDevice,
          phoneBatteryPercent: 80,
        ),
      );
      await _pump(tester, s, const ActiveSessionScreen());
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('channel-readout')))
            .data,
        'Motor 1 40% · Motor 2 25%',
      );
    });

    testWidgets('diagnostics are off by default and appear only when enabled', (
      WidgetTester tester,
    ) async {
      final (AppServices s, _) = await _setup();
      expect(s.settings.diagnosticsEnabled, isFalse);
      await _pump(tester, s, const SettingsScreen());
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('diagnostics-switch')),
        200,
      );
      expect(find.text('Diagnostics'), findsNothing);
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey<String>('diagnostics-switch')),
          )
          .onChanged!(true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(s.settings.diagnosticsEnabled, isTrue);
      await tester.scrollUntilVisible(find.text('Diagnostics'), 200);
      expect(find.text('Diagnostics'), findsOneWidget);
    });

    testWidgets('diagnostics show link health and stop polling when closed', (
      WidgetTester tester,
    ) async {
      final (AppServices s, FakeCoreBridge core) = await _setup();
      core.diagnosticsReply = <String, Object?>{
        'linkState': 'READY',
        'modelName': 'Lovense Edge',
        'modelCode': 'P',
        'firmware': 12,
        'safetyValidated': false,
        'channels': <Object?>[
          <String, Object?>{
            'label': 'Motor 1',
            'kind': 'VIBRATION',
            'maxStep': 20,
            'placement': null,
          },
          <String, Object?>{
            'label': 'Motor 2',
            'kind': 'VIBRATION',
            'maxStep': 20,
            'placement': null,
          },
        ],
        'link': <String, Object?>{
          'lastAckLatencyMs': 42,
          'averageAckLatencyMs': 45,
          'maxAckLatencyMs': 90,
          'acknowledgedCommands': 120,
          'acknowledgementFailures': 1,
          'writeFailures': 0,
          'supersededFrames': 3,
          'queueDepth': 1,
          'outputFaulted': false,
          'acknowledgementMode': 'write_only',
          'sentWithoutAcknowledgement': 57,
          'missedCheckIns': 2,
        },
        'sessionPhase': 'STOPPED',
        'lastStopReason': 'DEVICE_ERROR',
        'lastStopConfirmation': 'COMMAND_SENT',
        'updateInProgress': false,
        'manualSwitchOffPending': true,
        'phoneBatteryPercent': 64,
        'lowBatteryCutoffPercent': 15,
        'absoluteMaxSessionMs': 3600000,
      };
      await _pump(tester, s, const DiagnosticsScreen());
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Lovense Edge (“P”)'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('42 ms'), findsOneWidget);
      expect(
        find.text('Device does not reply; checked every second'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(find.text('Missed check-ins'), 200);
      expect(find.text('57'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('DEVICE_ERROR'), 200);
      expect(find.text('COMMAND_SENT'), findsOneWidget);
      // No address is ever shown.
      expect(find.textContaining('AA:BB'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(core.diagnosticsCalls, greaterThanOrEqualTo(3));
      // Screen locked / app in the background: polling pauses.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final int paused = core.diagnosticsCalls;
      await tester.pump(const Duration(seconds: 5));
      expect(core.diagnosticsCalls, paused, reason: 'no polling while hidden');
      // Back in the foreground: refreshed at once, then polling resumes.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(core.diagnosticsCalls, greaterThanOrEqualTo(paused + 2));
      final int calls = core.diagnosticsCalls;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      expect(
        core.diagnosticsCalls,
        calls,
        reason: 'polling stops with the screen',
      );
    });
  });

  test('feedback kinds still exclude every kind of stop', () {
    // Pineapples, battery cutoffs and connection failures have no feedback kind.
    expect(
      FeedbackKind.values.map((FeedbackKind k) => k.name),
      unorderedEquals(<String>[
        'moreLikeThis',
        'neverAgain',
        'liked',
        'disliked',
        'rating',
      ]),
    );
  });
}
