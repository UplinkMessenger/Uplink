import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/discord_clone/cloner.dart';
import 'package:ghost_messaging/discord_clone/mapping.dart';
import 'package:uplink_crypto/crypto.dart';
import 'circle_records.dart';

// Stand-ins for the Discord cloner's ends (lib/discord_clone/cloner.dart): a Discord helper answering `clone_layout`
// and `clone_messages` as native/bridges/discord/clone.go does, from a made-up server, and the person's circles.

String permBits(List<int> places) => places.fold(BigInt.zero, (BigInt b, p) => b | (BigInt.one << p)).toString();

/// A day's milliseconds, and the made-up server's "now".
const day = 24 * 60 * 60 * 1000;
final cloneNow = DateTime.utc(2026, 12, 13, 12);

/// A server of four channels and one thread, with a private one.
Map<String, Object?> fakeServer() => {
      'id': '100',
      'name': 'Ghost Club',
      'icon': 'https://cdn.discordapp.com/icons/100/a.png',
      'roles': [
        {'id': '100', 'name': '@everyone', 'position': 0, 'everyone': true, 'permissions': permBits([DiscordPerm.viewChannel, DiscordPerm.sendMessages, DiscordPerm.connect])},
        {'id': '1', 'name': 'Admin', 'position': 2, 'color': 0xe91e63, 'permissions': permBits([DiscordPerm.administrator])},
        {'id': '2', 'name': 'Mods', 'position': 1, 'color': 0x3498db, 'permissions': permBits([DiscordPerm.manageChannels, DiscordPerm.kick])},
      ],
      'channels': [
        {'id': 'cat', 'name': 'Text Channels', 'type': 'category', 'position': 0},
        {'id': 'general', 'name': 'general', 'type': 'text', 'position': 0, 'parent': 'cat', 'chat': 'general', 'topic': 'Say hi.'},
        {'id': 'news', 'name': 'news', 'type': 'announce', 'position': 1, 'parent': 'cat', 'chat': 'news'},
        {'id': 'art', 'name': 'art', 'type': 'text', 'position': 2, 'parent': 'cat', 'chat': 'art'},
        {'id': 'staff', 'name': 'staff', 'type': 'text', 'position': 3, 'parent': 'cat', 'chat': 'staff', 'private': true},
        {'id': 'lounge', 'name': 'Lounge', 'type': 'voice', 'position': 0, 'chat': 'lounge'},
        {'id': 'th', 'name': 'Show your art', 'type': 'thread', 'parent': 'art', 'chat': 'th'},
      ],
    };

Map<String, Object?> fakeMessage(String id, int at, String text, {String who = 'u1', String? replyTo, List<Map<String, Object?>> files = const [], List<Map<String, Object?>> reactions = const [], bool pinned = false}) => {
      'id': id,
      'ts': at,
      'author': {'id': who, 'name': who == 'u1' ? 'Wumpus' : 'Nelly', 'handle': who == 'u1' ? 'wumpus' : 'nelly', 'avatar': 'https://cdn.discordapp.com/avatars/$who/a.png'},
      'text': text,
      'reply_to': ?replyTo,
      if (replyTo != null) 'reply': {'from': 'u1', 'name': 'Wumpus', 'text': 'the first'},
      'attachments': files,
      'reactions': reactions,
      if (pinned) 'pinned': true,
    };

/// The helper: each chat's messages, newest first as Discord pages them, [pageSize] a page.
class FakeCloneHelper implements CloneHelper {
  FakeCloneHelper({this.signedIn = true, Map<String, List<Map<String, Object?>>>? chats, this.pageSize = 2, this.failChat}) : chats = chats ?? defaultChats();

  bool signedIn;
  final Map<String, List<Map<String, Object?>>> chats;
  final int pageSize;

  /// A chat whose pages fail: one channel's failure.
  final String? failChat;

  final waitsOut = StreamController<Map<String, Object?>>.broadcast();
  final asked = <String>[];
  final downloads = <String>[];

  /// Where set, each page waits on it first (a test stopping mid-way): only [holdOn]'s pages after its first, where
  /// that is set.
  Completer<void>? hold;
  String? holdOn;

  /// Completes when the fake first pauses a page request.
  final pageHeld = Completer<void>();

  static Map<String, List<Map<String, Object?>>> defaultChats() {
    final t = cloneNow.millisecondsSinceEpoch;
    return {
      'general': [
        fakeMessage('g1', t - 40 * day, 'from long ago'),
        fakeMessage('g2', t - 3 * day, 'the first'),
        fakeMessage('g3', t - 2 * day, 'a reply', who: 'u2', replyTo: 'g2', reactions: [{'emoji': '👍', 'count': 3}]),
        fakeMessage('g4', t - 2 * day + 1000, 'a picture', files: [{'name': 'cat.png', 'mime': 'image/png', 'size': 1200, 'width': 4, 'height': 4, 'pointer': {'url': 'https://cdn.discordapp.com/attachments/1/cat.png'}}]),
        fakeMessage('g5', t - day, 'a big file', files: [{'name': 'film.mov', 'mime': 'video/quicktime', 'size': 900 << 20, 'pointer': {'url': 'https://cdn.discordapp.com/attachments/1/film.mov'}}], pinned: true),
        fakeMessage('g6', t - day + 5000, 'i will kill you', who: 'u2'),
      ],
      'news': [fakeMessage('n1', t - day, 'news')],
      'art': [fakeMessage('a1', t - 5 * day, 'art')],
      'th': [fakeMessage('t1', t - 4 * day, 'in the thread')],
      'lounge': [],
    };
  }

  @override
  bool get ready => signedIn;

  @override
  List<({String id, String name, String? icon})> get servers => [(id: '100', name: 'Ghost Club', icon: null), (id: '200', name: 'Other server', icon: null)];

  @override
  Future<Map<String, Object?>> layout(String server) async {
    asked.add('layout $server');
    return fakeServer();
  }

  @override
  Future<({List<Map<String, Object?>> messages, bool more, String next})> page(String chat, {int? after, int? before, String? cursor}) async {
    asked.add('page $chat ${cursor ?? ''}');
    if (hold != null && (holdOn == null || (holdOn == chat && cursor != null))) {
      if (!pageHeld.isCompleted) pageHeld.complete();
      await hold!.future;
    }
    if (chat == failChat) throw StateError('Discord said 50001: Missing Access');
    if (chat == 'general' && cursor == null) waitsOut.add({'seconds': 1.5, 'channel': 'general'});
    final all = [...?chats[chat]]..sort((a, b) => (b['ts'] as int).compareTo(a['ts'] as int));
    final older = [
      for (final m in all)
        if ((cursor == null || (m['id'] as String).compareTo(cursor) < 0) && (before == null || (m['ts'] as int) < before)) m,
    ];
    final page = older.take(pageSize).toList();
    final kept = [for (final m in page) if (after == null || (m['ts'] as int) >= after) m];
    final more = older.length > pageSize && kept.length == page.length;
    return (messages: kept.reversed.toList(), more: more, next: page.isEmpty ? '' : page.last['id'] as String);
  }

  @override
  Future<void> download(Map<String, Object?> pointer, String path) async {
    downloads.add('${pointer['url']}');
    await File(path).writeAsBytes(Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, ...List.filled(32, 7)]));
  }

  @override
  Stream<Map<String, Object?>> get waits => waitsOut.stream;
}

class FakeCloneCircles implements CloneCircles {
  Circle? circle;
  final topics = <String, String>{};
  bool refuseMake = false;

  @override
  Future<Circle?> make({required String name, String? picture, required List<CircleSpace> spaces, required Map<String, Object?> extra}) async {
    if (refuseMake) return null;
    const owner = '02aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    return circle = Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: owner, manifest: CircleManifest(owner: owner, version: 1, name: name, picture: picture, spaces: spaces, extra: extra), mine: true);
  }

  @override
  Future<bool> setPlugin(Circle c, String id, {required bool on, Map<String, Object?> choices = const {}}) async {
    final m = circle!.manifest;
    circle = Circle(seed: c.seed, owner: c.owner, manifest: m.next(extra: m.withPlugin(id, on: on, choices: choices)), mine: true);
    return true;
  }

  @override
  Future<bool> setTopic(Circle c, CircleSpace space, String topic) async {
    topics[space.name] = topic;
    return true;
  }

  @override
  Future<String?> pictureOf(Uint8List bytes) async => null;

  @override
  String get myName => 'Matt';
}
