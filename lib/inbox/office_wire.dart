/// The versioned subset of the inbox model used by the two directory clients.
/// Chat and message IDs remain strings, even when a service returns digits.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:uplink_core/uplink_core.dart' as core;

import 'office_runtime.dart';

abstract final class OfficeWire {
  static const version = 1;
  static Map<String, Object?> contact(InboxContact c) => {'id': c.id, 'name': c.name, 'avatar': c.avatar, 'handle': c.handle, 'lookup': c.fromLookup};
  static InboxContact person(String service, Map c) =>
      InboxContact(network: service, id: c['id'], name: c['name'], avatar: c['avatar'], handle: c['handle'], fromLookup: c['lookup']);
  static Map<String, Object?> chat(InboxChat c) => {
    'id': c.id,
    'title': c.title,
    'avatar': c.avatar,
    'date': c.date.microsecondsSinceEpoch,
    'snippet': c.snippet,
    'unread': c.unread,
    'group': c.group,
    'mine': c.lastFromMe,
    'muted': c.muted,
    'service': c.service,
    'stranger': c.stranger,
    'cold': c.cold,
    'flag': c.flag,
    'pinned': c.pinned,
  };
  static InboxChat conversation(String service, Map c) => InboxChat(
    network: service,
    id: c['id'],
    title: c['title'],
    avatar: c['avatar'],
    date: DateTime.fromMicrosecondsSinceEpoch(c['date']),
    snippet: c['snippet'],
    unread: c['unread'],
    group: c['group'],
    lastFromMe: c['mine'],
    muted: c['muted'],
    service: c['service'],
    stranger: c['stranger'],
    cold: c['cold'],
    flag: c['flag'],
    pinned: c['pinned'],
  );
  static Map<String, Object?> encode(InboxMessage m) => {
    'id': m.id,
    'text': m.text,
    'date': m.date.microsecondsSinceEpoch,
    'mine': m.mine,
    'sender': m.sender,
    'senderId': m.senderId,
    'state': m.state,
    'replyTo': m.replyTo,
    'replyText': m.replyText,
    'replySender': m.replySender,
    'thread': m.thread,
    'event': m.event,
    'edited': m.edited,
    'versions': m.versions,
    'media': [
      for (final a in m.media) {'kind': a.kind, 'file': a.fileId, 'path': a.path, 'name': a.name},
    ],
    'reactions': [
      for (final r in m.reactions) {'emoji': r.emoji, 'mine': r.mine, 'count': r.count},
    ],
  };
  static InboxMessage decode(Map m) => InboxMessage(
    id: m['id'],
    text: m['text'],
    date: DateTime.fromMicrosecondsSinceEpoch(m['date']),
    mine: m['mine'],
    sender: m['sender'],
    senderId: m['senderId'],
    state: m['state'],
    replyTo: m['replyTo'],
    replyText: m['replyText'],
    replySender: m['replySender'],
    thread: m['thread'],
    event: m['event'],
    edited: m['edited'],
    versions: List<String>.from(m['versions']),
    media: [for (final a in m['media']) InboxMedia(kind: a['kind'], fileId: a['file'], path: a['path'], name: a['name'])],
    reactions: [for (final r in m['reactions']) InboxReaction(emoji: r['emoji'], mine: r['mine'], count: r['count'])],
  );
}

/// The visible v1 projection. Only the core chooses which rows to replace
/// and when the last account's display must be cleared.
class OfficeView {
  InboxState state = InboxState.unavailable;
  InboxStep step = InboxStep.none;
  String? account, identity, fault;
  TeamsCode? code;
  DateTime? paused;
  List<InboxChat> chats = const [];
  final messages = <String, List<InboxMessage>>{};
  final faces = <String, String>{};

  void show(String id, Map event) {
    state = InboxState.values.byName(event['state']);
    step = InboxStep.values.byName(event['step']);
    account = event['account'];
    identity = event['identity'];
    fault = event['error'];
    final c = event['code'];
    code = c == null ? null : TeamsCode(user: c['user'], page: c['page'], until: DateTime.fromMillisecondsSinceEpoch(c['until']));
    paused = event['paused'] == null ? null : DateTime.fromMillisecondsSinceEpoch(event['paused']);
    if (event['chats'] != null) chats = [for (final c in event['chats']) OfficeWire.conversation(id, c)];
    for (final chat in event['gone'] ?? const []) {
      messages.remove(chat);
    }
    for (final entry in ((event['messages'] as Map?) ?? const {}).entries) {
      messages[entry.key] = [for (final m in entry.value) OfficeWire.decode(m)];
    }
    if (event['faces'] is Map) faces.addAll(Map<String, String>.from(event['faces']));
    if (event['forget'] == true) {
      messages.clear();
      faces.clear();
    }
  }
}

/// Each child gets a private core seat. Old installed binaries answer v1
/// directly. New ones relay device results and carry out the core's IO.
class OfficeChannel {
  OfficeChannel(this.running, this.write, this.event, this.lost);
  final core.Core running;
  final void Function(String) write;
  final void Function(Map) event;
  final void Function() lost;
  static int _last = 0;
  final _seat = ++_last;
  int _serial = 0;
  final _waiting = <int, Completer<Object?>>{};
  bool _closed = false;

  Future<void> input(String line) async {
    if (_closed) return;
    try {
      for (final text in await running.officeTurn(_seat, line)) {
        if (_closed) return;
        final frame = jsonDecode(text) as Map;
        if (frame['io'] != null) {
          write(text);
        } else if (frame['reply'] case final int key) {
          final pending = _waiting.remove(key);
          if (frame['permission'] is String) {
            pending?.completeError(LookupPermission(frame['permission']));
          } else if (frame['failed'] == true) {
            pending?.completeError(StateError('Adapter request failed'));
          } else {
            pending?.complete(frame['result']);
          }
        } else {
          event(frame);
        }
      }
    } catch (_) {
      if (!_closed) lost();
    }
  }

  Future<Object?> send(String op, Map<String, Object?> args, {Duration? timeout}) async {
    final key = ++_serial;
    final message = core.officeLetter(seq: key, op: op, args: jsonEncode(args));
    final pending = _waiting[key] = Completer<Object?>();
    try {
      write(message.text);
      return await pending.future.timeout(timeout ?? Duration(milliseconds: message.ms));
    } finally {
      _waiting.remove(key);
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    for (final pending in _waiting.values) {
      pending.completeError(StateError('Disconnected'));
    }
    _waiting.clear();
    running.officeTurn(_seat, '{"op":"end"}').ignore();
  }
}

/// The same typed view and requests over a helper's private pipes or the
/// in-process device handles of an adapter test.
mixin OfficeQueries {
  String get id;
  String get clientId;
  late final plan = core.officePlan(id: id, client: clientId, temp: Directory.systemTemp.path);
  OfficeView view = OfficeView();
  Future<Object?> request(String op, [Map<String, Object?> args = const {}]);
  Set<String> get hiddenFromDirectory;
  InboxState get state => view.state;
  InboxStep get step => view.step;
  String? get account => view.account;
  String? get portableAccountId => view.identity;
  String? get error => view.fault;
  TeamsCode? get code => view.code;
  List<InboxChat> get chats => view.chats;
  String? faceOf(String user) => view.faces[user];
  List<InboxMessage> messagesOf(String chat) => view.messages[chat] ?? const [];
  set watching(String? chat) => unawaited(request('watch', {'chat': chat}));
  bool get canReply => true;
  bool get canReact => true;
  Future<void> load(String chat, {bool older = false}) async {
    await request('load', {'chat': chat, 'older': older});
  }

  Future<void> markRead(String chat) async {
    await request('read', {'chat': chat});
  }

  Future<void> send(String chat, String text) async {
    await request('send', {'chat': chat, 'text': text});
  }

  Future<void> reply(String chat, String message, String text) async {
    await request('reply', {'chat': chat, 'message': message, 'text': text});
  }

  Future<void> react(String chat, String message, String emoji, {bool remove = false}) async {
    await request('react', {'chat': chat, 'message': message, 'emoji': emoji, 'remove': remove});
  }

  bool canDeleteForEveryone(String chat, InboxMessage message) => core.officeDelete(mine: message.mine, sent: message.state == 'sent', googleAdapter: false);
  Future<void> deleteMessage(String chat, String message, {bool forEveryone = false}) async {
    await request('delete', {'chat': chat, 'message': message, 'everyone': forEveryone});
  }

  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) => people('lookup', query);
  Future<List<InboxContact>> people(String op, String query) async {
    final result = await request(op, {'query': query, 'hidden': hiddenFromDirectory.toList()});
    return [for (final c in core.officePeople(jsonEncode(result), hiddenFromDirectory.toList())) OfficeWire.person(id, jsonDecode(c))];
  }

  Future<String?> openDirectory(InboxContact contact) async =>
      await request('chat', {'contact': OfficeWire.contact(contact), 'hidden': hiddenFromDirectory.toList()}) as String?;
  core.OfficeTarget target(InboxContact contact) =>
      core.officeTarget(id: id, network: contact.network, contact: contact.id, hidden: hiddenFromDirectory.contains(contact.id));
}

/// A private office channel with the device handles in the same isolate.
class OfficeLoop {
  OfficeLoop(core.Core running, HttpClient? client, void Function(Map) event, void Function() lost) {
    _ports = OfficePorts(_receive, client);
    channel = OfficeChannel(running, _write, event, lost);
  }

  late final OfficePorts _ports;
  late final OfficeChannel channel;
  void _receive(Map packet) => unawaited(channel.input(jsonEncode({'office': packet})));
  void _write(String text) {
    final packet = jsonDecode(text) as Map;
    if (packet['io'] case final Map task) {
      unawaited(_ports.perform(task));
    } else {
      _receive(packet);
    }
  }

  void dispose() {
    _ports.dispose();
    channel.dispose();
  }
}

/// Headless adapter entry point. The installed binaries only need [OfficePorts].
abstract class OfficeLocal with OfficeQueries {
  OfficeLocal(this.id, this.clientId, this._options, HttpClient? client, this.soon) {
    _loop = OfficeLoop(_core, client, _event, dispose);
  }
  @override
  final String id, clientId;
  final Map<String, Object?> _options;
  final bool soon;
  final _core = core.Core(_Host());
  late final OfficeLoop _loop;
  AdapterSession? _app;
  Completer<void>? _signIn;
  void Function()? changed;
  @override
  Set<String> hiddenFromDirectory = {};
  Future<void>? get pending => _signIn?.future;
  DateTime? get pausedUntil => view.paused;
  bool get configured => plan.available;
  bool acceptsLookup(String q) => core.linkedAcceptsLookup(q);
  void _event(Map frame) {
    if (frame['session'] case final String saved) {
      _app?.set(plan.key, saved);
    } else {
      view.show(id, frame);
      if (view.state == InboxState.signingIn) {
        _signIn ??= Completer<void>();
      } else {
        _signIn?.complete();
        _signIn = null;
      }
      changed?.call();
    }
  }

  Future<void> start(AdapterSession app) async {
    _app = app;
    await _loop.channel.send('start', {
      'version': plan.version,
      'provider': id,
      'clientId': clientId,
      'session': app.choice(plan.key, ''),
      'folder': plan.folder,
      'clean': false,
      ..._options,
    });
  }

  @override
  Future<Object?> request(String op, [Map<String, Object?> args = const {}]) async {
    if (_app == null) await start(AdapterSession(id));
    return _loop.channel.send(op, args);
  }

  Future<void> cancel() async {
    await request('cancel');
  }

  Future<void> refresh() async {
    await request('refresh');
  }

  Future<void> signOut() async {
    await request('signOut');
  }

  Future<void> clearLeft(AdapterSession app) async {
    await request('clearLeft', {'session': app.choice(plan.key, '')});
  }

  Future<List<InboxContact>> findPeople(String query) => people('find', query);
  Future<String?> chatWith(InboxContact person) async => target(person) == core.OfficeTarget.directory ? openDirectory(person) : null;
  void dispose() {
    changed = null;
    _loop.dispose();
    _core.end().ignore();
  }
}

class _Host implements core.Host {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
