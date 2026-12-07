import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/core_state.dart';
import '../../storage/settings_repository.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';
import 'pairing_screen.dart';

class DevicesScreen extends StatelessWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        services.sessions,
        services.devices,
        services.settings,
      ]),
      builder: (BuildContext context, _) {
        final DeviceState d = services.sessions.device;
        final RememberedDevice? remembered = services.devices.remembered;
        final bool sessionActive = services.sessions.session.isActive;
        final DeviceCapabilities? caps = d.capabilities;
        return VelvetPage(
          title: 'Devices',
          showBack: true,
          children: <Widget>[
            VelvetPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    d.isReady
                        ? d.displayName
                        : (remembered?.displayName ?? 'No device'),
                    style: style.text.heading,
                  ),
                  Text(switch (d.linkState) {
                    DeviceLinkState.ready => 'Connected',
                    DeviceLinkState.connecting ||
                    DeviceLinkState.identifying => 'Connecting…',
                    DeviceLinkState.unsupported => 'Not a supported model',
                    DeviceLinkState.disconnected =>
                      remembered == null
                          ? 'Nothing remembered'
                          : 'Not connected',
                  }, style: style.text.body),
                  if (d.batteryPercent != null)
                    Text(
                      'Device battery ${d.batteryPercent}%',
                      style: style.text.body,
                    ),
                  if (caps != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      'Vibration in ${caps.maxIntensityStep} steps · '
                      '${caps.acknowledgesCommands ? 'acknowledges commands' : 'no acknowledgements'} · '
                      '${caps.verifiedDeviceSideTimeout ? 'stops on its own if disconnected' : 'not known to stop on its own if disconnected'}',
                      style: style.text.caption,
                    ),
                    Text(
                      caps.safetyValidated
                          ? 'Emergency stop checked on a physical device of this model. Music timing not yet verified.'
                          : 'Hardware failure behaviour not yet validated for this model.',
                      style: style.text.caption,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (sessionActive)
              const NoticePanel(
                title: 'Session running',
                body: 'Device changes are unavailable during a session.',
              ),
            if (!sessionActive) ...<Widget>[
              if (d.isReady)
                VelvetButton(
                  label: 'Disconnect',
                  icon: VelvetIcons.bluetooth,
                  onPressed: () => unawaited(services.devices.disconnect()),
                )
              else
                VelvetButton(
                  label: remembered == null
                      ? 'Connect a device'
                      : 'Find devices',
                  icon: VelvetIcons.bluetooth,
                  kind: VelvetButtonKind.primary,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PairingScreen(),
                    ),
                  ),
                ),
              if (remembered != null && !d.isReady) ...<Widget>[
                const SizedBox(height: 8),
                VelvetButton(
                  label: 'Reconnect ${remembered.displayName}',
                  onPressed: () =>
                      unawaited(services.devices.reconnectRemembered()),
                ),
              ],
              if (remembered != null) ...<Widget>[
                const SizedBox(height: 8),
                VelvetButton(
                  label: 'Forget this device',
                  kind: VelvetButtonKind.destructive,
                  onPressed: () async {
                    final bool ok = await confirmAction(
                      context,
                      title: 'Forget device?',
                      message:
                          'Velvet will disconnect and stop remembering ${remembered.displayName}.',
                      confirmLabel: 'Forget',
                      destructive: true,
                    );
                    if (ok) await services.devices.forget();
                  },
                ),
              ],
            ],
            const SizedBox(height: 12),
            SwitchListTile(
              value: services.settings.app.autoReconnect,
              title: Text(
                'Reconnect when Velvet opens',
                style: style.text.body,
              ),
              subtitle: Text(
                'Only reconnects. A session never starts on its own.',
                style: style.text.caption,
              ),
              onChanged: (bool v) => unawaited(
                services.settings.updateApp(
                  services.settings.app.copyWith(autoReconnect: v),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
