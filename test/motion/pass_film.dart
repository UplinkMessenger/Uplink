// Stardust for Two on film: the pass opened from Friends and its link copied, and the page of somebody who was invited.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/links.dart';
import 'package:ghost_messaging/friends/pending_add_link.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/common/common.dart' show push;
import 'package:ghost_messaging/ui/people/referral_page.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/wallet/stardust_pass.dart';

import '../studio/fixtures.dart';
import 'film.dart';

const _amounts = {'join': 50, 'phone': 500, 'active': 200, 'days': 15, 'within': 90};

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());

  /// The relay's answers about invites, for as long as the film lasts.
  Future<void> relay(Film f, Map<String, dynamic> Function(Map asked) answer) async {
    f.tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    await f.tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'jordan'), ValueNotifier(0), () => null));
    Me.instance.asking = (what) async => {'dir': 'referral', 'amounts': _amounts, ...answer(what)};
    addTearDown(() => Me.instance.asking = null);
  }

  film('pass', 'Stardust for Two: opened from Friends, its link copied, and light on its foil', (f) async {
    await relay(f, (_) => {'code': 'K7PQ2MXR', 'friends': const [], 'earned': 50, 'locked': 200});
    await f.open();
    f.tester.state<AppShellState>(find.byType(AppShell)).go('contacts');
    await f.rest();
    final open = find.byKey(const ValueKey('invite-card-open'));
    await f.tester.ensureVisible(open.first);
    await f.rest();
    f.place(const Offset(640, 560));
    await f.shoot('pass', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(200);
      await f.click(open, ms: 340);
      await f.roll(2000);
      await f.click(find.byKey(const ValueKey('referral-copy')), ms: 420);
      await f.roll(3000);
      final pass = f.tester.getRect(find.byType(StardustPass).last);
      await f.moveTo(pass.topLeft + const Offset(60, 40), ms: 500);
      await f.moveTo(pass.topRight + const Offset(-50, 70), ms: 900);
      await f.moveTo(pass.bottomCenter + const Offset(0, 60), ms: 500);
      await f.roll(300);
    });
  }, () => data);

  film('pass-claimed', 'A friend’s code used: what it is worth goes to them', (f) async {
    await relay(f, (asked) => asked['dir'] == 'referral-claim' ? {'code': 'ABCD2345', 'by': 'mayachen', 'claimed': true, 'friends': const []} : {'code': 'ABCD2345', 'canClaim': true, 'friends': const []});
    await f.open();
    await f.rest();
    push<void>(f.tester.element(find.byType(AppShell)), (_) => const ReferralPage(initialCode: 'K7PQ2MXR'));
    await f.rest();
    f.place(const Offset(760, 640));
    await f.shoot('pass-claimed', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(200);
      await f.click(find.byKey(const ValueKey('referral-enter-go')), ms: 380);
      await f.real(60);
      await f.roll(2600);
    });
  }, () => data);

  film('pass-invited', 'Uplink opened by a friend’s invite', (f) async {
    const phone = Size(412, 780);
    await f.tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
    addTearDown(PendingAddLink.take);
    await f.open(size: phone, platform: 'mobile', screen: StandaloneWelcome(onDone: () {}));
    await f.rest();
    await f.shoot('pass-invited', Offset.zero & phone, () async {
      await f.roll(300);
      await DeskLinks.opened('ghostmsg://add/mayachen?ref=K7PQ2MXR#0123456789abcdef0123456789abcdef');
      await f.roll(2600);
    });
  }, () => data);
}
