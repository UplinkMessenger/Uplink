/// The device's rows by key and the order, headings and counts that the core gives them.
library;

import 'hidden_chats.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../inbox/chat_links.dart';
import '../inbox/inbox.dart';
import '../inbox/linked_account.dart';
import '../inbox/merged_chats.dart';
import '../inbox/workspaces.dart' show workspaceOnly;
import '../sms.dart';
import '../standalone/chats.dart';
import '../voice/channels.dart';
import '../voice/voice.dart';
import 'snooze.dart';

String listKey(Object row) => switch (row) {
  Conversation c => 't:${c.id}',
  InboxChat c => 'n:${c.network}:${c.id}',
  VoiceChannel v => 's:${v.room}',
  _ => throw ArgumentError('Not a chat'),
};

/// Which texts from the other page can be part of a linked row on this one.
bool linkedText(Conversation c, {bool? page}) => core.listLinkedText(
  group: c.group,
  people: c.people.length,
  linked: ChatLinks.instance.personOf(ChatLinks.text(c.people.firstOrNull?.address ?? '')) != null,
  archived: c.archived,
  page: page,
);

/// The Archive ring and the list read the same rows even while the archive is closed.
int archivedTextCount(Iterable<Conversation> texts) => core.listArchiveRead([for (final c in texts) (key: listKey(c), unread: c.unread)]).length;

/// One screen: an archive can be open over Messages.
class ChatList extends ChangeNotifier {
  ChatList(this._core, {required this.archived}) {
    _core.add(_part);
    _news = _core.chatList(_id).listen(_take);
    _counts = _core.badges(_id).listen((tabs) {
      // Only unread counts are drawn from this watch. A first report of zero,
      // or a change in chat totals alone, leaves the displayed badges intact.
      final next = {for (final it in tabs) if (it.unread != 0) it.tab: it.unread};
      if (mapEquals(next, _badges)) return;
      _badges = next;
      notifyListeners();
    });
  }

  static int _last = 0;
  final _id = ++_last;
  final bool archived;
  final core.Core _core;
  late final core.CorePart _part = core.CorePart(begin: (_) {
    // show sends the first snapshot, including links. Replay it only when a
    // running core is replaced, without first opening an empty Messages page.
    if (_links != null) _send(_items.values.toList(), const [], all: true);
  });
  late final StreamSubscription<core.ListNews> _news;
  late final StreamSubscription<List<core.ListBadge>> _counts;
  Map<String, int> _badges = const {};
  Map<String, core.ListItem> _items = const {};
  Map<String, Object> _objects = const {};
  final _people = <String, InboxChat>{};
  final _revisions = <String, int>{};
  int _revision = 0;
  List<String> _keys = const [];
  int pinnedStart = 0, pinnedEnd = 0;
  String? _links;
  List<core.ListKind> _kinds = const [];
  bool _others = true;
  String _chosen = '', _typed = '';
  String? _open;
  int? _floor;
  bool _watching = true;

  final _tabs = <String?, String>{};
  String _tab(String? section) => _tabs[section] ??= core.listChosen(archived, section);
  int unread(String? section) => _badges[_tab(section)] ?? 0;
  Object? _get(String key) => _objects[key] ?? _people[key];
  List<Object> get rows => [
    for (final key in _keys)
      if (!HiddenChats.instance.contains(key)) ?_get(key),
  ];

  /// A row's own news arrives with its new place. Reading live network or
  /// space data here could show the change a frame before the order catches up.
  ({String key, int? news}) placeOf(Object row) {
    final key = listKey(row);
    return (key: key, news: _revisions[key]);
  }

  void _take(core.ListNews news) {
    // The first watch always sends a full window, even when both sides
    // already show an empty list. A real transition to empty must redraw.
    if (news.whole && _keys.isEmpty && news.put.isEmpty && news.gone.isEmpty &&
        pinnedStart == news.pinnedStart && pinnedEnd == news.pinnedEnd) {
      return;
    }
    final remove = {...news.gone, for (final row in news.put) row.key};
    if (news.whole) {
      _people.clear();
      _revisions.clear();
    }
    for (final key in news.gone) {
      _people.remove(key);
      _revisions.remove(key);
    }
    _revision++;
    final left = _keys.where((key) => !news.whole && !remove.contains(key)).iterator;
    final next = <String>[];
    for (final row in news.put) {
      while (next.length < row.index && left.moveNext()) {
        next.add(left.current);
      }
      _revisions[row.key] = _revision;
      if (row.person case final line?) _people[row.key] = MergedChats.lineOf(line);
      next.add(row.key);
    }
    while (left.moveNext()) {
      next.add(left.current);
    }
    _keys = next;
    pinnedStart = news.pinnedStart;
    pinnedEnd = news.pinnedEnd;
    notifyListeners();
  }

  void _send(List<core.ListItem> put, List<String> gone, {bool all = false, bool kinds = false, bool links = false}) {
    unawaited(
      _core.listShow((
        view: _id,
        chosen: _chosen,
        typed: _typed,
        watching: _watching,
        open: _open,
        floor: _floor,
        kinds: all || kinds ? _kinds : null,
        others: _others,
        links: all || links ? _links : null,
        put: put,
        gone: gone,
      )),
    );
  }

  set watching(bool on) {
    if (on == _watching) return;
    _watching = on;
    if (_links != null) _send(const [], const []);
  }

  /// Reuse the core's labels and lists until the phone row or its local source changes.
  final _lines = Expando<({String? friend, core.ListTextLine line})>();

  core.ListTextLine _text(Conversation c, String? friend) {
    final had = _lines[c];
    if (had != null && had.friend == friend) return had.line;
    final line = core.listTextLine(
      people: [for (final p in c.people) (address: p.address, name: p.name, business: p.business, group: p.gmGroup)],
      title: c.name, grouped: c.groupId != null, friend: friend, snippet: c.snippet,
    );
    _lines[c] = (friend: friend, line: line);
    return line;
  }

  /// Bind the next list and return its current badge. A menu asking at
  /// [countAt] instead gets a fresh count without changing the view.
  int show({
    int? countAt,
    required String? section,
    required String typed,
    required int? open,
    required DateTime? floor,
    required List<core.ListKind> kinds,
    required bool others,
    required List<Conversation> texts,
    Iterable<Conversation> otherTexts = const [],
    required List<String> Function(Conversation) textTags,
    required List<String> Function(InboxChat) chatTags,
    required Iterable<InboxNetwork> networks,
    required Iterable<VoiceChannel> spaces,
  }) {
    final items = <String, core.ListItem>{};
    final objects = <String, Object>{};
    final put = <core.ListItem>[];
    int? snooze(String key) => Snoozed.instance.woken(key) ? 0 : Snoozed.instance.until(key)?.millisecondsSinceEpoch;
    List<String> tags(String key, List<String> next) {
      final old = _items[key]?.tags;
      return old != null && listEquals(next, old) ? old : next;
    }

    void add(Object row, core.ListItem it) {
      items[it.key] = it;
      objects[it.key] = row;
      final old = _objects[it.key];
      if (_items[it.key] != it ||
          (it.service != null && !identical(row, old)) ||
          (row is Conversation && old is Conversation && (row.snippet != old.snippet || row.draft != old.draft))) {
        put.add(it);
      }
    }

    // Keep the current pages separate from any past account or a conversation since deleted.
    final merged = MergedChats.instance;
    final chats = UsernameChats.app;
    final friends = identical(chats?.seat.running, _core) ? chats : null;
    final other = otherTexts.where((c) => linkedText(c, page: archived)).toList();
    if (countAt == null) {
      merged.noteTexts(texts);
      merged.noteTexts(other);
    }
    for (final c in texts.followedBy(other)) {
      final key = listKey(c);
      if (HiddenChats.instance.contains(key)) continue;
      final line = _text(c, friends?[c.id]?.address);
      add(c, (
        key: key,
        service: null,
        address: line.address ?? '',
        title: line.title,
        names: line.names,
        numbers: line.numbers,
        said: line.own ? '' : c.snippet,
        mine: line.mine,
        draft: line.own ? '' : c.draft ?? '',
        at: c.date.millisecondsSinceEpoch,
        active: 0,
        live: false,
        unread: c.unread ? 1 : 0,
        picture: line.address == null ? null : c.people.first.photo,
        pinned: c.pinned,
        muted: c.muted,
        archived: c.archived,
        localArchive: false,
        snoozed: snooze(Snoozed.text(c.id)),
        held: false,
        workspace: false,
        tags: tags(key, textTags(c)),
      ));
    }
    for (final network in networks) {
      late final localArchive = network.localList('archived');
      late final held = network.heldIds;
      void chat(InboxChat c, bool away) {
        final key = listKey(c);
        if (HiddenChats.instance.contains(key)) return;
        final source = network is LinkedAccount ? network.listSource(_core, c.id) : null;
        add(c, (
          key: key,
          address: ChatLinks.chat(c.network, c.id),
          service: source?.service,
          title: source?.row.title == c.title ? '' : c.title,
          names: const [],
          numbers: const [],
          said: source?.row.said == c.snippet ? '' : c.snippet,
          mine: c.lastFromMe,
          draft: '',
          at: c.date.millisecondsSinceEpoch,
          active: 0,
          live: false,
          unread: c.unread,
          picture: source == null ? c.avatar : null,
          pinned: network.isPinned(c),
          muted: c.muted,
          archived: away,
          localArchive: localArchive.contains(c.id),
          snoozed: null,
          held: held.contains(c.id),
          workspace: workspaceOnly(c),
          tags: tags(key, chatTags(c)),
        ));
      }

      for (final c in network.shownChats) {
        chat(c, false);
      }
      for (final c in network.archivedChats) {
        chat(c, true);
      }
    }
    final voice = Voice.instance;
    for (final v in spaces) {
      final loading = voice.loadingHistory(v);
      final last = loading ? null : voice.lastMessage(v);
      add(v, (
        key: listKey(v),
        service: null,
        address: '',
        title: v.name,
        names: const [],
        numbers: const [],
        said: last?.summary ?? '',
        mine: false,
        draft: '',
        at: last?.at ?? 0,
        active: voice.lastActive(v)?.millisecondsSinceEpoch ?? 0,
        live: voice.live(v),
        unread: loading ? 0 : voice.unreadIn(v),
        picture: null,
        pinned: false,
        muted: false,
        archived: voice.archived(v),
        localArchive: false,
        snoozed: snooze(Snoozed.space(v.room)),
        held: false,
        workspace: false,
        tags: const [],
      ));
    }
    final links = ChatLinks.instance.kept;
    final chosen = _tab(section);
    if (countAt != null) {
      return core.listUnread(chosen: chosen, kinds: kinds, others: others, links: links, items: items.values.toList(), now: countAt);
    }
    final gone = [
      for (final key in _items.keys)
        if (!items.containsKey(key)) key,
    ];
    final beside = open == null ? null : 't:$open', date = floor?.millisecondsSinceEpoch;
    final changedKinds = _links == null || others != _others || !listEquals(kinds, _kinds);
    final changedLinks = links != _links;
    _items = items;
    _objects = objects;
    if (put.isEmpty && gone.isEmpty && !changedKinds && !changedLinks && (_chosen, _typed, _open, _floor) == (chosen, typed, beside, date)) {
      return unread(section);
    }
    _kinds = kinds;
    _others = others;
    _links = links;
    _chosen = chosen;
    _typed = typed;
    _open = beside;
    _floor = date;
    _send(put, gone, kinds: changedKinds, links: changedLinks);
    return unread(section);
  }

  void motion(core.ListMotion motion) => unawaited(_core.listMotion(_id, motion));
  void press(Object row) => unawaited(_core.listPress(_id, listKey(row)));
  Future<List<Object>> readAll(String? tab) async {
    final rows = await _core.listReadRows(_id, _tab(tab));
    return [for (final row in rows) ?(_get(row.key) ?? (row.person == null ? null : MergedChats.instance.chatOf(row.person!)))];
  }

  Future<List<int>> select(String? tab) => _core.listSelect(_id, _tab(tab));
  Future<bool?> pin(Object row) => _core.listPin(_id, listKey(row));
  Future<bool?> mute(Object row) => _core.listMute(_id, listKey(row));
  Future<bool?> archive(Object row) => _core.listArchive(_id, listKey(row));

  @override
  void dispose() {
    _core.remove(_part);
    unawaited(_news.cancel());
    unawaited(_counts.cancel());
    unawaited(_core.listEnd(_id));
    super.dispose();
  }
}
