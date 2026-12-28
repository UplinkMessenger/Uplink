/// One chat as its page shows it. The rows are made by the core (native/core/src/open_chat), which tells what is new, what
/// is another and what is gone. The messages of a friend by username are the core's own; those of any other chat are read
/// from the phone here and handed over, each once.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:uplink_core/uplink_core.dart';

import '../app/calendar.dart';
import '../app_core.dart';
import 'message_format.dart';
import '../app_state.dart';
import '../sms.dart';
import '../standalone/chats.dart';
import '../topics/chat_map_data.dart' show ChatMapData;

/// A repaint and the next letter normally leave every button as it was.
/// Reuse that answer until a capability or the state of the draft changes.
class ChatControls {
  ChatFacts? _chat;
  late ChatView _view;

  ChatView call(ChatFacts chat) {
    final was = _chat;
    if (was == null || was.kind != chat.kind || was.files != chat.files ||
        !listEquals(was.to, chat.to) || !listEquals(was.facts, chat.facts)) {
      _view = chatView(chat);
      _chat = chat;
    }
    return _view;
  }
}

/// Batches each page change, keeping the same list for unchanged hover bars.
class ChatMenus {
  ChatMenus(this.kind);
  final ChatKind kind;
  final _rows = <String, (MessageFacts, List<MessageAction>)>{};

  List<MessageAction> operator [](String key) => _rows[key]?.$2 ?? const [];

  void update(Iterable<(String, MessageFacts)> messages) {
    final current = <String>{};
    final changed = <(String, MessageFacts)>[];
    for (final (key, message) in messages) {
      current.add(key);
      final was = _rows[key]?.$1;
      if (was == null || was.stage != message.stage || !listEquals(was.facts, message.facts)) {
        changed.add((key, message));
      }
    }
    _rows.removeWhere((key, _) => !current.contains(key));
    if (changed.isEmpty) return;
    final menus = messageMenus(kind, [for (final row in changed) row.$2]);
    for (final (i, row) in changed.indexed) {
      _rows[row.$1] = (row.$2, menus[i]);
    }
  }
}

/// A message as it is drawn.
class ShownRow {
  const ShownRow(this.key, this.message, this.look);

  /// What the row is known by: it stays that of the message on its way when that was sent. Actions go by the message's.
  final String key;
  final Message message;
  final RowLook look;
}

class OpenChat {
  OpenChat(this.thread, {required this.limit, required this.inFront, required this.onLook, required this.onNews, required this.letGo});

  final int thread;

  /// How many of the newest are read; as the person reads back it grows.
  int limit;

  /// Whether the person has the chat before them, so that what comes is read as it comes.
  final bool Function() inFront;

  /// It is looked at again: a message came or went, or the person is back.
  final void Function() onLook;

  /// The rows are others now; or, with null, it was looked at again. A row is also drawn by much that nobody tells of.
  final void Function(OpenNews? news) onNews;

  /// A message on its way has gone, or is given up: what it was drawn from is not needed longer.
  final void Function(Message sent) letGo;

  /// The rows, the newest first, and the message of each: the same list again while they are the same messages. Null until
  /// they are read.
  List<ShownRow> rows = const [];
  List<Message>? messages;

  /// There are older ones than these.
  bool older = false;

  /// Who wrote to it.
  final writers = <String>{};

  static int _opened = 0;
  final _number = _opened++;
  late final Core _core;
  late final CorePart _part;
  late final StreamSubscription<OpenNews> _news;

  /// The core has its messages.
  late final bool _own;
  late ChatKind _kind;
  late bool _folds, _flat;
  bool _ended = false;

  /// Of a chat whose messages are not the core's, those it has been handed, and whether it was told of older ones.
  Map<String, Message> _held = {};
  bool? _heldOlder;

  /// The messages on their way that were written here, and the lines that are no messages.
  final _sends = <String, (Message, {bool flat})>{};
  List<Message> _lines = const [];
  final _lineOf = <String, Message>{};

  /// Nothing of the chat itself is here, whatever is on its way.
  bool get isEmpty => _held.isEmpty && !_own;

  ShownRow? rowOf(Message m) => rows.where((it) => it.message.key == m.key).firstOrNull;

  /// Opens it. [folds]: reactions sent as texts are put on their messages. [flat]: all of it is drawn as lines under a name.
  void open(AppState app, ChatKind kind, {required bool folds, required bool flat}) {
    final chats = UsernameChats.app;
    _own = chats?.ownsThread(thread) ?? false;
    // A phone-backed thread can open by itself, for example in a bubble.
    // Register the page on the device's core without starting unrelated
    // relay watchers and account recovery from the first layout.
    _core = _own ? chats!.seat.running : AppCore.beforeStart(app).running;
    _kind = kind;
    _folds = folds;
    _flat = flat;
    _news = _core.openChatRows(_number).listen(_take, onError: (_) {});
    _core.add(_part = CorePart(begin: _begin));
  }

  /// Opens it in [core], again too where that had to begin anew.
  void _begin(Core core) {
    core.openChat(chat: _number, own: _own ? thread : null, kind: _kind, folds: _folds, most: limit, calendar: calendar()).ignore();
    if (_lines.isNotEmpty) core.openChatLines(_number, _lines.map(_said).toList()).ignore();
    if (_heldOlder != null) _put(_held.values, const []).ignore();
    for (final (m, :flat) in _sends.values) {
      core.openChatSends(_number, said(m, flat: flat)).ignore();
    }
  }

  void end() {
    _ended = true;
    unawaited(_news.cancel());
    _core.remove(_part);
    _core.openChatEnd(_number).ignore();
    for (final (m, flat: _) in _sends.values) {
      letGo(m);
    }
  }

  /// It is found to be of another [kind], or is to be shown otherwise.
  void become(ChatKind kind, {required bool folds, required bool flat}) {
    if (flat != _flat) {
      _flat = flat;
      if (_heldOlder != null) _put(_held.values, const []).ignore();
    }
    if ((kind, folds) == (_kind, _folds)) return;
    _kind = kind;
    _folds = folds;
    _core.openChatAs(chat: _number, kind: kind, folds: folds).ignore();
  }

  Future<void>? _looking;
  OpenReading? _request;

  OpenReading _step(PageReadEvent event, {bool read = false, int count = 0}) =>
      _request = chatReading(previous: _request, event: event, read: read, closed: _ended, limit: limit, count: count,
          front: event == PageReadEvent.shown && !_ended && inFront());

  /// Requests share the phone handle. The core carries the read mark across a superseded or failed page.
  Future<void> look({bool read = false}) {
    _step(PageReadEvent.asked, read: read);
    return _looking ??= _look().whenComplete(() {
      _looking = null;
      return _request!.again && !_ended ? look() : null;
    });
  }

  Future<void> _look() async {
    while (_step(PageReadEvent.begin).proceed) {
      onLook();
      try {
        final list = _own ? null : await Sms.instance.messages(thread, limit: _request!.asked);
        final page = _step(PageReadEvent.received, count: list?.length ?? 0);
        if (!page.proceed) continue;
        if (list != null) await _hand(list, older: page.older);
        if (_ended) return;
        onNews(null);
      } catch (_) {
        if (_step(PageReadEvent.failed).fail) rethrow;
        continue;
      }
      if (_step(PageReadEvent.shown).mark && await _core.openChatRead(_number)) unawaited(Sms.instance.markRead(thread));
    }
  }

  /// Hands over what is new in [list], the newest first.
  Future<void> _hand(List<Message> list, {required bool older}) async {
    final was = _held;
    _held = {
      for (final m in list) m.key: switch (was[m.key]) { final had? when had.same(m) => had, _ => m },
    };
    final put = [for (final MapEntry(:key, :value) in _held.entries) if (!identical(value, was[key])) value];
    final gone = [for (final key in was.keys) if (!_held.containsKey(key)) key];
    if (put.isEmpty && gone.isEmpty && older == _heldOlder) return;
    _heldOlder = older;
    await _put(put, gone);
    // What the core does not go by, such as why one was not sent, is no news of its own.
    final changed = {for (final m in put) if (was.containsKey(m.key)) m.key};
    if (changed.isEmpty) return;
    rows = [for (final row in rows) changed.contains(row.message.key) ? ShownRow(row.key, _held[row.message.key] ?? row.message, row.look) : row];
    messages = [for (final row in rows) row.message];
  }

  Future<void> _put(Iterable<Message> newestFirst, List<String> gone) =>
      _core.openChatPut(chat: _number, put: [for (final m in newestFirst) said(m, flat: _flat, handed: true, writers: writers)].reversed.toList(), gone: gone, older: _heldOlder);

  /// Reads [step] messages more from before those that are here.
  Future<void> readOlder(int step) {
    limit += step;
    return _own ? _core.openChatOlder(_number, step) : look();
  }

  /// Shows [m], just written, until it comes as sent.
  void send(Message m, {required bool flat}) {
    _sends[m.key] = (m, flat: flat);
    _core.openChatSends(_number, said(m, flat: flat)).ignore();
  }

  /// A visible message stays in the source until its device confirms deletion.
  /// Returns false for a duplicate animation callback while the first is pending.
  Future<bool> delete(Message m) async {
    final request = await _core.openChatDelete(chat: _number, key: m.key, at: m.date.millisecondsSinceEpoch, words: m.body);
    final ticket = request.ticket;
    if (ticket == null || _ended) return !request.busy;
    var accepted = false;
    try {
      await Sms.instance.deleteMessage(m);
      accepted = true;
    } finally {
      if (!_ended) {
        try {
          final dropped = await _core.openChatDeleted(chat: _number, ticket: ticket, accepted: accepted);
          if (dropped && identical(_held[m.key], m)) _held.remove(m.key);
        } on CoreFault {
          // A restarted page reads the store again. Never repeat the delete.
        }
      }
    }
    return true;
  }

  /// Takes [m] away. Where it turns out to be there still the next look has it again.
  Future<void> drop(Message m) async {
    try {
      for (var failures = 1;; failures++) {
        try {
          await _core.openChatPut(chat: _number, put: const [], gone: [m.key], older: null);
          return;
        } on CoreFault {
          if (!chatRetryDrop(failures)) rethrow;
        }
      }
    } finally {
      _held.remove(m.key);
      if (_sends.remove(m.key) case (final sent, flat: _)?) letGo(sent);
    }
  }

  /// The [lines] that stand among the messages of their time and are none.
  void setLines(List<Message> lines) {
    if (lines.length == _lines.length && lines.indexed.every((it) => it.$2.same(_lines[it.$1]))) return;
    _lines = lines;
    _lineOf.addAll({for (final m in lines) m.key: m});
    _core.openChatLines(_number, lines.map(_said).toList()).ignore();
  }

  Said _said(Message m) => said(m, flat: _flat, handed: true);

  /// [m] as the core has the messages of any chat.
  static Said said(Message m, {required bool flat, bool handed = false, Set<String>? writers}) {
    final at = m.date.millisecondsSinceEpoch;
    final marks = chatPhoneMarks((
      outgoing: m.outgoing, state: m.state, kind: m.kind, via: m.via, notice: m.notice,
      flat: flat, handed: handed, address: m.address, at: at, reactions: m.reactions,
    ));
    if (marks.writer) writers?.add(m.address);
    return (
      key: m.key, at: at, who: m.address, via: '', flat: marks.flat, stage: marks.stage,
      words: m.body, files: m.attachments.isNotEmpty, line: marks.line,
      read: m.read, edited: m.edited, reactions: marks.reactions,
    );
  }

  void _take(OpenNews news) {
    final anew = {...news.gone, for (final r in news.rows) r.key};
    final was = <String, Message>{}, kept = <ShownRow>[];
    for (final row in rows) {
      if (news.whole || anew.contains(row.key)) {
        was[row.key] = row.message;
      } else {
        kept.add(row);
      }
    }
    final next = <ShownRow>[];
    var from = 0;
    for (final r in news.rows) {
      while (next.length < r.index) {
        next.add(kept[from++]);
      }
      final message = _messageOf(r, was[r.key]);
      MessageFormat.remember(message, ChatMapData.said(message).text, r.formatted);
      next.add(ShownRow(r.key, message, r.look));
    }
    next.addAll(kept.skip(from));
    rows = next;
    older = news.older;
    final had = messages;
    if (had == null || had.length != next.length || news.rows.any((r) => !identical(had[r.index], next[r.index].message))) {
      messages = [for (final row in next) row.message];
    }
    final sent = [for (final key in news.settled) ?_sends.remove(key)?.$1];
    onNews(news);
    sent.forEach(letGo);
  }

  /// The message of a row, and the one it had where that says the same.
  Message _messageOf(OpenRow r, Message? had) {
    final now = switch (r.own) {
      final own? => Message.from(UsernameChats.phoneRow(UsernameChats.app?[thread]?.address ?? '', own)),
      _ => _held[r.message] ?? _sends[r.message]?.$1 ?? _lineOf[r.message] ?? had!,
    };
    return had != null && had.same(now) ? had : now;
  }
}
