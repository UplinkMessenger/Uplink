import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/circles/blend.dart' show BlendTag;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:uplink_core/uplink_core.dart' show Kept, RoomFacts, Turns;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_relay/automod/automod.dart' show AutomodRules;

/// A core of its own in memory, which takes in what a test says is kept of a space already, as an earlier version of the app
/// kept it.
class MemoryHangoutStore extends HangoutStore {
  MemoryHangoutStore([AppCore? seat]) : super(seat ?? AppCore());

  final kept = <String, String>{};

  void keepMessages(String space, List<HangoutMessage> messages) => keep(space, '_m', [for (final it in messages) it.toStored()]);
  void keepRoster(String space, Roster roster) => keep(space, '_r', roster.toJson());
  void keepVotes(String space, String json) => kept['hangout_${space}_v'] = json;
  void keepAbout(String space, String json) => kept['hangout_${space}_about'] = json;
  void keep(String space, String part, Object? json) => kept['hangout_$space$part'] = jsonEncode(json);

  @override
  Future<void> takeOld(String space) => seat.spaces.roomTakeOld(
    space: space,
    file: null,
    tail: null,
    choices: [
      for (final MapEntry(key: name, :value) in kept.entries)
        if (name.startsWith('hangout_$space')) (name: name, value: value),
    ],
  );

  @override
  Future<void> giveOld(String space) async {
    for (final Kept(:name, :value) in await seat.spaces.roomGiveOld(space)) {
      kept[name] = value;
    }
  }
}

/// What a test says an earlier version kept with the app's choices.
extension KeptBefore on AppHangoutStore {
  void keepMessages(String space, List<HangoutMessage> messages) => app.keep('hangout_${space}_m', jsonEncode([for (final it in messages) it.toStored()]));
  void keepRoster(String space, Roster roster) => app.keep('hangout_${space}_r', jsonEncode(roster.toJson()));
  void keepVotes(String space, String json) => app.keep('hangout_${space}_v', json);
}

extension StoredMessage on HangoutMessage {
  /// As it is said in the room, and with who wrote it as it is kept.
  Map<String, Object> toStored() => {
    'id': id,
    'x': extras ? summary : text,
    'at': at,
    'n': name,
    if (extras) 'w': text,
    if (files.isNotEmpty) 'a': [for (final file in files) file.toJson()..remove('u')..remove('at')],
    'st': ?sticker,
    if (voice) 'vo': 1,
    if (voice) 'wf': ?shape?.said,
    if (mentions.isNotEmpty) 'mn': [for (final it in mentions) it.toJson()],
    'pl': ?poll?.toJson(),
    if (poll?.shown ?? false) 'pw': 1,
    'pn': ?note?.toJson(),
    'ed': ?edited,
    'rp': ?reply?.toJson(),
    'th': ?thread,
    'cb': ?circle?.toJson(),
    'pr': ?paid,
    'ag': ?agent?.toJson(),
    'f': from,
  };

  HangoutMessage copyWith({String? text, List<Mention>? mentions, int? edited}) => HangoutMessage(
    id: id,
    from: from,
    name: name,
    text: text ?? this.text,
    at: at,
    files: files,
    sticker: sticker,
    voice: voice,
    shape: shape,
    mentions: mentions ?? this.mentions,
    poll: poll,
    note: note,
    edited: edited ?? this.edited,
    reply: reply,
    thread: thread,
    circle: circle,
    paid: paid,
    cards: cards,
    agent: agent,
    editable: editable,
  );
}

/// [said] of [from] as a room has it that hears it; null where it is not a message.
Future<HangoutMessage?> messageOf(Map<String, Object?> said, String from) async {
  final store = MemoryHangoutStore()..keep('any', '_m', [{...said, 'f': from}]);
  return (await store.last('any')).firstOrNull;
}

/// What a tap has a room do is done and drawn, where the room was made in `runAsync`: a step of it is in the test's own time,
/// and the next is not.
Future<void> roomSettled(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await tester.runAsync(pumpEventQueue);
  }
  await tester.pump();
}

/// What others say in a room, without a relay.
extension SaidByOthers on HangoutRoom {
  /// Its chat is this now: what was not here is said, what reads otherwise edited, and what is not among it taken away.
  Future<void> holds(List<HangoutMessage> now) async {
    await debugHear(const []);
    final here = {for (final it in messages) it.id: it}, stays = {for (final it in now) it.id};
    await debugHear([
      for (final it in messages)
        if (!stays.contains(it.id)) _away(it),
      for (final it in now)
        if (here[it.id] case final had?) ...[if (jsonEncode(had.toStored()) != jsonEncode(it.toStored())) _edit(had, it)] else (it.from, {'t': 'msg', ...it.toStored()}),
    ]);
  }

  /// [message] comes, or as it is now where it is here already.
  Future<void> says(HangoutMessage message) async {
    await debugHear(const []);
    final had = messages.where((it) => it.id == message.id).firstOrNull;
    await debugHear([had == null ? (message.from, {'t': 'msg', ...message.toStored()}) : _edit(had, message)]);
  }

  /// Its writer takes the message away again.
  Future<void> takesAway(HangoutMessage message) => debugHear([_away(message)]);

  static (String, Map<String, Object?>) _away(HangoutMessage it) => (it.from, {'t': 'del', 'id': it.id});
  static (String, Map<String, Object?>) _edit(HangoutMessage had, HangoutMessage now) => (
    now.from,
    {
      't': 'edit',
      'id': now.id,
      'x': now.text,
      'ed': max(now.edited ?? 0, (had.edited ?? had.at) + 1),
      if (now.mentions.isNotEmpty) 'mn': [for (final it in now.mentions) it.toJson()],
    },
  );

  /// [person] is here, and says so.
  Future<void> greets(HangoutPerson person) => debugHear([
    (
      person.id,
      {
        't': 'hi',
        'n': person.name,
        'u': ?person.username,
        'a': person.inVoice,
        if (person.guest) 'g': true,
        if (person.music.isNotEmpty) 'mp': person.music,
        if (person.camera || person.screen) 'pv': person.camera ? 'c' : 's',
        if (person.status.isNotEmpty) 'st': person.status,
        if (person.pictureHash.isNotEmpty) 'ph': person.pictureHash,
        'ga': ?person.game?.toJson(),
        if (!person.cosmetics.isEmpty) 'cx': person.cosmetics.toJson(),
        'cb': ?person.circle?.toJson(),
      },
    ),
  ]);

  /// Its owner puts this person out of it.
  Future<void> putsOut() => debugHear([(roster.ownerId, {'t': 'kick', 'to': me})]);

  /// The circles know this of the space now.
  void knows(RoomFacts now) {
    facts = () => now;
    tellFacts();
  }
}

/// What an app does with a roster to change it.
extension ChangedRoster on Roster {
  Roster next({List<Role>? roles, Map<String, String>? assigned, Map<String, String>? adminGrants, Set<String>? banned, Set<String>? muted, String? newcomer}) => Roster(
    owner: owner,
    version: version + 1,
    roles: roles ?? this.roles,
    assigned: assigned ?? this.assigned,
    adminGrants: adminGrants ?? this.adminGrants,
    banned: banned ?? this.banned,
    muted: muted ?? this.muted,
    newcomer: newcomer ?? this.newcomer,
  );

  /// Signed by whoever has the key [public] and signs with [sign].
  Future<Roster> signedBy(String id, Uint8List public, Future<Uint8List> Function(List<int>) sign) async {
    final whole = Roster(
      owner: owner,
      version: version,
      roles: roles,
      assigned: assigned,
      adminGrants: adminGrants,
      banned: banned,
      muted: muted,
      newcomer: newcomer,
      by: id,
      byKey: NetCrypto.hex(public),
    );
    return Roster.fromJson({...whole.toJson(), 's': NetCrypto.hex(await sign(whole.signed))})!;
  }
}

/// What the circles know of a space, as far as a test says it: whoever is in it may write, but for [but], or nobody else.
RoomFacts factsOf({
  bool open = true,
  List<String> but = const [],
  List<String> removed = const [],
  List<String> admins = const [],
  List<String> moderators = const [],
  String changedBy = '',
  AutomodRules? automod,
  BlendTag? tag,
}) => (
  open: open,
  but: but,
  removed: removed,
  admins: admins,
  moderators: moderators,
  changedBy: changedBy,
  automod: automod == null ? null : jsonEncode(automod.toJson()),
  paid: false,
  canPay: false,
  circles: const [],
  host: '',
  tag: tag == null ? null : (id: tag.id, name: tag.name, hue: tag.hue),
  outOfBlend: false,
);

/// A space's description (or its pin, or its automod's rules) as [by] signs it, in the room with this name: [body] says
/// what, and with it goes the version.
Map<String, Object> signedPaper(String kind, String room, Map<String, Object> body, NetKeys by) {
  final signed = {'c': room, ...body, 'by': by.id, 'k': NetCrypto.hex(by.public)};
  return {...signed..remove('c'), 's': NetCrypto.hex(NetCrypto.sign(by, utf8.encode('ghost-hangout $kind|${jsonEncode({'c': room, ...signed})}')))};
}

/// Words said in [room] (its `id`, `x`, `at` and `n`) with the seal of [by] on them, as an app puts it.
Map<String, Object> sealed(Map<String, Object> said, String room, NetKeys by) {
  List<int> hash(Object it) => NetCrypto.sha256(utf8.encode(jsonEncode(it)));
  List<int> named(String it) => [0, it.length, ...utf8.encode(it)];
  final frame = {for (final name in const ['at', 'id', 'n', 'th']) name: ?said[name]};
  final signed = [...utf8.encode('uplink-space msg v1\n'), ...named(room), ...named(by.id), ...hash(frame), ...hash({'mn': const [], 'w': said['x']})];
  return {...said, 'sl': base64.encode([...by.public, ...NetCrypto.sign(by, signed)])};
}
