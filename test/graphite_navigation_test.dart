// Which devices get desktop menus (useDesktopMenus in lib/kit/graphite.dart). A narrow browser window follows the
// computer or phone it runs on, not its width.

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/kit/graphite.dart';

void main() {
  for (final platform in TargetPlatform.values) {
    test('a narrow browser keeps the menu convention of its host ($platform)', () {
      const computers = {TargetPlatform.linux, TargetPlatform.windows, TargetPlatform.macOS};
      expect(useDesktopMenus(touchLayout: true, browser: true, platform: platform), computers.contains(platform));
      expect(useDesktopMenus(touchLayout: false, browser: true, platform: platform), isTrue);
      expect(useDesktopMenus(touchLayout: true, browser: false, platform: platform), isFalse);
      expect(useDesktopMenus(touchLayout: false, browser: false, platform: platform), isTrue);
    });
  }
}
