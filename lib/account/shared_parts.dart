/// The things the account's devices keep the same (lib/account/shared_choices.dart), each read from and put back into
/// the store that has it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:uplink_crypto/crypto.dart';

import '../ai/summary_language.dart';
import '../app/keys.dart';
import '../app/sounds.dart';
import '../app_state.dart';
import '../appearance/backgrounds.dart';
import '../appearance/custom_css.dart';
import '../appearance/custom_theme.dart';
import '../appearance/looks.dart';
import '../chat/kept_lists.dart';
import '../circles/circles.dart';
import '../friends/buddies.dart';
import '../claude/assistant.dart';
import '../emoji/emoji.dart';
import '../friends/friends.dart';
import '../inbox/inbox.dart';
import '../inbox/workspace_layout.dart';
import '../inbox/workspaces.dart';
import '../l10n/words.dart';
import '../me/me.dart';
import '../standalone/chats.dart';
import '../tldr/tldr_layout.dart';
import '../topics/chat_map_data.dart';
import '../topics/followed_topics.dart';
import '../ui/calls/hangout_screen.dart' show ChatFace;
import '../ui/shell/rail_order.dart';
import '../ui/tldr/tldr_dashboard.dart' show tldrChoice;
import '../voice/channels.dart';
import '../voice/voice.dart';
import '../voice/space_groups.dart';
import '../ui/work/work_prefs.dart';
import '../work/work_link.dart' show WorkService;
import 'shared_choices.dart';

/// How the app is arranged and set, for [SharedChoices.startApp].
List<SharedPart> sharedParts(AppState app) => [
  RailPart(RailOrder.of(app)),
  SpaceGroupsPart(SpaceGroups.instance),
  AudiencePart(app),
  const VouchesPart(),
  const ListsKeyPart(),
  ChatMarksPart(() => UsernameChats.app),
  BlockedNamesPart(app),
  WorkspacesPart(app, 'off', (w, id, on) => w.setSynced(id, !on)),
  WorkspacesPart(app, 'hidden', (w, id, on) => w.setHidden(id, on)),
  SharedNames('archived_spaces', names: () => Voice.instance.archivedSeeds, put: Voice.instance.archiveSeed, isReady: () => Voice.instance.started, isDamaged: () => Voice.instance.unread.contains('voice_archived')),
  SharedNames('silenced', names: () => Voice.instance.silencedIds, put: Voice.instance.setSilenced, isReady: () => Voice.instance.started, isDamaged: () => Voice.instance.unread.contains('voice_people')),
];

bool _onOff(String value) => value == 'on' || value == 'off';
bool Function(String) _oneOf(Iterable<String> words) => words.contains;
bool Function(String) _upTo(int most) => (value) => value.length <= most;
bool _json(String value) {
  try {
    jsonDecode(value);
    return true;
  } catch (_) {
    return false;
  }
}

/// Whether [kept] is a list, or nothing yet.
bool _list(String kept) {
  try {
    return kept.isEmpty || jsonDecode(kept) is List;
  } catch (_) {
    return false;
  }
}

/// How the app looks, and how the person likes it to work: a record of its own, as a style sheet or a server's channels
/// put in order may be long. Each device keeps what it has until something is changed after they met.
///
/// Not here, because it goes by the device: the size of its words, whether Enter sends, notifications, volumes,
/// microphones and cameras, how wide a pane is, a picture behind a chat, and which AI model is on it.
List<SharedPart> sharedLook(AppState app) => [
  SharedSet('look', app, {
    Look.pref: _oneOf([for (final l in Look.values) l.name]),
    'theme': _oneOf(const ['system', 'light', 'dark']),
    'bubble': _upTo(40),
    'theme_bubble': _upTo(40),
    'bubble_before_look': _upTo(40),
    for (final l in Look.offered) Look.packPref(l): _oneOf([for (final p in l.packs) p.name]),
    CustomTheme.usedPref: (code) => CustomTheme.decode(code) != null,
  }, now: (key) => key == 'theme' ? app.theme : ''),
  SharedSet('css', app, {CustomCss.textPref: _upTo(CustomCss.mostText), CustomCss.onPref: _onOff}),
  SharedNames('themes', names: () => [for (final t in CustomTheme.saved(app)) t.code], put: (code, on) => CustomTheme.keepSaved(app, code, on), isDamaged: () => !_list(app.choice(CustomTheme.savedPref, ''))),
  SharedValues('set', app, {
    'chat_bg': (v) => ChatBackground.parse(v) != ChatBackground.none ? !v.startsWith('image:') : v == 'none',
    'font': _oneOf(const ['default', 'readable']),
    'interface_motion': _oneOf(const ['off', 'subtle', 'playful']),
    for (final key in const ['effects', 'big_emoji', 'fold_reactions', Emoticons.key, ChatFace.framesKey, 'delete_ask', 'chat_map_summaries', tldrChoice]) key: _onOff,
    'emoji': _oneOf([for (final s in emojiSets) s.id]),
    'emoji_tone': _oneOf(const ['0', '1', '2', '3', '4', '5']),
    'sticker_pack': _upTo(100),
    // How links to work apps are drawn and what may be done from one (lib/ui/work/work_prefs.dart). The accounts are each device's own.
    WorkLook.key: _oneOf([for (final l in WorkLook.values) l.name]),
    for (final key in const [WorkPrefs.posts, WorkPrefs.edits]) key: _onOff,
    WorkPrefs.skipped: (v) => v.isEmpty || v.split(',').every((s) => WorkService.named(s) != null),
    Words.key: (v) => v == Words.automatic || Words.languages.containsKey(v),
    SummaryLanguage.key: (v) => v == SummaryLanguage.original || v == SummaryLanguage.appLanguage || Words.languages.containsKey(v),
    'sound_motion': _oneOf([for (final m in SoundMotion.values) m.name]),
    for (final s in UiSound.values) s.preference: _onOff,
    for (final a in Assistant.values) ...{'${a.name}_dm_pinned': _oneOf(const ['0', '1']), if (!a.isLocal) '${a.name}_pick_model': _upTo(60), if (!a.isLocal) '${a.name}_pick_effort': _upTo(20)},
  }, keptUnder: [for (final a in Assistant.values) ...['${a.name}_dm_pinned', '${a.name}_pick_']]),
  SharedValues('keys', app, {'keys': _json}, after: Keys.instance.reread),
  SharedPrefixed('front', app, const {TldrLayout.preference, '$tldrChoice:', 'tldr_hidden_v1:'}, allowed: (key, value) => key.startsWith(tldrChoice) ? _onOff(value) : _json(value)),
  SharedPrefixed('channels', app, const {'workspace_layout:'}, allowed: (_, value) => value.isEmpty || _json(value), after: (key) => WorkspaceLayouts.of(app).reread(key)),
  AssistantReadPart(app),
  ShopSavedPart(app),
  BookmarksPart(app),
  FollowedTopicsPart(app),
];

/// The servers and workspaces switched off, or hidden from the rail, in every network that has them: a line for each,
/// `discord:1234`. Kept in the app's choices by the network's id, also while the network isn't on here.
class WorkspacesPart extends SharedPart {
  const WorkspacesPart(this._app, this._what, this._put);
  final AppState _app;

  /// 'off' or 'hidden' (AccountHelper's two choices).
  final String _what;
  final void Function(InboxWorkspaces network, String workspace, bool on) _put;

  @override
  String get id => 'workspaces_$_what';

  static const _networks = ['discord'];
  Set<String> _of(String network) => {for (final w in _app.choice('${network}_workspaces_$_what', '').split(',')) if (w.trim().isNotEmpty) w.trim()};

  @override
  Map<String, Object?> read() => {for (final n in _networks) for (final w in _of(n)) '$n:$w': true};

  @override
  void apply(Map<String, Object?> lines) {
    for (final e in lines.entries) {
      final at = e.key.indexOf(':'), on = e.value == true;
      if (at <= 0) continue;
      final network = e.key.substring(0, at), workspace = e.key.substring(at + 1);
      if (!_networks.contains(network) || !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(workspace) || _of(network).contains(workspace) == on) continue;
      final n = Inbox.instance.networks.where((n) => n.id == network).firstOrNull, w = n == null ? null : workspacesOf(n);
      if (w != null) _put(w, workspace, on);
      // The network isn't on here, and takes it as it comes on.
      final now = _of(network);
      if (now.contains(workspace) != on) {
        on ? now.add(workspace) : now.remove(workspace);
        _app.set('${network}_workspaces_$_what', (now.toList()..sort()).join(','));
      }
    }
  }
}

/// The names of the people blocked on each network, whose ids lib/chat/kept_lists.dart shares: a blocked chat is listed
/// nowhere else, so on another device Settings › Blocked had only the id.
class BlockedNamesPart extends SharedPart {
  const BlockedNamesPart(this._app);
  final AppState _app;
  static final _key = RegExp(r'^inbox_([a-z0-9]+)_blocked_names$');

  @override
  String get id => 'blocked_names';

  @override
  bool get damaged => _app.withPrefix('inbox_').entries.any((e) => _key.hasMatch(e.key) && e.value.isNotEmpty && !_json(e.value));

  Map<String, Object?> _names(String raw) {
    try {
      return (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  @override
  Map<String, Object?> read() => {
    for (final e in _app.withPrefix('inbox_').entries)
      if (_key.firstMatch(e.key)?.group(1) case final String network)
        for (final n in _names(e.value).entries)
          if (n.value is String) '$network:${n.key}': n.value,
  };

  @override
  void apply(Map<String, Object?> lines) {
    final next = <String, Map<String, Object?>>{};
    for (final e in lines.entries) {
      final at = e.key.indexOf(':');
      if (at <= 0) continue;
      final network = e.key.substring(0, at), person = e.key.substring(at + 1), key = 'inbox_${network}_blocked_names';
      if (!_key.hasMatch(key)) continue;
      final names = next[key] ??= _names(_app.choice(key, '{}'));
      e.value is String ? names[person] = e.value : names.remove(person);
    }
    for (final e in next.entries) {
      final now = jsonEncode(e.value);
      if (!mapEquals(_names(_app.choice(e.key, '{}')), e.value)) _app.set(e.key, now);
    }
  }
}

/// How far the chats with Claude and Codex were read: the furthest any device got.
class AssistantReadPart extends SharedPart {
  const AssistantReadPart(this._app);
  final AppState _app;
  static String _key(String id) => '${id}_dm_read';

  @override
  String get id => 'assistant_read';
  @override
  bool get removes => false;
  @override
  Iterable<String> get keptUnder => [for (final a in Assistant.values) _key(a.name)];
  @override
  int? newer(String name, Object? a, Object? b) => (a is int ? a : 0).compareTo(b is int ? b : 0);

  @override
  Map<String, Object?> read() => {
    for (final a in Assistant.values)
      if (!a.isLocal)
        if (int.tryParse(_app.choice(_key(a.name), '')) case final int at) a.name: at,
  };

  @override
  void apply(Map<String, Object?> lines) {
    for (final a in Assistant.values) {
      if (lines[a.name] case final int at when !a.isLocal && at > (int.tryParse(_app.choice(_key(a.name), '')) ?? 0)) _app.set(_key(a.name), '$at');
    }
  }
}

/// What the person put aside in the shop.
class ShopSavedPart extends SharedPart {
  const ShopSavedPart(this._app);
  final AppState _app;
  String get _key => 'shop_saved_${Me.instance.username ?? ''}';
  Set<String> get _saved => {for (final s in _app.choice(_key, '').split(',')) if (s.isNotEmpty) s};

  @override
  String get id => 'shop_saved';
  @override
  bool get ready => (Me.instance.username ?? '').isNotEmpty;
  @override
  Iterable<String> get keptUnder => const ['shop_saved_'];
  @override
  Map<String, Object?> read() => {for (final s in _saved) s: true};
  @override
  void apply(Map<String, Object?> lines) {
    final now = _saved;
    for (final e in lines.entries) {
      if (e.key.contains(',')) continue;
      e.value == true ? now.add(e.key) : now.remove(e.key);
    }
    if (!setEquals(now, _saved)) _app.set(_key, now.join(','));
  }
}

/// The places marked on a chat's map (lib/ui/chat/chat_rail.dart), by the chat and the message. Not a conversation's of
/// this device's own store (`sms:`): its number, and its messages', are other ones on another device.
class BookmarksPart extends SharedPart {
  const BookmarksPart(this._app);
  final AppState _app;
  static const _prefix = 'map_bookmarks_', _between = '\u001f';

  @override
  String get id => 'bookmarks';
  @override
  Iterable<String> get keptUnder => const [_prefix];
  @override
  bool get damaged => _app.withPrefix(_prefix).values.any((v) => !_list(v));

  static bool _shared(String chat) => chat.startsWith('inbox:') || chat.startsWith('space:') || (chat.startsWith('thread:') && !chat.contains('sms:'));

  @override
  Map<String, Object?> read() => {
    for (final key in _app.withPrefix(_prefix).keys)
      if (key.substring(_prefix.length) case final chat when _shared(chat))
        for (final id in ChatMapData.bookmarks(_app, chat)) '$chat$_between$id': true,
  };

  @override
  void apply(Map<String, Object?> lines) {
    final next = <String, Set<String>>{};
    for (final e in lines.entries) {
      final at = e.key.lastIndexOf(_between);
      if (at <= 0 || !_shared(e.key.substring(0, at))) continue;
      final chat = e.key.substring(0, at), ids = next[chat] ??= ChatMapData.bookmarks(_app, chat);
      e.value == true ? ids.add(e.key.substring(at + 1)) : ids.remove(e.key.substring(at + 1));
    }
    for (final e in next.entries) {
      if (!setEquals(e.value, ChatMapData.bookmarks(_app, e.key))) _app.set('$_prefix${e.key}', jsonEncode(e.value.toList()));
    }
  }
}

/// The topics followed across chats: a line for each topic, and one for each message it refers to (never its words). A
/// message in this device's own store of texts, or in a recording on it, is nowhere else, and stays here.
class FollowedTopicsPart extends SharedPart {
  const FollowedTopicsPart(this._app);
  final AppState _app;
  static const _between = '\u001f';

  @override
  String get id => 'topics';
  @override
  bool get ready => FollowedTopics.owner != null && FollowedTopics(_app).readable;

  static bool _shared(TopicRef r) => r.provider != 'text' && r.provider != 'call';

  @override
  Map<String, Object?> read() => {
    for (final t in FollowedTopics(_app).all)
      if (t.refs.any(_shared)) ...{
        't:${t.name}': {'suggest': t.suggest},
        for (final r in t.refs)
          if (_shared(r)) 'r:${t.name}$_between${r.id.substring(0, 24)}': r.toJson(),
      },
  };

  @override
  void apply(Map<String, Object?> lines) {
    final refs = <String, List<TopicRef>>{}, gone = <String>{}, suggest = <String, bool>{};
    for (final e in lines.entries) {
      if (e.key.startsWith('t:')) {
        final name = e.key.substring(2);
        refs.putIfAbsent(name, () => []);
        if (e.value case {'suggest': final bool on}) suggest[name] = on;
      }
      if (!e.key.startsWith('r:')) continue;
      final at = e.key.lastIndexOf(_between);
      if (at < 2) continue;
      final name = e.key.substring(2, at), short = e.key.substring(at + 1);
      if (e.value == null) {
        gone.add('$name$_between$short');
        continue;
      }
      try {
        final ref = TopicRef.from(e.value);
        if (_shared(ref) && ref.id.startsWith(short)) (refs[name] ??= []).add(ref);
      } catch (_) {}
    }
    FollowedTopics(_app).take(refs, suggest, (name, ref) => gone.contains('$name$_between${ref.id.substring(0, 24)}'));
  }
}

/// Who sees this person: "Tell friends I'm here", and shown as Online, Away, Busy or Invisible. There is one of each for the whole account, told by every device as it connects, so a device that
/// had not heard of a change undid it.
class AudiencePart extends SharedPart {
  const AudiencePart(this._app);
  final AppState _app;

  @override
  String get id => 'audience';
  @override
  bool get removes => false;
  @override
  Iterable<String> get covers => const ['listed', 'presence'];

  @override
  Map<String, Object?> read() => {
    // What is on because an account was linked is worth telling; what is off because nobody chose is not.
    if (Me.instance.listedChosen || Me.instance.listed) 'listed': Me.instance.listed,
    if (_app.choice('me_presence', '').isNotEmpty) 'presence': Me.instance.presenceMode,
  };

  @override
  void apply(Map<String, Object?> lines) {
    if (lines['listed'] case final bool on when on != Me.instance.listed || !Me.instance.listedChosen) Me.instance.takeListed(on);
    if (lines['presence'] case final String mode when Me.presenceModes.contains(mode) && mode != Me.instance.presenceMode) Me.instance.setPresenceMode(mode);
  }

  /// The one that shows less, where two devices differed before they shared this.
  @override
  int? first(String name, Object? mine, Object? theirs) => name != 'presence' ? (mine == false ? 1 : -1) : Me.presenceModes.indexOf('$mine').compareTo(Me.presenceModes.indexOf('$theirs'));
}

/// Whether friends see who vouched for this person: once the vouches are read, as until then they look shown.
class VouchesPart extends SharedPart {
  const VouchesPart();
  static const _line = 'shown';

  @override
  String get id => 'vouches';
  @override
  bool get ready => Buddies.instance.vouchesHidden != null;
  @override
  bool get removes => false;
  @override
  Iterable<String> get covers => const [_line];

  @override
  Map<String, Object?> read() => {_line: !(Buddies.instance.vouchesHidden ?? false)};

  @override
  void apply(Map<String, Object?> lines) {
    if (lines[_line] case final bool shown when shown == Buddies.instance.vouchesHidden) unawaited(Buddies.instance.hideVouches(!shown));
  }

  @override
  int? first(String name, Object? mine, Object? theirs) => mine == false ? 1 : -1;
}

/// The key the networks' lists (archived, pinned, blocked: lib/chat/kept_lists.dart) are sealed with, from a device that
/// opens them with it to those that can't.
class ListsKeyPart extends SharedPart {
  const ListsKeyPart();
  @override
  String get id => 'lists';
  @override
  bool get removes => false;
  @override
  Map<String, Object?> read() => {if (Me.instance.goodListsKey.isNotEmpty) 'key': Me.instance.goodListsKey};
  @override
  void apply(Map<String, Object?> lines) {
    if (lines['key'] case final String key when Me.instance.takeListsKey(key)) unawaited(KeptLists.instance.unlocked());
  }
}

/// The conversations with friends by username that the person pinned, muted or archived, a line for each with when.
class ChatMarksPart extends SharedStanding {
  const ChatMarksPart(this._chats);
  final UsernameChats? Function() _chats;

  @override
  String get id => 'chats';
  @override
  bool get ready => _chats() != null;

  /// On, where both were said in the same moment.
  @override
  int weight(Object? value) => value is Map && value['on'] == true ? 1 : 0;

  @override
  Map<String, Object?> read() => {
    for (final e in _chats()!.marks.entries) e.key: {'at': e.value.abs(), 'on': e.value > 0},
  };

  @override
  void apply(Map<String, Object?> lines) => unawaited(_chats()!.takeMarks({
    for (final e in lines.entries)
      if (e.value case {'at': final int at, 'on': final bool on} when at > 0) e.key: on ? at : -at,
  }));
}

/// Who and what the person is with: a record of their own, as they take the most room.
List<SharedPart> sharedPeople() => [FriendsPart(Buddies.instance, taken: (n) => n > 0 ? Friends.instance.catchUpAgain() : null), CirclesPart(Circles.instance), SpacesPart(Voice.instance)];

/// Friends, those blocked, and those taken off the list. The account's kept copy has friends too, with their names and
/// pictures (Buddies.join); that one is sealed only where the password was typed, half an hour later at the
/// soonest, and nothing is ever taken out of it. This is what a removal and a block go by. Of a friend it says their id,
/// key and username, and where they live if it is on another relay; the rest they tell a device themselves.
class FriendsPart extends SharedStanding {
  const FriendsPart(this._book, {this.taken});
  final Buddies _book;

  /// Told how many friends were new here.
  final void Function(int friends)? taken;

  @override
  String get id => 'friends';
  @override
  bool get ready => _book.keptHere;

  /// Blocked stands over gone, and gone over a friend, where all are of the same moment.
  @override
  int weight(Object? value) => value is Map && value['s'] == 'blocked' ? 2 : super.weight(value);

  @override
  Map<String, Object?> read() => {
    for (final e in _book.gone.entries) e.key: {'gone': e.value},
    for (final b in _book.all)
      if (b.state == 'yes' || b.state == 'blocked')
        b.id: {'at': b.at, 'u': b.username, 'k': b.key, if (b.state == 'blocked') 's': 'blocked', if (b.state == 'yes' && b.username.contains('@') && b.home != null) 'h': b.home},
  };

  @override
  void apply(Map<String, Object?> lines) {
    final gone = <String, int>{}, held = <Buddy>[];
    for (final e in lines.entries) {
      final said = SharedStanding.standing(e.value);
      if (said == null) continue;
      if (said.gone) {
        gone[e.key] = said.at;
        continue;
      }
      final v = e.value as Map, k = v['k'], u = v['u'];
      // The key must be the one the id is made of, or something else would be sealed to than was agreed on.
      if (k is! String || u is! String) continue;
      try {
        if (NetCrypto.idOf(base64Decode(k)) != e.key) continue;
      } catch (_) {
        continue;
      }
      held.add(Buddy(username: u, id: e.key, key: k, state: v['s'] == 'blocked' ? 'blocked' : 'yes', at: said.at, home: v['h'] is Map ? (v['h'] as Map).cast<String, Object?>() : null));
    }
    unawaited(_book.join(jsonEncode([for (final b in held) b.toJson()]), gone: gone).then((n) => taken?.call(n)));
  }
}

/// The circles this account is in, and those it left. As with friends, the account's kept copy has the whole of each.
class CirclesPart extends SharedStanding {
  const CirclesPart(this._circles);
  final Circles _circles;

  @override
  String get id => 'circles';
  @override
  bool get ready => _circles.started;

  @override
  Map<String, Object?> read() => {
    for (final e in _circles.standings.said.entries) e.key: {'gone': e.value},
    for (final c in _circles.all) c.seed: {'at': _circles.joinedAt(c.seed), 'l': '${c.seed}.${base64Url.encode(utf8.encode(c.name)).replaceAll('=', '')}${c.owner.isEmpty ? '' : '.${c.owner}'}', if (c.mine) 'mine': 1},
  };

  @override
  void apply(Map<String, Object?> lines) {
    final left = <String, int>{}, held = <({Circle circle, int at})>[];
    for (final e in lines.entries) {
      final said = SharedStanding.standing(e.value);
      if (said == null) continue;
      if (said.gone) {
        left[e.key] = said.at;
        continue;
      }
      final v = e.value as Map, c = Circle.fromLink('c.${v['l']}');
      if (c != null && c.seed == e.key) held.add((circle: v['mine'] == 1 ? c.copyWith(mine: true) : c, at: said.at));
    }
    _circles.takeStandings(left: left, held: held);
  }
}

/// The spaces of the person's own, made or shared by a friend, that are in no circle and no group; and those removed.
class SpacesPart extends SharedStanding {
  const SpacesPart(this._voice);
  final Voice _voice;

  @override
  String get id => 'spaces_own';
  @override
  bool get ready => _voice.started;

  @override
  Map<String, Object?> read() => {
    for (final e in _voice.standings.said.entries) e.key: {'gone': e.value},
    for (final c in _voice.own)
      if (c.group == null && c.circle == null) c.seed: {'at': _voice.cameAt(c.seed), 'c': c.toJson()},
  };

  @override
  void apply(Map<String, Object?> lines) {
    final left = <String, int>{}, held = <({VoiceChannel space, int at})>[];
    for (final e in lines.entries) {
      final said = SharedStanding.standing(e.value);
      if (said == null) continue;
      if (said.gone) {
        left[e.key] = said.at;
        continue;
      }
      final c = VoiceChannel.fromJson((e.value as Map)['c']);
      if (c != null && c.seed == e.key) held.add((space: c, at: said.at));
    }
    unawaited(_voice.takeStandings(left: left, held: held));
  }
}

/// The rail's order and folders. They also go straight from device to device (native/core/src/rail.rs), which a
/// page in a browser has too; here is what a device finds that was away, or signed in after. One line, the whole order
/// with when the person last changed it, by which the newer is told.
class RailPart extends SharedPart {
  const RailPart(this._rail);
  final RailOrder _rail;

  @override
  String get id => 'rail';
  @override
  bool get ready => _rail.said != null;
  @override
  bool get removes => false;

  @override
  Map<String, Object?> read() {
    final (:at, :order) = _rail.said!;
    return {if (order != '[]') 'order': {'at': at, 'order': order}};
  }

  @override
  void apply(Map<String, Object?> lines) {
    if (_said(lines['order']) case final said?) _rail.heard(said);
  }

  @override
  int? newer(String name, Object? a, Object? b) => switch ((_said(a), _said(b))) {
    (final a?, final b?) => RailOrder.newer(a, b),
    // One that can't be read gives way.
    (final a, final b) => (a == null ? 0 : 1) - (b == null ? 0 : 1),
  };

  static ({int at, String order})? _said(Object? line) => switch (line) {
    {'at': final int at, 'order': final String order} => (at: at, order: order),
    _ => null,
  };
}

/// The groups of spaces: a line for each group's name, one for each space in one, and one for the groups' order. Which
/// are folded is each device's own, as the rail's open folders are.
class SpaceGroupsPart extends SharedPart {
  const SpaceGroupsPart(this._groups);
  final SpaceGroups _groups;

  @override
  String get id => 'spaces';
  @override
  bool get ready => _groups.started;
  @override
  bool get damaged => _groups.unread;

  @override
  Map<String, Object?> read() => {
    if (_groups.groups.isNotEmpty) 'order': [for (final g in _groups.groups) g.id],
    for (final g in _groups.groups) 'g:${g.id}': g.name,
    for (final e in _groups.filed.entries) 'in:${e.key}': e.value,
  };

  @override
  void apply(Map<String, Object?> lines) {
    final names = <String, String>{}, of = <String, String>{};
    for (final e in lines.entries) {
      final value = e.value;
      if (value is! String || value.isEmpty) continue;
      if (e.key.startsWith('g:')) names[e.key.substring(2)] = value;
      if (e.key.startsWith('in:')) of[e.key.substring(3)] = value;
    }
    final order = lines['order'];
    final ids = {
      if (order is List)
        for (final id in order)
          if (names.containsKey(id)) id as String,
      ...names.keys.toList()..sort(),
    };
    _groups.take([for (final id in ids) SpaceGroup(id, names[id]!)], of);
  }
}
