import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:glacier/glacier.dart';

/// A press on Settings › About › Version does what its arrow says (GMFB-146, kevin, Mac 0.13.39: "clicking on the
/// version in the settings should at the very least highlight the check for updates thing, if it isn't going to do
/// that we need to remove the arrow next to it"): it lights the row that checks for updates where that is on the same
/// page, and looks for an update itself where it is not. The taps after it still count toward developer mode.
void main() {
  Future<AppState> show(WidgetTester tester, {required bool withUpdateRow, required Future<void> Function() check}) async {
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    resetVersionTaps();
    final state = AppState();
    final finder = SettingsFinder();
    await tester.pumpWidget(AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (c, child) => GlacierTheme(sheet: sheet, attrs: ghostAttrs(state, 'mobile'), child: GlacierToastProvider(child: child!)),
        home: SettingsPaneScope(
          finder: finder,
          child: Builder(
            builder: (context) => ListView(children: [
              SettingRow(label: 'Version', value: const Text('0.13.72'), onPress: () => versionTapped(context, state, check: check)),
              if (withUpdateRow) SettingRow(label: 'Check for updates', onPress: () {}),
            ]),
          ),
        ),
      ),
    ));
    return state;
  }

  bool lit(WidgetTester tester, String label) {
    final light = find.ancestor(of: find.text(label), matching: find.byKey(SettingsFindableMark.lightKey));
    return SettingsFindableMark.isLit(tester.widget(light.first));
  }

  testWidgets('on the phone\'s About, with Updates on the same page, the check row is lit and nothing else is done', (tester) async {
    var checks = 0;
    await show(tester, withUpdateRow: true, check: () async => checks++);
    expect(lit(tester, 'Check for updates'), isFalse);
    await tester.tap(find.text('Version'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(lit(tester, 'Check for updates'), isTrue, reason: 'the row the arrow leads to is lit');
    expect(checks, 0, reason: 'lit, not pressed for them');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('where the check row is on another page (a computer\'s Updates), an update is looked for, once a run of taps', (tester) async {
    var checks = 0;
    final state = await show(tester, withUpdateRow: false, check: () async => checks++);
    await tester.tap(find.text('Version'));
    await tester.pump();
    expect(checks, 1);
    expect(find.text('Looking for an update…'), findsWidgets);
    // Quick taps after it count toward developer mode and look for nothing more.
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.text('Version'));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(checks, 1);
    expect(state.flag('dev_mode', fallback: false), isFalse);
    await tester.pump(const Duration(seconds: 10));
  });
}
