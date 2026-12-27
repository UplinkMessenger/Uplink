/// SMS spaces: a circle's texting space that people without the app are in by text.
///
/// **Whose phone.** One member's Android phone, the phone's texting app being this one, carries the space to the
/// people who are in it by text: its "texter", named in the space's own entry of the circle's manifest
/// (`CircleSpace.extra['sms'] = {'by': <their id>}`), so every member sees that it is an SMS space and whose phone texts
/// for it. An older build keeps the field unread and shows a texting space.
///
/// **Who is texted** is kept on the texter's phone alone (`sms_space_<seed>`: each person's number and name, and the
/// newest of their texts already brought in): their numbers are never put in the manifest or said to the circle.
///
/// **What goes.** Every message written in the space is texted from the texter's phone to each person by text, as
/// "Name: words" (a file or sticker as words saying so); what each of them texts back comes into the space as
/// "📱 Name: words", written by the texter's app. A text of only STOP takes the person out, and they are told so. The
/// texts are on the texter's plan, as any texts they send.
///
/// The texter's app must be running for texts to go and come (it is kept connected to its circles' spaces).
///
/// **Members with a number are in it by themselves**. The texter's phone asks each member's device that comes into
/// the space (`sms?`,
/// with a key made for this run); a device whose number is linked (Settings › Me › Number) answers with it, sealed to
/// that key alone (`sms#`), so no other member, and not the relay, ever reads it. A device answers only the phone the
/// circle names as the space's texter. Each is then texted as anyone added by hand is, and never their own messages.
/// STOP takes them out and keeps them out; taken out by the texter, they stay out too, until added again by hand.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as rust;
import '../app_core.dart';
import '../app_state.dart';
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import '../sms.dart';
import '../voice/channels.dart';
import '../voice/hangout.dart';
import '../voice/voice.dart';
import 'circles.dart';

/// Someone in an SMS space by text.
@immutable
class TextedPerson {
  const TextedPerson({required this.number, required this.name, this.seen = 0, this.member});
  final String number;
  final String name;

  /// The member they are, where their own device said their number: their messages in the space are not texted to them.
  final String? member;

  /// When their newest text already brought into the space was sent (ms since 1970): nothing older comes in twice.
  final int seen;

  /// The same person, with their newest text brought in dated [at].
  TextedPerson withSeen(int at) => TextedPerson(number: number, name: name, seen: at, member: member);

  Map<String, Object> toJson() => (jsonDecode(rust.spaceTextEntry((number: number, name: name, seen: seen, member: member))) as Map).cast<String, Object>();

  static TextedPerson? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final member = rust.spaceTextMember(jsonEncode(j));
      return member == null ? null : _person(member);
    } on JsonUnsupportedObjectError {
      return null;
    }
  }
}

/// The mark a message brought in from a text starts with: never texted back out.
const textedMark = '📱 ';

/// Whether [space] is an SMS space, and whose phone texts for it.
String? smsTexterOf(CircleSpace space) => space.said.texter;

/// What a message in the space is texted as: "Name: words", a file or sticker said in words.
rust.TextLine _line(HangoutMessage m) =>
    (author: m.from, at: m.at, name: m.name, text: m.text, sticker: m.sticker != null, files: [for (final f in m.files) f.name], voice: m.voice);
TextedPerson _person(rust.TextMember p) => TextedPerson(number: p.number, name: p.name, seen: p.seen, member: p.member);
String textFor(HangoutMessage m) => rust.spaceTextBody(_line(m));
bool textsOut(HangoutMessage m) => rust.spaceTextOut(_line(m));
String broughtIn(String name, String body) => rust.spaceTextIn(name, body);
bool isStop(String body) => rust.spaceTextStop(body);

@visibleForTesting
Map<String, Object>? numberAnswer(String theirs, String number, String name) {
  final answer = rust.spaceTextAnswer(theirs: theirs, number: number, name: name);
  return answer == null ? null : (jsonDecode(answer) as Map).cast<String, Object>();
}

@visibleForTesting
({String number, String name})? openNumberAnswer(NetKeys keys, Map<String, dynamic> said) {
  final opened = rust.spaceTextOpen(keys.scalar, jsonEncode(said));
  return opened == null ? null : (number: opened.number, name: opened.name);
}

class SmsSpaces extends ChangeNotifier {
  SmsSpaces._();
  static final SmsSpaces instance = SmsSpaces._();
  AppState? _app;
  StreamSubscription<int>? _sub;
  final _rooms = <String, HangoutRoom>{};
  String? get me => Circles.instance.signer?.id;
  rust.Core? _core;
  rust.CorePart? _part;

  void start(AppState app) {
    if (_app != null) return;
    _app = app;
    _core = AppCore.of(app).running;
    _core!.add(
      _part = rust.CorePart(
        kept: app.withPrefix('sms_space_'),
        under: const ['sms_space_'],
        keep: (name, value) {
          app.set(name, value);
          notifyListeners();
        },
        begin: (_) {},
      ),
    );
    _sub = Sms.instance.changes.stream.listen((t) => unawaited(_changed(t)));
    Circles.instance.addListener(_hold);
    _hold();
  }

  @visibleForTesting
  void reset() {
    _sub?.cancel();
    Circles.instance.removeListener(_hold);
    if (_part case final p?) _core?.remove(p);
    _core?.spaceTextEnd().ignore();
    _core = null;
    _part = null;
    _app = null;
    _setRooms(const []);
    _threads.clear();
    _asked.clear();
    _answered.clear();
  }

  List<VoiceChannel> get mine {
    final rows = [for (final c in Circles.instance.all) for (final s in c.spaces) (c, s)];
    final mine = rust.spaceTextMine(me, [for (final (_, s) in rows) (seed: s.seed, texter: smsTexterOf(s))]);
    return [for (final i in mine) rows[i].$1.channelOf(rows[i].$2)];
  }

  void _hold() {
    if (_core != null) _setRooms(mine);
  }

  void _setRooms(List<VoiceChannel> channels) {
    final plan = rust.spaceTextHold(_rooms.keys.toList(), [for (final c in channels) c.seed]);
    for (final seed in plan.release) {
      final room = _rooms.remove(seed)!;
      unawaited(Voice.instance.release(room.channel));
    }
    for (final index in plan.open) {
      final c = channels[index];
      final room = Voice.instance.hangoutFor(c);
      if (room == null) continue;
      _rooms[c.seed] = room;
      unawaited(Voice.instance.hold(c));
    }
  }

  rust.TextSpace _space(VoiceChannel c, [String? id]) {
    final circle = Circles.instance.circleOf(c);
    final s = circle?.space(c.seed);
    return (seed: c.seed, name: c.name, circle: circle?.name, me: id ?? me ?? '', texter: s == null ? null : smsTexterOf(s));
  }

  rust.TextRoster _list(String seed) {
    final keys = rust.spaceTextKeys(seed);
    return rust.spaceTextPeople(_app?.choice(keys.people, '[]') ?? '[]', _app?.choice(keys.stopped, '[]') ?? '[]');
  }
  List<TextedPerson> people(String seed) => _list(seed).people.map(_person).toList();
  Set<String> stopped(String seed) => _list(seed).stopped.toSet();

  Future<bool> add(VoiceChannel space, String name, String number, {String? member}) async {
    final owner = _core;
    if (owner == null) return false;
    final actions = await owner.spaceTextAdd(space: _space(space), name: name, number: number, member: member);
    if (actions == null || !identical(_core, owner)) return false;
    await _do(owner, space, actions);
    return true;
  }

  Future<void> remove(VoiceChannel space, String number, {bool tell = true}) async {
    final owner = _core;
    if (owner == null) return;
    final actions = await owner.spaceTextRemove(space: _space(space), number: number, tell: tell);
    await _do(owner, space, actions);
  }

  // Synchronous fixtures for the older interface. A running room uses the core's per-run register.
  final _asked = <String, Set<String>>{}, _answered = <String, Set<String>>{};
  static const mostByThemselves = 20;
  @visibleForTesting
  Set<String> askedIn(String seed) => _asked.putIfAbsent(seed, () => {});
  @visibleForTesting
  bool takesAnswer(String seed, String member) {
    final answered = _answered.putIfAbsent(seed, () => {});
    if (!rust.spaceTextCanTake(askedIn(seed).contains(member), answered.contains(member))) return false;
    return answered.add(member);
  }
  @visibleForTesting
  static List<TextedPerson>? makeRoomFor(List<TextedPerson> list, Set<String> stopped, String member, String number) => rust
      .spaceTextRoom(
        roster: (people: [for (final p in list) (number: p.number, name: p.name, seen: p.seen, member: p.member)], stopped: stopped.toList()),
        id: member,
        number: number,
      )
      ?.map(_person)
      .toList();

  void roomChanged(HangoutRoom room) {
    final owner = _core;
    if (owner == null) return;
    unawaited(
      owner.spaceTextAsk(_space(room.channel, room.me), room.present.keys.toList()).then((signals) {
        if (!identical(owner, _core)) return;
        for (final signal in signals) {
          room.signal((jsonDecode(signal) as Map).cast<String, dynamic>());
        }
      }),
    );
  }

  void signal(HangoutRoom room, String from, Map<String, dynamic> said) {
    final owner = _core;
    if (owner == null) return;
    final mine = Me.instance;
    unawaited(
      owner
          .spaceTextSignal((
            space: _space(room.channel, room.me),
            from: from,
            said: jsonEncode(said),
            own: mine.number,
            name: mine.displayName,
            username: mine.username ?? '',
            fallback: Voice.instance.nameOf(from),
          ))
          .then((actions) async {
            if (actions != null) await _do(owner, room.channel, actions, room);
          }),
    );
  }

  void heard(HangoutRoom room, List<HangoutMessage> fresh) {
    final owner = _core;
    if (owner == null) return;
    unawaited(
      owner.spaceTextForward(_space(room.channel, room.me), fresh.map(_line).toList()).then((jobs) {
        for (final job in jobs) {
          unawaited(_send(owner, job));
        }
      }),
    );
  }

  Future<void> _do(rust.Core owner, VoiceChannel space, rust.TextActions actions, [HangoutRoom? room]) async {
    for (final step in actions.steps) {
      if (!identical(owner, _core)) return;
      switch (step.route) {
        case rust.TextRoute.sms:
          await _send(owner, step);
        case rust.TextRoute.post:
          (room ?? Voice.instance.hangoutFor(space))?.send(step.body);
        case rust.TextRoute.signal:
          (room ?? Voice.instance.hangoutFor(space))?.signal((jsonDecode(step.body) as Map).cast<String, dynamic>());
      }
    }
  }

  Future<void> _send(rust.Core owner, rust.TextStep step) async {
    for (final to in step.to) {
      if (!identical(owner, _core)) return;
      try {
        await Sms.instance.send(to, step.body);
      } catch (_) {
        // A carrier failure for one person does not stop the remaining texts.
      }
    }
  }

  final _threads = <String, int>{};
  Future<int?> _threadOf(String number) async {
    if (_threads[number] case final had?) return had;
    try {
      return _threads[number] = await Sms.instance.threadFor([number]);
    } catch (_) {
      return null;
    }
  }

  Future<void> _changed(int thread) async {
    final owner = _core;
    if (owner == null) return;
    for (final c in mine) {
      for (final p in people(c.seed)) {
        final t = await _threadOf(p.number);
        if (t == null) continue;
        final limit = rust.spaceTextInbox(t, thread);
        if (limit == null) continue;
        List<Message> got;
        try {
          got = await Sms.instance.messages(t, limit: limit);
        } catch (_) {
          continue;
        }
        if (!identical(owner, _core)) return;
        final actions = await owner.spaceTextReceive(
          space: _space(c),
          number: p.number,
          got: [for (final m in got) (at: m.date.millisecondsSinceEpoch, body: m.body, outgoing: m.outgoing)],
        );
        if (actions != null) await _do(owner, c, actions);
      }
    }
  }
}
