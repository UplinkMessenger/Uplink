// Run with flutter test --platform chrome test/browser/context_menu_test.dart.
@TestOn('browser')
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/graphite.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxPicksRow;
import 'package:glacier/glacier.dart';

import '../support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final narrow = Tokens.root(TokenSheet.parse(''), attrs: const {'platform': 'mobile'});
  testWidgets('only desktop hosts use desktop menus in the narrow browser layout', (tester) async {
    expect(narrow.desktopMenus, TargetPlatformVariant.desktop().values.contains(defaultTargetPlatform));
  }, variant: TargetPlatformVariant.all());

  // Flutter's browser test runner has no file-backed asset bundle. Only
  // supply the styles used by the real composer button and menu.
  final sheet = TokenSheet.parse('''
    :root {
      --glacier-space-1: 4px; --glacier-space-2: 8px; --glacier-space-3: 12px;
      --glacier-radius-md: 8px; --glacier-radius-lg: 12px; --glacier-hairline: 1px;
      --glacier-font-size-xs: 12px; --glacier-font-size-sm: 14px;
      --glacier-font-weight-regular: 400; --glacier-font-weight-medium: 500;
      --glacier-font-sans: Ahem; --glacier-focus-ring: #666;
      --glacier-text: #111; --app-ink: #111; --app-ink-2: #333; --app-ink-3: #555;
      --app-rule: #aaa; --app-paper-2: #fff; --app-paper-3: #ddd;
    }
  ''');

  testWidgets('a narrow desktop browser keeps anchored menus in the phone layout', (tester) async {
    String? picked;
    await pumpScreen(tester, sheet, Align(
      alignment: Alignment.bottomLeft,
      child: InboxPicksRow(picks: [
        InboxPick(
          id: 'model', title: 'Model', value: 'default',
          options: const [('default', 'Default'), ('fast', 'Fast')],
          pick: (id) => picked = id,
        ),
      ]),
    ), AppState(), platform: 'mobile', size: const Size(420, 620));
    final button = find.byKey(const ValueKey('pick-model'));
    await tester.tap(button, kind: PointerDeviceKind.mouse);
    await settle(tester);
    final popup = find.byKey(const ValueKey('choice-menu'));
    expect(tester.getRect(popup).bottom, closeTo(tester.getRect(button).top - 5, 1));
    await tester.tap(find.byKey(const ValueKey('choice-Fast')));
    await settle(tester);
    expect(picked, 'fast');
    expect(popup, findsNothing);
  }, variant: TargetPlatformVariant.desktop());
}
