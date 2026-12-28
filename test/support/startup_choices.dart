import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// Counts when the app attaches its settings and account services to the device core.
class StartupChoices extends AppState {
  int starts = 0;

  @override
  void keepSettings(core.Core running) {
    starts++;
    super.keepSettings(running);
  }
}
