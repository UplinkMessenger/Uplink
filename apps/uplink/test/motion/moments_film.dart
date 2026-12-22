// The key moments, on film: the ones a person waits for.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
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
}
