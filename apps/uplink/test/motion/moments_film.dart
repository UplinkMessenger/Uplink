// The key moments, on film: the ones a person waits for.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/souls/souls_send.dart';
import 'package:ghost_messaging/ui/common.dart' show push;
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/call_float.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/ui/shop/shop_page.dart';
import 'package:ghost_messaging/ui/souls_send.dart';
import 'package:ghost_messaging/ui/voice_screen.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/rtc.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../studio/fixtures.dart';
import '../support/spotify_stand_ins.dart' as spotify;
import 'film.dart';

/// Calls that go nowhere: the call is come into at once, and the friend answers when the film says.
class _Calls extends FriendCalls {
  final hub = spotify.FakeHub();
  late VoiceSession me, other;

  @override
  Future<bool> call(Buddy buddy, {bool video = false, Future<void> Function(VoiceChannel c, bool video)? join}) async {
    await into(buddy);
    rung.value = (buddy: buddy, channel: me.channel, video: video, ringing: true);
    return true;
  }

  Future<void> into(Buddy buddy) async {
    final c = FriendCalls.channelWith('me-id', buddy.id, buddy.shown);
    me = VoiceSession(channel: c, route: spotify.FakeRoute(hub, 'me-id'), media: spotify.FakeMedia(), name: 'Jordan Lee');
    other = VoiceSession(channel: c, route: spotify.FakeRoute(hub, buddy.id), media: spotify.FakeMedia(), name: buddy.shown, username: buddy.username);
    await me.join();
    Voice.instance.session = me;
    me.addListener(() => me.members.isEmpty ? null : joined(c));
  }

  void over() {
    Voice.instance.session = null;
    rung.value = null;
    // Not waited for: the test's clock stands still, and what they wait for never comes.
    unawaited(me.leave());
    unawaited(other.leave());
  }
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());

  film('call-friend', 'A friend carried from their chat into the call', (f) async {
    final maya = Buddy(username: 'mayachen', id: 'maya', key: '', name: names[0], picture: base64Encode(studioFace(0)!));
    Buddies.instance.all = [maya];
    final calls = _Calls(), before = FriendCalls.instance, was = data.phone.rows.first['people'];
    FriendCalls.instance = calls;
    data.phone.rows.first['people'] = [{...person(0), 'address': '@mayachen'}];
    addTearDown(() {
      FriendCalls.instance = before;
      Buddies.instance.all = [];
      data.phone.rows.first['people'] = was;
    });
    await f.open();
    await f.tester.tap(find.text(names[0]).first);
    await f.rest();
    f.place(const Offset(900, 300));
    await f.shoot('call-friend', const Rect.fromLTWH(380, 0, 800, 760), () async {
      await f.roll(240);
      await f.click(find.byKey(const ValueKey('call-friend')), ms: 340);
      await f.real(120);
      await f.roll(3400);
      await f.tester.runAsync(() async {
        await calls.other.join();
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await f.roll(1600);
    });
    calls.over();
  }, () => data);

  film('call-float', 'A video call shrinking into the small picture, and growing back', (f) async {
    final maya = Buddy(username: 'mayachen', id: 'maya', key: '', name: names[0], picture: base64Encode(studioFace(0)!));
    Buddies.instance.all = [maya];
    final v = Voice.instance;
    final s = VoiceSession(channel: FriendCalls.channelWith('me-id', maya.id, maya.shown), route: spotify.FakeRoute(spotify.FakeHub(), 'me-id'), media: spotify.FakeMedia(), name: 'Jordan Lee');
    s.members[maya.id] = VoiceMember(maya.id, name: maya.shown, username: maya.username, video: true);
    final face = MemoryImage(studioFace(0)!);
    // What her camera would show: the light of a room, and her in it.
    StreamView.debugPicture = (_) => DecoratedBox(decoration: BoxDecoration(image: DecorationImage(image: face, fit: BoxFit.cover)), child: const SizedBox.expand());
    v.media = RtcMedia()..remote.value = {maya.id: _Stream('maya-camera')};
    v.session = s;
    addTearDown(() {
      StreamView.debugPicture = null;
      Buddies.instance.all = [];
    });
    await f.open();
    await f.tester.runAsync(() => precacheImage(face, f.tester.element(find.byType(AppShell))));
    final shell = f.tester.state<AppShellState>(find.byType(AppShell));
    await f.tester.tap(find.text(names[1]).first);
    await f.rest();
    shell.go('voice');
    await f.rest();
    f.place(const Offset(700, 420));
    await f.shoot('call-float', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(500);
      shell.close();
      await f.roll(1900);
      shell.go('voice');
      await f.roll(1500);
    });
    v.session = null;
    v.media = null;
  }, () => data);

  film('float-closed', 'The small picture closed: it goes into the button that brings it back, and comes back', (f) async {
    final maya = Buddy(username: 'mayachen', id: 'maya', key: '', name: names[0], picture: base64Encode(studioFace(0)!));
    Buddies.instance.all = [maya];
    final v = Voice.instance;
    final s = VoiceSession(channel: FriendCalls.channelWith('me-id', maya.id, maya.shown), route: spotify.FakeRoute(spotify.FakeHub(), 'me-id'), media: spotify.FakeMedia(), name: 'Jordan Lee');
    s.members[maya.id] = VoiceMember(maya.id, name: maya.shown, username: maya.username, video: true);
    final face = MemoryImage(studioFace(0)!);
    // What her camera would show: the light of a room, and her in it.
    StreamView.debugPicture = (_) => DecoratedBox(decoration: BoxDecoration(image: DecorationImage(image: face, fit: BoxFit.cover)), child: const SizedBox.expand());
    v.media = RtcMedia()..remote.value = {maya.id: _Stream('maya-camera')};
    v.session = s;
    addTearDown(() {
      StreamView.debugPicture = null;
      Buddies.instance.all = [];
    });
    await f.open();
    await f.tester.runAsync(() => precacheImage(face, f.tester.element(find.byType(AppShell))));
    final shell = f.tester.state<AppShellState>(find.byType(AppShell));
    await f.tester.tap(find.text(names[1]).first);
    await f.rest();
    shell.go('voice');
    await f.rest();
    shell.close();
    await f.rest();
    f.place(const Offset(700, 420));
    await f.shoot('float-closed', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(200);
      await f.moveTo(f.tester.getCenter(find.byKey(const ValueKey('call-float-tile'))), ms: 380);
      await f.roll(260);
      await f.click(find.bySemanticsLabel(FloatWords.close).last, ms: 260);
      await f.roll(1300);
      await f.click(find.byKey(const ValueKey('call-banner-pop-out')), ms: 480);
      await f.roll(1200);
    });
    v.session = null;
    v.media = null;
  }, () => data);

  film('call-door', 'A call opening out of the button that joins it, and closing into the one that ends it', (f) async {
    final v = Voice.instance, c = data.circle.channels.firstWhere((c) => c.hasVoice);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    void said() => v.notifyListeners();
    final s = VoiceSession(channel: c, route: spotify.FakeRoute(spotify.FakeHub(), 'me-id'), media: spotify.FakeMedia(), name: 'Jordan Lee');
    for (final i in [0, 1]) {
      s.members['p$i'] = VoiceMember('p$i', name: names[i]);
    }
    Buddies.instance.all = [for (final i in [0, 1]) Buddy(username: 'friend$i', id: 'p$i', key: '', name: names[i], picture: base64Encode(studioFace(i)!))];
    addTearDown(() {
      v.session = null;
      v.joining = null;
      Buddies.instance.all = [];
    });
    await f.open();
    final shell = f.tester.state<AppShellState>(find.byType(AppShell));
    shell.openSpace(c);
    await f.rest();
    await f.tester.runAsync(s.join);
    await f.rest();
    f.place(const Offset(760, 420));
    await f.shoot('call-door', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(240);
      await f.moveTo(f.tester.getCenter(find.text('Join voice').first), ms: 400);
      v.joining = c;
      await f.press();
      said();
      await f.roll(420);
      v.joining = null;
      v.session = s;
      said();
      await f.roll(1700);
      await f.moveTo(f.tester.getCenter(find.bySemanticsLabel('Leave').last), ms: 460);
      await f.press();
      v.session = null;
      said();
      await f.roll(1500);
    });
    // Not waited for: the test's clock stands still, and what it waits for never comes.
    unawaited(s.leave());
  }, () => data);

  film('through', 'Out of the world the account is made in, into the app', (f) async {
    final outside = ValueNotifier(true);
    await f.open(
      screen: ValueListenableBuilder(
        valueListenable: outside,
        builder: (context, still, _) => Through(outside: still, child: still ? StandaloneWelcome(onDone: () {}) : const AppShell()),
      ),
    );
    await f.rest();
    await f.shoot('through', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(900);
      outside.value = false;
      await f.roll(1900);
    });
  }, () => data);

  film('money-sent', 'Stardust seen to go from Send into its card in the chat', (f) async {
    final maya = Buddy(username: 'mayachen', id: 'maya', key: '', name: names[0], picture: base64Encode(studioFace(0)!), state: 'yes');
    Buddies.instance.all = [maya];
    final was = data.phone.rows.first['people'], n = Me.instance.soulsNow, had = SoulsReceipts.instance;
    final receipts = SoulsReceipts.instance = _Receipts()..so = true;
    data.phone.rows.first['people'] = [{...person(0), 'address': '@mayachen'}];
    addTearDown(() {
      Buddies.instance.all = [];
      SoulsReceipts.instance = had;
      data.phone.rows.first['people'] = was;
    });
    n(340);
    await f.open();
    await f.tester.tap(find.text(names[0]).first);
    await f.rest();
    unawaited(push<void>(f.tester.element(find.byKey(const ValueKey('call-friend'))), (_) => SendSoulsScreen(
      to: 'maya',
      name: names[0],
      api: _Souls(),
      receipts: receipts,
      write: (words) async {
        final thread = data.phone.rows.first['id']! as int, now = DateTime.now().millisecondsSinceEpoch;
        data.phone.history[thread] = <Map<String, Object?>>[
          {'id': now, 'kind': 'sms', 'address': '', 'body': words, 'date': now, 'outgoing': true, 'state': 'delivered'},
          ...?data.phone.history[thread],
        ];
        Sms.instance.changes.add(thread);
        return true;
      },
    )));
    await f.rest();
    await f.tester.enterText(find.byType(EditableText).at(f.tester.widgetList(find.byType(EditableText)).length - 2), '20');
    await f.tester.enterText(find.byType(EditableText).last, 'Thanks for the crop');
    await f.rest();
    f.place(const Offset(700, 560));
    await f.shoot('money-sent', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(200);
      await f.click(find.byKey(const ValueKey('send-souls-send')), ms: 300);
      await f.roll(700);
      await f.click(find.text('Send 20 stardust').last, ms: 340);
      await f.real(120);
      await f.roll(3400);
    });
  }, () => data);

  film('circle-joined', 'A circle carried from its invite to its place on the rail, and what it holds coming up', (f) async {
    await f.open();
    final circle = Circle(
      seed: 'c7' * 32,
      owner: data.circle.owner,
      manifest: CircleManifest(
        owner: data.circle.owner,
        version: 1,
        name: 'Harbour Studio',
        hue: 'teal',
        icon: 'compass',
        spaces: [
          for (final (i, n) in const ['Welcome', 'Announcements', 'Moodboards', 'Critique', 'Type nerds', 'Work in progress', 'Studio floor', 'Late shift'].indexed)
            CircleSpace(seed: 'c$i' * 32, name: n, kind: i > 5 ? SpaceKind.voice : SpaceKind.text, order: i, section: i < 2 ? 'Start here' : i < 6 ? 'Work' : 'Voice'),
        ],
      ),
    );
    addTearDown(() => Circles.instance.leave(circle));
    f.place(const Offset(820, 330));
    await f.shoot('circle-joined', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(200);
      Circles.instance.offer(circle, from: 'Maya Chen');
      await f.roll(1100);
      await f.click(find.byKey(const ValueKey('circle-invite-banner-join')), ms: 420);
      await f.real(120);
      await f.roll(2600);
    });
  }, () => data);

  film('shop-bought', 'Stardust out of the balance and into what it buys, which lights up as it lands', (f) async {
    final was = StardustV2.instance, me = Me.instance;
    StardustV2.instance = _Ledger();
    me.hear({'dir': 'souls', 'n': 8400, 'owned': const <String>[]});
    addTearDown(() {
      StardustV2.instance = was;
      me.forgetOwned();
      me.seedSouls(0);
    });
    await f.open();
    f.tester.state<AppShellState>(find.byType(AppShell)).show(const ShopPage());
    await f.rest();
    final card = find.byKey(const ValueKey('d:lotus'));
    final buy = find.descendant(of: card, matching: find.byKey(const ValueKey('shop-buy-lotus')));
    f.place(const Offset(640, 700));
    await f.shoot('shop-bought', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(200);
      await f.click(buy.evaluate().isEmpty ? find.descendant(of: card, matching: find.text('Buy')) : buy, ms: 340);
      await f.roll(520);
      await f.click(find.text('Buy').last, ms: 320);
      await f.real(120);
      await f.roll(2600);
    });
  }, () => data);
}

/// Everything asked for is had at once.
class _Ledger extends StardustV2 {
  _Ledger() : super(api: () => throw StateError('offline'));
  @override
  bool get on => true;
  @override
  Future<StardustSpent> buy(String item, int price) async {
    final me = Me.instance;
    me.hear({'dir': 'souls', 'n': me.souls - price, 'owned': [...me.owned, item]});
    return const StardustSpent(state: 'done');
  }
}

class _Receipts extends SoulsReceipts {
  bool so = false;
  @override
  SoulsCardState stateOf(SoulsCard card, {required String from, required String to}) => so ? SoulsCardState.confirmed : SoulsCardState.unknown;
  @override
  Future<bool> check(SoulsCard card, {required String from, required String to, SoulsApi? api}) async => so;
  @override
  void keep(SoulsReceipt r) {}
}

class _Souls extends SoulsApi {
  _Souls() : super(hubUrl: 'https://nowhere.test', signer: null);
  @override
  Future<({SoulsReceipt receipt, int n})> send({required String to, required int souls, required String id}) async =>
      (receipt: SoulsReceipt(id: id, from: 'me', to: to, souls: souls, at: 1), n: 320);
}

class _Stream implements MediaStream {
  _Stream(this.id);
  @override
  final String id;
  @override
  String get ownerTag => 'film';
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
