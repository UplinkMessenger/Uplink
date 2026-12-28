// The automod (lib/automod/) end to end, on Uplink's real relays: people on three relays in one circle, each device
// reading what comes as the app does. Skipped unless UPLINK_LIVE=1 (test/live/README.md).
//
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:uplink_core/uplink_core.dart' as core show Action;
import 'package:ghost_messaging/voice/hangout.dart';

import 'circles_live_kit.dart';
import 'live_kit.dart';
import '../support/space_store.dart';

List<String> words(HangoutRoom r) => [for (final m in r.messages) m.text];

/// What a changed app sends as a message of [from]'s: past every check the app makes before sending.
Map<String, Object?> forged(Person from, String text) => {
      't': 'msg',
      ...HangoutMessage(id: 'forged-${DateTime.now().microsecondsSinceEpoch}', from: from.id, name: from.name, text: text, at: DateTime.now().millisecondsSinceEpoch).toStored(),
    };

void main() {
  setUpAll(openNetwork);

  test('slurs, hate and death threats are refused on the writer\'s device and hidden from everyone when a changed app sends them; abuse is held for the owner, let through, then seen; swearing passes', () async {
    final [owner, maya, sam] = await Person.all([('fra', 'Owner'), ('syd', 'Maya'), ('sea', 'Sam')]);
    final c = (await owner.circles.make(name: fresh('e2e automod circle')))!;
    await owner.inRoom(c);
    await maya.acceptInvite(owner.held(c), by: 'Owner');
    await sam.acceptInvite(owner.held(c), by: 'Owner');
    final o = await owner.chat(c), m = await maya.chat(c), s = await sam.chat(c);
    expect(m.automod.level, AutomodLevel.standard, reason: 'on unless the owner says otherwise');

    // Swearing on its own is let through, and so is care.
    expect(await m.send('this is fucking great, holy shit'), isTrue);
    expect(await m.send('please don\'t kill yourself, call 988'), isTrue);
    await heard(s, 'this is fucking great, holy shit');
    await heard(o, 'this is fucking great, holy shit');

    // Refused on Maya's own device, whatever way it is written.
    for (final bad in ['n1gg3r', 'you dirty k i k e', 'k\u200bi\u200bk\u200be', 'n.i.g.g.e.r', 'gas the jews!', 'kys!', '||kys||', 'i will kill you', 'imma kill u', 'hitler did nothing wrong']) {
      expect(await m.send(bad), isFalse, reason: '"$bad" sent');
    }

    // Her changed app sends them anyway: every other device hides them, and shows the owner what was blocked.
    final blocked = ['n1gg3r', 'gas the jews', 'kill yourself', 'i\'m going to kill you'];
    for (final bad in blocked) {
      maya.forge(m, forged(maya, bad));
    }
    // Targeted abuse is held for a moderator.
    expect(await m.send('you are a stupid bitch'), isTrue, reason: 'held, so sent');
    expect(m.heldOwn, isNotEmpty, reason: 'her own held message marked held for her');
    expect(await m.send('Maya, after'), isTrue);
    await heard(s, 'Maya, after');
    await heard(o, 'Maya, after');
    await grace();
    for (final r in [o, s]) {
      for (final bad in [...blocked, 'you are a stupid bitch']) {
        expect(words(r), isNot(contains(bad)), reason: '${r.name} was shown "$bad"');
      }
    }
    expect(s.reviewable, isEmpty, reason: 'Sam moderates nothing');
    final held = {for (final h in o.reviewable) h.message.text: h.verdict.action};
    for (final bad in blocked) {
      expect(held[bad], core.Action.block, reason: 'the owner is shown "$bad" as blocked');
    }
    expect(held['you are a stupid bitch'], core.Action.hold);

    // The owner lets the held one through: everyone sees it, and Maya's mark goes.
    expect(await o.approve(o.reviewable.firstWhere((h) => h.message.text == 'you are a stupid bitch')), isTrue);
    await heard(s, 'you are a stupid bitch');
    await until(() => m.heldOwn.isEmpty, () => 'Maya\'s message still marked held', within: across);

    // Someone named with hate is shown as a stand-in to everyone.
    final troll = await Person.up('ams', 'SiegHeil88');
    await troll.acceptInvite(owner.held(c), by: 'Owner');
    final t = await troll.chat(c);
    expect(await t.send('hello all'), isTrue);
    final hi = await heard(s, 'hello all');
    expect(hi.name, 'Member ${troll.id.substring(0, 4)}');
    expect((await heard(o, 'hello all')).name, isNot(contains('Heil')));
  }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 5)));

  test('the owner sets the circle\'s automod by kind; members on other relays take it, and their changed apps can\'t get past it', () async {
    final [owner, maya, sam] = await Person.all([('ewr', 'Owner'), ('nrt', 'Maya'), ('jnb', 'Sam')]);
    final c = (await owner.circles.make(name: fresh('e2e automod kinds circle')))!;
    await owner.inRoom(c);
    await maya.acceptInvite(owner.held(c), by: 'Owner');
    await sam.acceptInvite(owner.held(c), by: 'Owner');
    final o = await owner.chat(c), m = await maya.chat(c), s = await sam.chat(c);

    // A family circle: swearing blocked, threats blocked, abuse let through (the owner's choice), its own word held.
    final rules = AutomodRules.defaults.withKind('profanity', AutomodAction.block).withKind('harassment', AutomodAction.allow).copyWith(hold: ['spoilers']);
    expect(await owner.circles.setAutomod(owner.held(c), rules), isTrue);
    expect(await maya.circles.setAutomod(maya.held(c), AutomodRules.defaults), isFalse, reason: 'a member may not change it');
    await until(() => m.automod == rules && s.automod == rules, () => 'the rules never reached everyone: ${m.automod} ${s.automod}', within: across);

    expect(await m.send('what the fuck'), isFalse, reason: 'swearing blocked here');
    expect(await m.send('you are a stupid bitch'), isTrue);
    await heard(s, 'you are a stupid bitch');
    expect(await m.send('spoilers: he dies'), isTrue, reason: 'held, so sent');
    maya.forge(m, forged(maya, 'holy shit'));
    expect(await m.send('Maya, after'), isTrue);
    await heard(s, 'Maya, after');
    await heard(o, 'Maya, after');
    await grace();
    expect(words(s), isNot(contains('holy shit')));
    expect(words(s), isNot(contains('spoilers: he dies')));
    final held = {for (final h in o.reviewable) h.message.text: h.verdict.action};
    expect(held['holy shit'], core.Action.block);
    expect(held['spoilers: he dies'], core.Action.hold);
  }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 4)));
}
