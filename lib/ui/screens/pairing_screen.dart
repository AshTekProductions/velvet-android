import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../bluetooth/device_catalogue.dart';
import '../../bluetooth/device_controller.dart';
import '../../engine/core_state.dart';
import '../../services/core_bridge.dart';
import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'connection_report_screen.dart';

/// "Let's Connect": time-boxed discovery and explicit device selection.
/// Scanning stops when a device is chosen or this screen closes.
class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key});

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  late final AppServices _services = AppScope.read(context);
  String? _connectingAddress;
  List<CatalogueEntry> _catalogue = const <CatalogueEntry>[];

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalogue());
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_services.devices.startDiscovery()),
    );
  }

  @override
  void dispose() {
    unawaited(_services.devices.stopDiscovery());
    super.dispose();
  }

  Future<void> _loadCatalogue() async {
    try {
      final List<CatalogueEntry> c = await _services.core.deviceCatalogue();
      if (mounted) setState(() => _catalogue = c);
    } on Exception {
      // Messages fall back to generic wording without the registry.
    }
  }

  /// Why connecting to or identifying the chosen device stopped, or null.
  /// Always tied to that device.
  String? _problemFor(DeviceState device) {
    final bool refused = device.linkState == DeviceLinkState.unsupported;
    final bool failed =
        device.linkState == DeviceLinkState.disconnected &&
        device.error != null;
    if (!refused && !failed) return null;
    final CatalogueEntry? entry = _catalogue
        .where(
          (CatalogueEntry e) =>
              e.identifier != null && e.identifier == device.modelCode,
        )
        .firstOrNull;
    final String? message = deviceProblemMessage(
      errorCode: device.error,
      modelName: device.modelName,
      modelCode: device.modelCode,
      entry: entry,
    );
    if (message != null || !refused) return message;
    return "Velvet can't use this device. $noMotorCommandsMessage";
  }

  Future<void> _connect(DiscoveredDevice d) async {
    setState(() => _connectingAddress = d.address);
    await _services.devices.stopDiscovery();
    final bool started = await _services.devices.connect(d.address, d.name);
    if (!mounted) return;
    if (!started) setState(() => _connectingAddress = null);
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _services.devices,
        _services.sessions,
      ]),
      builder: (BuildContext context, _) {
        final DeviceController devices = _services.devices;
        final DeviceState device = _services.sessions.device;
        final bool scanning = devices.scan.status == ScanStatus.scanning;
        final String? problem = _problemFor(device);
        return VelvetPage(
          title: "Let's Connect",
          subtitle: 'Find and pair your compatible device.',
          showBack: Navigator.of(context).canPop(),
          children: <Widget>[
            const SizedBox(height: 18),
            _BluetoothEmblem(active: scanning),
            const SizedBox(height: 12),
            Center(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _statusText(scanning, device),
                  style: style.text.serifBody.copyWith(
                    fontStyle: FontStyle.italic,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (devices.issue != null) _IssuePanel(issue: devices.issue!),
            // Shown here only if the refused device is no longer in the list;
            // otherwise the explanation sits on that device's own row.
            if (problem != null &&
                !devices.scan.devices.any(
                  (DiscoveredDevice d) => d.address == device.address,
                ))
              NoticePanel(
                title: device.linkState == DeviceLinkState.unsupported
                    ? "${device.modelName ?? device.advertisedName ?? 'This device'} can't be used"
                    : "Couldn't connect to ${device.advertisedName ?? 'this device'}",
                body: problem,
                tone: NoticeTone.warning,
              ),
            if (device.isReady) ...<Widget>[
              NoticePanel(
                title: '${device.displayName} is connected',
                body: device.batteryPercent == null
                    ? 'Ready when you are. Connecting never starts a session.'
                    : 'Device battery ${device.batteryPercent}%. Connecting never starts a session.',
              ),
              const SizedBox(height: 12),
              VelvetButton(
                label: 'Done',
                kind: VelvetButtonKind.primary,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
            for (final DiscoveredDevice d in devices.scan.devices)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _DeviceRow(
                  device: d,
                  selected:
                      d.address == _connectingAddress ||
                      d.address == device.address,
                  onTap: _connectingAddress == null ? () => _connect(d) : null,
                  problem: d.address == device.address ? problem : null,
                  problemTitle: device.modelName,
                ),
              ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: VelvetButton(
                  key: const ValueKey<String>('open-connection-report'),
                  label: 'Connection report',
                  subtitle: 'Each step of this attempt, to copy',
                  icon: VelvetIcons.info,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ConnectionReportScreen(),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            if (!scanning && !device.isReady)
              VelvetButton(
                label: 'Scan again',
                icon: VelvetIcons.bluetooth,
                onPressed: () {
                  setState(() => _connectingAddress = null);
                  unawaited(devices.startDiscovery());
                },
              ),
            const SizedBox(height: 14),
            ExpansionTile(
              title: Text(
                "Can't see your device?",
                style: style.text.serifBody.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
              collapsedIconColor: VelvetColors.silver,
              iconColor: VelvetColors.silver,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Text(
                    '• Switch the device on and make sure it is charged.\n'
                    '• A device that is already connected to a phone stops advertising, so it won\'t appear here until that connection ends.\n'
                    '• Keep it within a metre of the phone.\n'
                    '• Only supported models are listed. Other devices are never controlled.',
                    style: style.text.body,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  String _statusText(bool scanning, DeviceState device) =>
      switch (device.linkState) {
        DeviceLinkState.connecting => 'Connecting…',
        DeviceLinkState.identifying => 'Checking the device model…',
        DeviceLinkState.ready => 'Connected.',
        _ when scanning => 'Scanning for devices…',
        _ => 'Not scanning.',
      };
}

class _BluetoothEmblem extends StatelessWidget {
  const _BluetoothEmblem({required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        const Ornament(Ornament.moon, width: 22, mirror: true),
        const SizedBox(width: 18),
        Container(
          width: 140,
          height: 140,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: VelvetColors.crimsonBright, width: 4),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: VelvetColors.crimsonBright.withValues(
                  alpha: active ? 0.8 : 0.35,
                ),
                blurRadius: active ? 30 : 14,
              ),
            ],
            color: const Color(0xE6120408),
          ),
          child: const Center(
            child: VelvetIcon(
              VelvetIcons.bluetooth,
              size: 56,
              color: VelvetColors.silverBright,
            ),
          ),
        ),
        const SizedBox(width: 18),
        const Ornament(Ornament.moon, width: 22),
      ],
    ),
  );
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.device,
    required this.selected,
    required this.onTap,
    this.problem,
    this.problemTitle,
  });

  final DiscoveredDevice device;
  final bool selected;
  final VoidCallback? onTap;

  /// Why this specific device was refused (unsupported or unidentified).
  final String? problem;
  final String? problemTitle;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final int bars = device.rssi > -60
        ? 4
        : device.rssi > -70
        ? 3
        : device.rssi > -80
        ? 2
        : 1;
    final String name = device.name ?? 'Unnamed device';
    final String? problem = this.problem;
    final Widget row = Semantics(
      button: true,
      label: problem == null
          ? '$name, signal $bars of 4. Connect'
          : '$name. ${problemTitle ?? 'Not supported'}. $problem',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            color: selected ? const Color(0xE0420A1A) : const Color(0xCC12070B),
            border: Border.all(
              color: selected
                  ? VelvetColors.crimsonBright
                  : VelvetColors.border,
            ),
          ),
          child: Row(
            children: <Widget>[
              const VelvetIcon(VelvetIcons.bluetooth),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  name,
                  style: style.text.serifBody,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _SignalBars(bars: bars),
              const SizedBox(width: 10),
              const VelvetIcon(VelvetIcons.chevron, size: 18),
            ],
          ),
        ),
      ),
    );
    if (problem == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        row,
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
          child: ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const VelvetIcon(
                  VelvetIcons.warning,
                  size: 18,
                  color: VelvetColors.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    problem,
                    key: ValueKey<String>('device-problem-${device.address}'),
                    style: style.text.caption.copyWith(
                      color: VelvetColors.silver,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SignalBars extends StatelessWidget {
  const _SignalBars({required this.bars});
  final int bars;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: <Widget>[
      for (int i = 1; i <= 4; i++)
        Container(
          margin: const EdgeInsets.only(left: 2),
          width: 3,
          height: 4.0 + i * 3,
          color: i <= bars
              ? VelvetColors.silver
              : VelvetColors.border.withValues(alpha: 0.4),
        ),
    ],
  );
}

class _IssuePanel extends StatelessWidget {
  const _IssuePanel({required this.issue});
  final DeviceIssue issue;

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.read(context);
    final (
      String title,
      String body,
      String? action,
      VoidCallback? onAction,
    ) = switch (issue) {
      DeviceIssue.permissionDenied => (
        'Bluetooth permission needed',
        'Velvet needs permission to find and connect to nearby devices. It is never used to find your location.',
        'Open app settings',
        () => unawaited(services.system.openAppSettings()),
      ),
      DeviceIssue.bluetoothOff => (
        'Bluetooth is off',
        'Turn on Bluetooth to find your device.',
        null,
        null,
      ),
      DeviceIssue.locationServicesOff => (
        'Location services are off',
        'On Android 11, Bluetooth scanning only works while location services are on. Velvet does not use your location.',
        'Open location settings',
        () => unawaited(services.system.openLocationSettings()),
      ),
      DeviceIssue.scanFailed => (
        'Scanning failed',
        'Android could not start scanning. Try again shortly.',
        null,
        null,
      ),
      DeviceIssue.connectFailed => (
        'Could not connect',
        'Make sure the device is on and nearby, then try again.',
        null,
        null,
      ),
      DeviceIssue.sessionActive => (
        'Session running',
        'Devices cannot be changed during a session.',
        null,
        null,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NoticePanel(
        title: title,
        body: body,
        tone: NoticeTone.warning,
        action: action == null
            ? null
            : TextButton(onPressed: onAction, child: Text(action)),
      ),
    );
  }
}
