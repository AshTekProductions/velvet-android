import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/velvet_app.dart';
import 'services/core_bridge.dart';
import 'services/system_bridge.dart';
import 'storage/database_key_store.dart';
import 'ui/components/release_error_view.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // In release builds a widget that fails to build would otherwise be a
  // blank grey box. Show a short, readable notice instead; the rest of the
  // screen, including any stop control, keeps working.
  if (kReleaseMode) {
    ErrorWidget.builder = (FlutterErrorDetails _) => const ReleaseErrorView();
  }
  runApp(
    VelvetApp(
      core: MethodChannelCoreBridge(),
      system: MethodChannelSystemBridge(),
      keyStore: SecureDatabaseKeyStore(),
    ),
  );
}
