@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart' show TestOn;

import '../ui/chat/composer_accessibility_test.dart' as composer;

// Run the same input and focus assertions with Chrome's real semantics tree.
// The VM suite also exercises the native client's browser configuration.
void main() => composer.main();
