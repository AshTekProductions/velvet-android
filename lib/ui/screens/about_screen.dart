import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../components/panels.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const List<String> supportedModels = <String>[
    'Lovense Lush',
    'Lovense Hush',
    'Lovense Ambi',
    'Lovense Domi',
    'Lovense Osci',
    'Lovense Mission',
    'Lovense Mission 2',
    'Lovense Ferri',
    'Lovense Diamo',
    'Lovense Gush',
    'Lovense Gush 2',
    'Lovense Calor',
    'Lovense Tenera',
    'Lovense Vulse',
  ];

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    void open(Widget w) =>
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w));
    return VelvetPage(
      title: 'About Velvet',
      subtitle: 'Dark in appearance. Caring by design.',
      showBack: true,
      children: <Widget>[
        Center(
          child: Text(
            'Version ${services.appInfo.versionName} (${services.appInfo.versionCode})',
            style: style.text.body,
          ),
        ),
        const SectionHeader('Privacy'),
        const NoticePanel(
          title: 'Everything stays on this phone',
          body:
              'Velvet has no accounts, no analytics, no advertising and no crash reporting. Internet access is off '
              'unless you turn it on to check for official updates, and Velvet itself blocks every connection while it is off. '
              'Your data is encrypted with keys held in the Android Keystore and is excluded from Android cloud '
              'backup and device transfer.',
          tone: NoticeTone.safety,
        ),
        const SectionHeader('Supported devices'),
        Text(
          'Only these single-motor models, identified by the device itself before any command is sent:\n'
          '${supportedModels.join(', ')}.\n\n'
          'Multi-motor, rotating, air-pump and motorised machine models are not supported.',
          style: style.text.body,
        ),
        const SectionHeader('Known limitations'),
        Text(
          '• Velvet cannot see whether a device has physically stopped. It reports whether the stop command was '
          'delivered and acknowledged.\n'
          '• If Android force-stops Velvet, the phone crashes, or Bluetooth drops, a final stop command may never '
          'reach the device. Many devices keep their last setting; switch the device off manually if unsure.\n'
          '• Device-side safety timeouts have not been verified for any model.\n'
          '• Hardware testing has not yet been completed for the listed models.\n'
          '• Velvet is not a medical device and its limits do not guarantee physical safety.',
          style: style.text.body,
        ),
        const SectionHeader('Third-party licences'),
        SettingsRow(
          title: 'Fonts and protocol data',
          description: 'SIL OFL 1.1 · BSD-3-Clause',
          onTap: () => open(const LicencesScreen()),
        ),
        SettingsRow(
          title: 'Software components',
          description: 'Flutter and package licences',
          onTap: () =>
              showLicensePage(context: context, applicationName: 'Velvet'),
        ),
      ],
    );
  }
}

class LicencesScreen extends StatelessWidget {
  const LicencesScreen({super.key});

  static const List<(String, String)> files = <(String, String)>[
    ('UnifrakturMaguntia', 'assets/licences/OFL-UnifrakturMaguntia.txt'),
    ('Pirata One', 'assets/licences/OFL-PirataOne.txt'),
    ('Cormorant Garamond', 'assets/licences/OFL-CormorantGaramond.txt'),
    ('Manrope', 'assets/licences/OFL-Manrope.txt'),
    (
      'Buttplug.io device configuration (Lovense protocol data)',
      'assets/licences/BSD-3-Buttplug.txt',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return VelvetPage(
      title: 'Licences',
      showBack: true,
      children: <Widget>[
        for (final (String name, String path) in files)
          ExpansionTile(
            title: Text(name, style: style.text.bodyStrong),
            children: <Widget>[
              FutureBuilder<String>(
                future: rootBundle.loadString(path),
                builder: (BuildContext context, AsyncSnapshot<String> s) =>
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(s.data ?? '', style: style.text.caption),
                    ),
              ),
            ],
          ),
      ],
    );
  }
}
