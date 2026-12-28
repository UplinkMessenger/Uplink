import 'package:integration_test/integration_test.dart';

import '../test/core/core_test.dart' as core;
import '../test/core/paged_chat_test.dart' as pages;

/// Run with `flutter test integration_test/core_test.dart -d <device>`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  core.main();
  pages.main();
}
