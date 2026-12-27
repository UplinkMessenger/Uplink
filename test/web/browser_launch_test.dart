import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/add_link.dart';
import 'package:ghost_messaging/friends/pending_add_link.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/web/app.dart';
import 'package:ghost_messaging/web/browser.dart';
import 'package:ghost_messaging/web/store.dart';

/// Exposes the forced takeover notification that comes from a browser's tab lock.
class _Tab extends MemoryBrowser {
  _Tab(String invite)
    : super(
        address: Uri.parse('https://chat.example/team/app/#invite=${Uri.encodeComponent(invite)}'),
        note: 'removed',
        name: 'Browser · Local',
      );

  VoidCallback? taken;
  int visibleWatches = 0;

  @override
  VoidCallback onVisible(VoidCallback then) {
    final cancel = super.onVisible(then);
    visibleWatches++;
    return () {
      visibleWatches--;
      cancel();
    };
  }

  @override
  Future<TabHold?> holdTab({required Future<void> Function() onAsked, void Function()? onTaken}) {
    taken = onTaken;
    return super.holdTab(onAsked: onAsked, onTaken: onTaken);
  }
}

void main() {
  testWidgets('a browser starts on its own profile, consumes an invitation and stops writing on takeover', (tester) async {
    final invite = referralLink('maya', 'ABCD2233');
    final tab = _Tab(invite);
    final saved = StandaloneCalls.on(WebStandaloneStore(tab.profile.store));
    await saved.load();
    for (final (key, value) in [('emoji', 'noto'), (Analytics.shareKey, 'off'), ('theme', 'light')]) {
      await saved.invokeMethod('setPref', {'key': key, 'value': value});
    }
    await saved.flushed();

    final starts = <AppState>[];
    final services = <String>[];
    AppCore? filesSeat;
    final onError = FlutterError.onError;
    final onPlatformError = PlatformDispatcher.instance.onError;
    await tester.pumpWidget(const SizedBox());
    try {
      await tester.runAsync(() async {
        await webMain(
          browser: tab,
          startServices: (app, browser) {
            expect(browser, same(tab));
            starts.add(app);
            startBrowserServices(
              app,
              browser,
              connectPeople: (_) {
                services.add('people');
                throw StateError('offline');
              },
              startFiles: ({required seat}) async {
                filesSeat = seat;
                services.add('files');
                throw StateError('unavailable');
              },
            );
          },
        );
        expect(starts.single.emoji, 'noto');
        starts.single.set('emoji', 'outline');
        await Sms.instance.prefsWritten();
        expect(await Sms.calls.invokeMethod<bool>('restartApp'), isTrue);
      });
    } finally {
      FlutterError.onError = onError;
      PlatformDispatcher.instance.onError = onPlatformError;
    }
    expect(starts, hasLength(1));
    expect(services, ['people', if (webFiles) 'files']);
    if (webFiles) expect(filesSeat, same(AppCore.of(starts.single)));
    expect(tab.visibleWatches, 1);
    expect(starts.single.emoji, 'outline');
    expect(starts.single.choice(StandaloneCalls.noteKey, ''), 'removed');
    expect(Sms.browser, isTrue);
    expect(Sms.standalone, isTrue);
    expect(Sms.browserName, tab.name);
    expect(Sms.browserCalls, webCalls);
    expect(Sms.browserFiles, webFiles);
    expect(InstalledPlugins.instance.storeAllowed, isFalse);
    expect(Net.homeHub, hubFor(tab.address));
    expect(tab.keepAsked, 1);
    expect(tab.note, isNull);
    expect(tab.address.fragment, isEmpty);
    expect(PendingAddLink.link.value, invite);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(WebHome), findsOneWidget);
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    final calls = Sms.calls as StandaloneCalls;
    const link = 'https://docs.example/welcome';
    expect(await calls.invokeMethod<bool>('openLink', {'url': link}), isTrue);
    expect(tab.opened, [link]);
    expect(tab.reloads, 1);
    final snapshot = await tab.profile.store.readSealed(WebStandaloneStore.stateName);
    expect(snapshot, contains('outline'));
    tab.taken!();
    expect(tab.visibleWatches, 0);
    expect(calls.closed, isTrue);
    await calls.invokeMethod('setPref', {'key': 'emoji', 'value': 'twemoji'});
    await tester.pump(const Duration(milliseconds: 100));
    expect(await tab.profile.store.readSealed(WebStandaloneStore.stateName), snapshot);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });
}
