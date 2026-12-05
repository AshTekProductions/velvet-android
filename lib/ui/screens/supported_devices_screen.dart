import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../bluetooth/device_catalogue.dart';
import '../components/panels.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

Color compatibilityColour(CompatibilityStatus s) => switch (s) {
  CompatibilityStatus.hardwareValidated => VelvetColors.ok,
  CompatibilityStatus.protocolImplemented => VelvetColors.warning,
  CompatibilityStatus.underInvestigation => VelvetColors.muted,
  CompatibilityStatus.unsupported => VelvetColors.danger,
};

/// Settings › About › Supported devices. Rendered from the native registry,
/// the same table that decides what Velvet actually controls.
class SupportedDevicesScreen extends StatefulWidget {
  const SupportedDevicesScreen({super.key});

  @override
  State<SupportedDevicesScreen> createState() => _SupportedDevicesScreenState();
}

class _SupportedDevicesScreenState extends State<SupportedDevicesScreen> {
  late final Future<List<CatalogueEntry>> _catalogue = AppScope.read(context)
      .core
      .deviceCatalogue();

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return FutureBuilder<List<CatalogueEntry>>(
      future: _catalogue,
      builder:
          (BuildContext context, AsyncSnapshot<List<CatalogueEntry>> snap) {
            final List<CatalogueEntry>? entries = snap.data;
            return VelvetPage(
              title: 'Supported devices',
              showBack: true,
              children: <Widget>[
                const SizedBox(height: 12),
                Text(
                  'Velvet identifies a device by asking it which model it is, before sending any command. '
                  'Only models marked as implemented are ever controlled; everything else is refused, '
                  'and nothing is sent to it.',
                  style: style.text.body,
                ),
                const SizedBox(height: 12),
                if (entries == null && !snap.hasError)
                  const Center(child: CircularProgressIndicator(strokeWidth: 2))
                else if (entries == null)
                  const NoticePanel(
                    title: 'List unavailable',
                    body:
                        'The device list could not be read. Please try again.',
                    tone: NoticeTone.warning,
                  )
                else ...<Widget>[
                  if (!entries.any(
                    (CatalogueEntry e) =>
                        e.status == CompatibilityStatus.hardwareValidated,
                  ))
                    const NoticePanel(
                      title: 'No model is hardware-validated yet',
                      body:
                          'Supported models follow published protocol evidence, but Velvet has not yet '
                          'been tested with physical devices. Be ready to switch your device off by hand.',
                      tone: NoticeTone.safety,
                    ),
                  for (final CompatibilityStatus status
                      in CompatibilityStatus.values) ...<Widget>[
                    if (entries.any(
                      (CatalogueEntry e) => e.status == status,
                    )) ...<Widget>[
                      SectionHeader(status.label),
                      for (final CatalogueEntry e in entries.where(
                        (CatalogueEntry e) => e.status == status,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _ModelCard(entry: e),
                        ),
                    ],
                  ],
                  const SizedBox(height: 6),
                  Text(
                    'Status meanings: Hardware validated — controlled and stopped on a real device. '
                    'Protocol implemented — built from published protocol evidence, not yet tested on a real device. '
                    'Under investigation — not controlled until its identifier and behaviour are confirmed. '
                    'Unsupported — deliberately not controlled.',
                    style: style.text.caption,
                  ),
                ],
              ],
            );
          },
    );
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({required this.entry});
  final CatalogueEntry entry;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final Color colour = compatibilityColour(entry.status);
    final List<String> facts = <String>[
      if (entry.vibrationMotors == 1) 'One vibration motor',
      if (entry.vibrationMotors > 1)
        '${entry.vibrationMotors} independently controlled motors',
      if (entry.identifier != null) 'Reports “${entry.identifier}”',
      if (entry.identifier == null) 'Identifier not yet known',
      if (entry.minFirmware != null) 'Firmware ${entry.minFirmware}+',
    ];
    return Semantics(
      container: true,
      label: '${entry.fullName}. ${entry.status.label}.',
      child: VelvetPanel(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(entry.fullName, style: style.text.bodyStrong),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: colour,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.status.label,
                    style: style.text.caption.copyWith(color: colour),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(facts.join(' · '), style: style.text.caption),
            const SizedBox(height: 4),
            Text(entry.notes, style: style.text.body),
            if (entry.channels.length > 1) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                entry.channels
                    .map(
                      (CatalogueChannel c) =>
                          '${c.label} → ${c.address}'
                          '${c.placement == null ? '' : ' (${c.placement})'}',
                    )
                    .join(' · '),
                style: style.text.caption,
              ),
              Text(
                entry.channels.every(
                      (CatalogueChannel c) => c.placement != null,
                    )
                    ? 'Motor positions verified on the device.'
                    : 'Physical motor positions not yet verified.',
                style: style.text.caption,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
