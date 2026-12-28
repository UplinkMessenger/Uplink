import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/bluesky.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/inbox/sign_in_window.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;
import '../../inbox/map_helper.dart';

/// The window every network is signed in to in (lib/ui/inbox/sign_in_window.dart): over the app, closed by its cross, Escape and
/// being signed in, and by nothing else.
class _Helper with MapHelper {
  final asked = <Map<String, Object?>>[];
  final _out = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get heard => _out.stream;

  @override
  void say(Map<String, Object?> line) {
    asked.add(line);
    final result = switch (line['op']) { 'status' => {'linked': false}, 'chats' || 'workspaces' => const [], _ => null };
    scheduleMicrotask(() => _out.add({'id': line['id'], 'ok': true, 'result': result}));
  }

  void tell(String ev, [Map<String, Object?> more = const {}]) => _out.add({'ev': ev, 'try': asked.lastWhere((r) => r['op'] == 'link')['try'], ...more});
  void done() => _out.add({'ev': 'linked', 'me': '7', 'name': 'Matt', 'handle': 'matt'});

  @override
  Future<void> close() async {}

  int count(String op) => asked.where((r) => r['op'] == op).length;
}

const _code = {'url': 'https://discord.com/ra/a-made-up-code-of-about-the-usual-length-0123', 'timeout': 300};
const _desk = Size(1180, 780);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'openLink' ? true : null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    dir = Directory.systemTemp.createTempSync('ghost-window');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  final window = find.byKey(const ValueKey('sign-in-window'));
  final behind = find.text('The page behind');

  /// A page with Discord's sign-in open over it.
  Future<(AccountHelper, _Helper)> opened(WidgetTester tester, {Size size = _desk, String platform = 'desktop', String theme = 'light', TextDirection? direction}) async {
    // With the app's own fonts, whose widths decide how tall a step is.
    final sheet = (await SpaceHarness.load(tester)).sheet;
    final helper = _Helper();
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: dir.path);
    addTearDown(n.dispose);
    await tester.runAsync(() => n.start(AppState()));
    await pumpScreen(tester, sheet, const GhostPage(title: 'The page behind', body: SizedBox.expand()), AppState()..setTheme(theme), size: size, platform: platform, theme: theme, direction: direction);
    unawaited(openInboxSignIn(tester.element(behind), n));
    await settle(tester);
    return (n, helper);
  }

  /// What the helper said, taken in: it is listened to outside the test's own time.
  Future<void> heard(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
  }

  Future<void> agree(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('helper-agree')));
    await settle(tester);
  }

  test('a sign-in title with an unfamiliar name does not become a usage page name', () {
    const window = SignInWindow(mark: SizedBox(), title: 'Sign in to the sample team 1387');
    expect(window.usagePage, isEmpty);
  });

  testWidgets('a failed browser launch leaves the original approval check available to try again', (tester) async {
    final (_, helper) = await opened(tester);
    await agree(tester);
    helper.tell('qr', _code);
    helper.tell('link_scanned', {'name': 'matt_example'});
    helper.tell('link_agreed');
    helper.tell('link_check', {'url': 'http://127.0.0.1:5/x'});
    await heard(tester);
    var available = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'openLink' && available);
    final check = find.byKey(const ValueKey('code-check'));
    await tester.tap(check);
    await settle(tester);
    expect(find.text('Your browser could not be opened.'), findsOneWidget);
    expect(find.text('Open the check again'), findsNothing);
    available = true;
    await tester.tap(check);
    await settle(tester);
    expect(find.text('Open the check again'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a method change arriving just after approval leaves the same page behind once', (tester) async {
    final (n, helper) = await opened(tester);
    await agree(tester);
    helper.tell('qr', _code);
    await heard(tester);
    final change = tester.widget<SettingRow>(find.byKey(const ValueKey('code-other-way'))).onPress!;
    helper.done();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.idle();
    expect(n.state, InboxState.ready);
    change();
    await settle(tester);
    expect(window, findsNothing);
    expect(behind, findsOneWidget);
    expect(helper.count('link_cancel'), 0);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('it stands over the page: in the middle on a computer, at the foot of a phone, never past its edges', (tester) async {
    await opened(tester);
    expect(behind, findsOneWidget);
    final box = tester.getRect(window);
    expect(box.center.dx, closeTo(_desk.width / 2, 1));
    expect(box.center.dy, closeTo(_desk.height / 2, 1));
    expect(box.width, lessThanOrEqualTo(480));
    await tester.pumpWidget(const SizedBox());

    const phone = Size(412, 892);
    await opened(tester, size: phone, platform: 'mobile');
    expect(behind, findsOneWidget);
    final low = tester.getRect(window);
    final gap = tester.element(window).tokens.space(3);
    expect(low.bottom, closeTo(phone.height - gap, 1));
    expect(low.left, closeTo(gap, 1));
    expect(low.right, closeTo(phone.width - gap, 1));

    // A small window: the steps scroll in it.
    await tester.pumpWidget(const SizedBox());
    const small = Size(520, 420);
    await opened(tester, size: small);
    final tight = tester.getRect(window);
    expect(tight.top, greaterThanOrEqualTo(0));
    expect(tight.bottom, lessThanOrEqualTo(small.height));
  });

  testWidgets('a press beside it doesn\'t end a sign-in; its cross and Escape do, and let go of the code', (tester) async {
    for (final leave in ['cross', 'escape']) {
      final (n, helper) = await opened(tester);
      await agree(tester);
      expect((helper.count('link'), n.state), (1, InboxState.signingIn));
      helper.tell('qr', _code);
      await settle(tester);
      expect(tester.widget<QrView>(find.byType(QrView)).data, _code['url']);

      await tester.tapAt(const Offset(40, 400));
      await settle(tester);
      expect(window, findsOneWidget);
      expect(helper.count('link_cancel'), 0);

      leave == 'cross' ? await tester.tap(find.byKey(const ValueKey('sign-in-close'))) : await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(window, findsNothing, reason: leave);
      expect(behind, findsOneWidget);
      expect((helper.count('link_cancel'), n.state), (1, InboxState.signedOut), reason: leave);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('signed in, it closes by itself and leaves the page, also under something opened over it', (tester) async {
    final (n, helper) = await opened(tester);
    await agree(tester);
    helper.done();
    await heard(tester);
    expect(n.state, InboxState.ready);
    expect((window.evaluate().length, behind.evaluate().length), (0, 1));
    await tester.pump(const Duration(seconds: 7)); // the toast goes
    await tester.pumpWidget(const SizedBox());

    final (_, second) = await opened(tester);
    await agree(tester);
    unawaited(Navigator.of(tester.element(window)).push(PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const Center(child: Text('A call that rings')))));
    await settle(tester);
    second.done();
    await heard(tester);
    expect(window, findsNothing);
    expect(find.text('A call that rings'), findsOneWidget);
    expect(behind, findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('Signal\'s closes once, though its chats arrive while it goes', (tester) async {
    final sheet = await loadSheet(tester);
    installSettingsStyles(sheet);
    final n = _Signal();
    await pumpScreen(tester, sheet, const GhostPage(title: 'First page', body: SizedBox.expand()), AppState(), size: _desk, platform: 'desktop');
    // A page of the app's own under the window, which a second close would take with it.
    unawaited(push<void>(tester.element(find.text('First page')), (_) => const GhostPage(title: 'The page behind', body: SizedBox.expand())));
    await settle(tester);
    unawaited(openInboxSignIn(tester.element(behind), n));
    await settle(tester);
    expect(find.byType(QrView), findsOneWidget);
    n.ready();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      n.ready();
    }
    await settle(tester);
    expect((window.evaluate().length, behind.evaluate().length), (0, 1));
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('right to left: the cross is at the left', (tester) async {
    await opened(tester, direction: TextDirection.rtl);
    expect(tester.getCenter(find.byKey(const ValueKey('sign-in-close'))).dx, lessThan(tester.getCenter(window).dx));
  });

  testWidgets('a form\'s window: what is typed stays above a phone\'s keyboard', (tester) async {
    final sheet = await loadSheet(tester);
    installSettingsStyles(sheet);
    const phone = Size(412, 892);
    await pumpScreen(tester, sheet, const GhostPage(title: 'The page behind', body: SizedBox.expand()), AppState(), size: phone);
    unawaited(openInboxSignIn(tester.element(behind), Bluesky()));
    await settle(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await settle(tester);
    expect(tester.getRect(window).bottom, lessThanOrEqualTo(phone.height - 300));
  });

  testWidgets('its pictures', (tester) async {
    if (!autoUpdateGoldenFiles) return;
    for (final (size, platform, where) in [(_desk, 'desktop', 'desk'), (const Size(412, 892), 'mobile', 'phone')]) {
      for (final theme in ['light', 'dark']) {
        Future<void> shot(String name) async {
          await settle(tester);
          await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/window-$where-$name-$theme.png'));
        }

        final (_, helper) = await opened(tester, size: size, platform: platform, theme: theme);
        await shot('warning');
        await agree(tester);
        await shot('asking');
        helper.tell('qr', _code);
        await shot('code');
        helper.tell('link_scanned', {'name': 'matt_example'});
        await shot('approve');
        helper.tell('link_agreed');
        await shot('signing-in');
        helper.tell('link_check', {'url': 'http://127.0.0.1:5/x'});
        await shot('check');
        helper.tell('link_failed', {'error': 'The code ran out before it was scanned.', 'again': true});
        await shot('failed');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });
}

class _Signal extends Signal {
  @override
  InboxState state = InboxState.signingIn;
  @override
  String? get qr => 'a-made-up-code';
  @override
  Future<void> begin() async {}
  void ready() {
    state = InboxState.ready;
    notifyListeners();
  }
}
