// Parts of a person's profile: the warning when a username changes hands (lib/ui/people/name_watch_words.dart), vouches, their
// own links, and the box for a verification code.
import 'package:flutter/gestures.dart' show kSecondaryButton, PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' show NameKind, friendCanVouch;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/own_links.dart';
import 'package:ghost_messaging/ui/common/common.dart' show showChoices;
import 'package:ghost_messaging/ui/people/name_watch_words.dart';
import 'package:ghost_messaging/ui/people/own_links_ui.dart';
import 'package:ghost_messaging/ui/account/verification_code.dart';
import 'package:ghost_messaging/ui/people/vouches_ui.dart';

import '../../support/list_harness.dart';

class _OfflineVouches extends Fake implements Buddies {
  final attempted = <(String, bool)>[];
  @override
  bool get vouchesHere => true;
  @override
  bool canVouch(Buddy b) => friendCanVouch(paired: false, signs: vouchesHere, state: b.state);
  @override
  DateTime? vouchRunsOut(Buddy b) => null;
  @override
  Future<void> vouch(Buddy b, {bool on = true}) async {
    attempted.add((b.id, on));
    throw StateError('Offline');
  }
}

void main() {
  Future<void> open(WidgetTester t, void Function(BuildContext) action) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(
        builder: (context) => Center(
          child: GestureDetector(onTap: () => action(context), child: const Text('More')),
        ),
      ),
      AppState(),
    );
    await t.tap(find.text('More'));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  test('A local name conflict identifies the handle and gives a route to the settings', () {
    final update = (username: 'riley', other: 'c' * 32, at: 5, kind: NameKind.old, by: null);
    expect(nameNoticeWords(update), "@riley is still held by this device's old key. Settings › Routes says more.");
    expect(nameNoticeWords(update, who: 'Robin'), isNot(contains('Robin')));
  });

  testWidgets('A refused vouch identifies the failure and leaves no success message', (t) async {
    final buddies = _OfflineVouches();
    final friend = Buddy(username: 'robin', id: 'ab' * 16, key: 'local');
    await open(t, (context) => showChoices(context, choices: vouchChoices(context, friend, buddies: buddies)));
    await t.tap(find.text('Vouch for @robin'));
    await settle(t);
    expect(buddies.attempted, [(friend.id, true)]);
    expect(find.textContaining('Offline'), findsOneWidget);
    expect(find.textContaining('You vouched'), findsNothing);
    await close(t);
  });

  for (final denied in [false, true]) {
    testWidgets('Profile link copying reports the actual clipboard result (denied $denied)', (t) async {
      final copied = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method != 'Clipboard.setData') return null;
        if (denied) throw PlatformException(code: 'blocked');
        copied.add(call.arguments['text'] as String);
        return null;
      });
      const url = 'https://example.invalid/profile?a=1#page';
      await open(t, (context) => askOpenOwnLink(context, const OwnLink('Profile', url), 'Robin'));
      expect(find.textContaining(url), findsOneWidget);
      await t.tap(find.text('Copy the address'));
      await settle(t);
      expect(copied, [if (!denied) url]);
      expect(find.text('Copied'), denied ? findsNothing : findsOneWidget);
      if (denied) expect(find.textContaining("Couldn't copy to the clipboard"), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('Secondary click selects the whole local code for correction without submitting it', (t) async {
    final value = TextEditingController(text: '1234');
    addTearDown(value.dispose);
    final clipboard = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      if (call.method == 'Clipboard.getData') {
        clipboard.add('paste');
        return {'text': '02 8-041'};
      }
      return null;
    });
    var submitted = 0;
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: VerificationCode(
          controller: value,
          busy: false,
          invalid: false,
          onChanged: () {},
          onSubmit: () => submitted++,
        ),
      ),
      AppState(),
    );
    await t.tap(find.byKey(const ValueKey('otp-digit-2')), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await settle(t);
    expect(value.selection.textInside(value.text), '1234');
    expect(find.text('Paste'), findsOneWidget);
    await t.tap(find.text('Paste'));
    await settle(t);
    expect(clipboard, ['paste']);
    expect(value.text, '028041');
    expect(submitted, 0);
    await close(t);
  });
}
