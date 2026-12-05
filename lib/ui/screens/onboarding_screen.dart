import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../safety/safety_limits.dart';
import '../../services/system_bridge.dart';
import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../layout/responsive.dart';
import '../theme/velvet_theme.dart';

/// First-run introduction: what Velvet is, the safety rules, privacy, and
/// optional notification permission. Device pairing comes after, from Home.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pages = PageController();
  int _index = 0;
  static const int _count = 4;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_index < _count - 1) {
      final bool reduce = VelvetStyle.of(context).reduceMotion;
      if (reduce) {
        _pages.jumpToPage(_index + 1);
      } else {
        await _pages.nextPage(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
      return;
    }
    final AppServices services = AppScope.read(context);
    await services.system.requestPermissions(PermissionGroup.notifications);
    // A fresh install has nothing to compare against: skip "What's new".
    services.settings.markChangelogSeen(services.appInfo.versionCode);
    await services.settings.updateApp(
      services.settings.app.copyWith(onboardingComplete: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: GothicFrame(
          chains: true,
          child: _layout(
            context,
            pages: PageView(
              controller: _pages,
              onPageChanged: (int i) => setState(() => _index = i),
              children: const <Widget>[
                _Page(
                  title: 'Velvet',
                  brand: true,
                  subtitle: 'Dark in appearance. Caring by design.',
                  body:
                      'Velvet controls a compatible Bluetooth personal device entirely on this phone. '
                      'Everything stays here: no accounts, no tracking, and internet access stays off unless you turn it on for updates.',
                ),
                _Page(
                  title: 'Your safety',
                  subtitle: 'These rules always apply.',
                  body:
                      '• Sessions end automatically after ${SafetyPolicy.absoluteMaxSessionMinutes} minutes, or sooner if you choose.\n'
                      '• Sessions end, and cannot start, when the phone battery is at ${SafetyPolicy.lowBatteryPercent}% or below.\n'
                      '• "Pineapples" stops a session immediately. No questions asked.\n'
                      '• A stopped session never restarts on its own.\n\n'
                      'Velvet is not a medical device and cannot guarantee physical safety. '
                      'Listen to your body and stop whenever you want.',
                ),
                _Page(
                  title: 'Your privacy',
                  subtitle: 'Private by default.',
                  body:
                      'Your history, preferences and profiles are encrypted on this phone. '
                      'Nothing is uploaded or shared. Notifications stay discreet on the lock screen. '
                      'You can export an encrypted backup, or wipe everything, at any time.',
                ),
                _Page(
                  title: 'Ready',
                  subtitle: 'One last thing.',
                  body:
                      'Velvet shows a discreet notification while a session runs, with a Stop button. '
                      'Next, Android may ask to allow notifications.\n\n'
                      'Profiles, check-ins and limits are all optional. You can set them up in Settings whenever you like.',
                ),
              ],
            ),
            controls: <Widget>[
              Semantics(
                label: 'Page ${_index + 1} of $_count',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    for (int i = 0; i < _count; i++)
                      Container(
                        margin: const EdgeInsets.all(4),
                        width: i == _index ? 18 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          color: i == _index
                              ? const Color(0xFFD01E45)
                              : const Color(0xFF9A626B),
                        ),
                      ),
                  ],
                ),
              ),
              // Above the button and inset, so it never runs into the
              // bottom corner filigree.
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
                child: Text(
                  'You can review all of this later in Settings › About.',
                  style: style.text.caption,
                  textAlign: TextAlign.center,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
                child: VelvetButton(
                  label: _index == _count - 1 ? 'Enter Velvet' : 'Continue',
                  kind: VelvetButtonKind.primary,
                  onPressed: _next,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Portrait: pages above the controls (approved design). Landscape: pages
  /// on the left, controls in a column on the right so the button stays reachable.
  Widget _layout(
    BuildContext context, {
    required Widget pages,
    required List<Widget> controls,
  }) {
    if (isLandscape(context)) {
      return Row(
        children: <Widget>[
          Expanded(child: pages),
          SizedBox(
            width: 300,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: controls,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      children: <Widget>[
        Expanded(child: pages),
        ...controls,
      ],
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.subtitle,
    required this.body,
    this.brand = false,
  });

  final String title;
  final String subtitle;
  final String body;
  final bool brand;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    // Below the (scaled) chain drape in every orientation.
    padding: EdgeInsets.fromLTRB(
      28,
      20 + 70 * ornamentScale(context) + 6,
      28,
      16,
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxReadableWidth),
        child: Column(
          children: <Widget>[
            ScreenTitle(title, subtitle: subtitle, brand: brand),
            const SizedBox(height: 18),
            const OrnateDivider(),
            const SizedBox(height: 18),
            VelvetPanel(
              child: Text(body, style: VelvetStyle.of(context).text.body),
            ),
          ],
        ),
      ),
    ),
  );
}
