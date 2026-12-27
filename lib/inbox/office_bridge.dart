/// App-side interface to an optional, independently compiled client. No HTTP,
/// account discovery or provider code runs when browsing Connections.
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' show helperRestart;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../app/app_seen.dart';
import '../files/received_file.dart';
import '../platform_info.dart';
import 'helper_store.dart';
import 'helper_watch.dart';
import 'office_flutter.dart';
import 'office_wire.dart';

abstract class OfficeBridge extends InboxNetwork {
  OfficeBridge(this.id, this.name, this.clientId);
  @override
  final String id;
  @override
  final String name;
  final String clientId;
  @override
  String get helperName => id;
  String get _key => '${id}_session';
  @override
  Future<bool> keptHere(AppState app) async => app.choice(_key, '').isNotEmpty;
  @override
  bool get wanting => clientId.isNotEmpty && super.wanting;
  @override
  InboxState get state => _state;
  InboxState _state = InboxState.unavailable;
  @override
  InboxStep get step => _step;
  InboxStep _step = InboxStep.none;
  String? _error;

  /// What the adapter itself said was wrong with the service, last; [_error] may also be of one question asked of it.
  String? _fault;
  @override
  String? get error => clientId.isEmpty ? 'This build has no $name app ID.' : _error ?? HelperStore.instance.error(id);
  @override
  String? get account => _account;
  final _faces = <String, String>{};
  @override
  String? faceOf(String user) => _faces[user];
  String? _account, portableAccountId;
  TeamsCode? code;
  @override
  List<InboxChat> get chats => _chats;
  List<InboxChat> _chats = const [];
  final _messages = <String, List<InboxMessage>>{};
  @override
  List<InboxMessage> messagesOf(String chatId) => _messages[chatId] ?? const [];
  Process? _child;
  int _serial = 0;
  AppState? _store;
  final _waiting = <int, Completer<Object?>>{};
  bool _disposed = false;
  String? _folder;

  /// The next start of one that stopped by itself, how many times in a row it has, and when it was last started.
  Timer? _again;
  int _ends = 0;
  DateTime? _up;

  /// The start under way, whoever asked for it: the person, the app, or its own after an end. [disconnect] is after none.
  Future<void>? _starting;
  @override
  Future<void> start(AppState app) {
    if (_starting case final going?) return going;
    late final Future<void> mine;
    return mine = _starting = _start(app).whenComplete(() {
      if (identical(_starting, mine)) _starting = null;
    });
  }

  int _run = 0;

  Future<void> _start(AppState app) async {
    if (_child != null || _disposed) return;
    _again?.cancel();
    _store = app;
    if (clientId.isEmpty) return;
    _error = null;
    final run = _run;
    // Let go of, or switched off, while the adapter was fetched and begun.
    bool dropped() => _disposed || run != _run;
    Process? begun;
    try {
      final path = await HelperStore.instance.locate(
        id,
        beside: [
          if (!kReleaseMode && !HelperStore.instance.offers(id)) '${Directory.current.path}/build/adapters/$id-sidecar${PlatformInfo.isWindows ? ".exe" : ""}',
        ],
      );
      if (dropped()) return;
      if (path == null) {
        _error = HelperStore.instance.error(id) ?? '$name is unavailable in this build.';
        notifyListeners();
        return;
      }
      final child = await Process.start(path, const []);
      if (dropped()) {
        child.kill();
        return;
      }
      _child = begun = child;
      _up = DateTime.now();
      child.stderr.drain<void>();
      child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (_child != child) return;
              try {
                _event(jsonDecode(line) as Map);
              } catch (_) {
                _close(failed: true);
              }
            },
            onDone: () {
              if (_child == child) _close(failed: true);
            },
            onError: (Object e) {
              if (_child == child) _close(failed: true);
            },
          );
      AppSeen.follow();
      AppSeen.now.addListener(_visible);
      if (id == 'teams') _folder = '${Directory.systemTemp.path}/ghost-teams';
      final version = await _ask('start', {
        'version': OfficeWire.version,
        'provider': id,
        'session': app.choice(_key, ''),
        'clientId': clientId,
        if (id == 'googlechat') 'clientSecret': const String.fromEnvironment('GHOST_GCHAT_CLIENT_SECRET'),
        if (_folder != null) 'folder': _folder,
        'visible': AppSeen.now.value,
      }).timeout(const Duration(seconds: 10));
      // One that ended meanwhile has been seen to by then.
      if (version != OfficeWire.version && _child == child) _close(failed: true);
    } catch (_) {
      if (!dropped() && _child == begun) _close(failed: true);
    }
  }

  void _event(Map event) {
    if (event.containsKey('session')) {
      _store?.set(_key, event['session']);
    } else if (event.containsKey('reply')) {
      final completer = _waiting.remove(event['reply']);
      if (event['permission'] is String) {
        completer?.completeError(LookupPermission(event['permission']));
      } else if (event['failed'] == true) {
        completer?.completeError(StateError('The $name request failed.'));
      } else {
        completer?.complete(event['result']);
        // One question went wrong, and one since has not.
        if (_error == _askFailed) {
          _error = _fault;
          notifyListeners();
        }
      }
    } else {
      _state = InboxState.values.byName(event['state']);
      _step = InboxStep.values.byName(event['step']);
      _account = event['account'];
      portableAccountId = event['identity'];
      _error = _fault = event['error'];
      final c = event['code'];
      code = c == null ? null : TeamsCode(user: c['user'], page: c['page'], until: DateTime.fromMillisecondsSinceEpoch(c['until']));
      if (event['chats'] != null) {
        _chats = [for (final c in event['chats']) OfficeWire.conversation(id, c)];
        final live = _chats.map((c) => c.id).toSet();
        _messages.removeWhere((chat, _) => !live.contains(chat));
      }
      for (final entry in ((event['messages'] as Map?) ?? const {}).entries) {
        _messages[entry.key] = [for (final m in entry.value) OfficeWire.decode(m)];
      }
      if (event['faces'] is Map) _faces.addAll(Map<String, String>.from(event['faces']));
      if (_state != InboxState.ready) {
        _messages.clear();
        _faces.clear();
      }
      notifyListeners();
    }
  }

  String get _askFailed => 'Could not complete the request to $name.';

  /// Whether the adapter still hears what it is told: one that hangs says nothing, and looks as well as ever.
  Future<bool> _hears() async {
    final child = _child;
    if (child == null) return false;
    final key = ++_serial;
    final pending = _waiting[key] = Completer<Object?>();
    try {
      child.stdin.writeln(jsonEncode({'id': key, 'op': 'visible', 'visible': AppSeen.now.value}));
      await pending.future.timeout(hangs);
    } on TimeoutException {
      return false;
    } catch (_) {
      // An answer all the same, unless it ended.
    } finally {
      _waiting.remove(key);
    }
    return _child == child;
  }

  /// How long the adapter has to say that it heard; a test's own.
  @visibleForTesting
  static Duration hangs = const Duration(seconds: 20);

  Future<Object?> _ask(String op, [Map<String, Object?> args = const {}]) async {
    final child = _child;
    if (child == null) {
      if (op == 'send' || op == 'reply') sendFailed();
      return null;
    }
    final key = ++_serial;
    final pending = _waiting[key] = Completer<Object?>();
    try {
      child.stdin.writeln(jsonEncode({'id': key, 'op': op, ...args}));
      return await pending.future.timeout(const Duration(minutes: 2));
    } on LookupPermission {
      rethrow;
    } catch (_) {
      if (op == 'send' || op == 'reply') sendFailed();
      if (_child == child) {
        _error = _askFailed;
        notifyListeners();
      }
      return null;
    } finally {
      _waiting.remove(key);
    }
  }

  void _visible() => unawaited(_ask('visible', {'visible': AppSeen.now.value}));
  @override
  set watching(String? chat) => unawaited(_ask('watch', {'chat': chat}));
  @override
  Future<void> load(String chat, {bool older = false}) async {
    await _ask('load', {'chat': chat, 'older': older});
  }

  @override
  Future<void> markRead(String chat) async {
    await _ask('read', {'chat': chat});
  }

  @override
  bool get canReply => true;
  @override
  bool get canReact => true;
  @override
  Future<void> send(String chat, String text) async {
    await _ask('send', {'chat': chat, 'text': text});
  }

  @override
  Future<void> reply(String chatId, String messageId, String text) async {
    await _ask('reply', {'chat': chatId, 'message': messageId, 'text': text});
  }

  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async {
    await _ask('react', {'chat': chatId, 'message': messageId, 'emoji': emoji, 'remove': remove});
  }

  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => message.mine && message.state == 'sent';
  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    await _ask('delete', {'chat': chatId, 'message': messageId, 'everyone': forEveryone});
  }

  @override
  Future<List<InboxContact>> findPeople(String query) async => [...await super.findPeople(query), if (id == 'teams') ...await _people('find', query)];
  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) => _people('lookup', query);
  Future<List<InboxContact>> _people(String op, String query) async {
    final people = await _ask(op, {'query': query, 'hidden': hiddenFromDirectory.toList()});
    return [
      for (final c in people as List? ?? const [])
        if (!hiddenFromDirectory.contains(c['id'])) OfficeWire.person(id, c),
    ];
  }

  @override
  Future<String?> chatWith(InboxContact contact) async {
    if (!contact.id.startsWith('users/')) return super.chatWith(contact);
    if (contact.network != id || hiddenFromDirectory.contains(contact.id)) return null;
    return await _ask('chat', {'contact': OfficeWire.contact(contact), 'hidden': hiddenFromDirectory.toList()}) as String?;
  }

  @override
  Future<void> signOut() async {
    await _ask('signOut');
    (_store ?? listStore)?.set(_key, '');
  }

  // --- whether the service still answers (lib/inbox/connection_check.dart) -------------------------------------------

  @override
  bool get canPing => true;

  /// The adapter asks the service for the chats every half minute (every three with the app put away) and says when that
  /// fails, so having said nothing it was answered. One that no longer hears is ended, and started again. Where the
  /// person asks, the newest chat is asked for.
  @override
  Future<LinkAnswer?> ping({bool now = false}) async {
    final child = _child;
    if (child == null) throw StateError('$name isn\'t running');
    if (!await _hears()) {
      if (_child == child) _close(failed: true);
      throw StateError('$name isn\'t running');
    }
    final asked = DateTime.now();
    final one = _chats.firstOrNull;
    if (now && one != null) await load(one.id);
    final well = _state == InboxState.ready && _fault == null;
    // It has no connection of its own to lose: each question is one, so what may be missing is the answer.
    return LinkAnswer(connected: true, answered: well, heard: well ? DateTime.now() : null, took: well && now && one != null ? DateTime.now().difference(asked) : null);
  }

  void disconnect() {
    _run++;
    _starting = null;
    _close();
  }

  void _close({bool failed = false}) {
    _again?.cancel();
    _again = null;
    if (failed) _startLater();
    AppSeen.now.removeListener(_visible);
    final child = _child;
    _child = null;
    child?.kill();
    for (final reply in _waiting.values) {
      reply.completeError(StateError('Disconnected'));
    }
    _waiting.clear();
    _account = portableAccountId = null;
    code = null;
    _state = InboxState.unavailable;
    _step = InboxStep.none;
    _chats = const [];
    _messages.clear();
    _faces.clear();
    _fault = null;
    _error = failed ? 'The $name adapter stopped. Reconnect to try again.' : null;
    if (!_disposed) notifyListeners();
  }

  /// One that stopped by itself is started again, later each time, where it is switched on and was signed in to: its
  /// chats were gone until the person switched it off and on.
  void _startLater() {
    final up = _up, store = _store;
    _up = null;
    bool wanted() => !_disposed && store != null && store.choice('inbox_on_$id', '') == 'on' && store.choice(_key, '').isNotEmpty;
    final retry = helperRestart(ends: _ends, ran: up == null ? null : DateTime.now().difference(up).inMilliseconds, on: wanted());
    _ends = retry.ends;
    if (retry.waitMs == null) return;
    _again = Timer(HelperWatch.waitAfter(_ends), () {
      if (wanted()) unawaited(start(store!));
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    super.dispose();
  }
}

class TeamsBridge extends OfficeBridge implements TeamsConnection {
  TeamsBridge({String clientId = const String.fromEnvironment('GHOST_TEAMS_CLIENT_ID')}) : super('teams', 'Microsoft Teams', clientId);
  @override
  Future<TeamsCode?> begin() async {
    await _ask('begin');
    return code;
  }

  @override
  void cancel() => unawaited(_ask('cancel'));
  @override
  String get lookupHint => 'Work name or email address';
  @override
  List<String> get reactionChoices => const ['👍', '❤️', '😂', '😮', '😢', '😡', '🙏', '🔥', '🎉'];
  @override
  bool get anyReaction => false;
  @override
  void wantFile(int fileId) => unawaited(fileOf(fileId));
  @override
  Future<String?>? bring(int fileId) => fileOf(fileId);
  @override
  Future<String?> fileOf(int fileId) async {
    final path = await _ask('file', {'file': fileId});
    if (path == null || path != '$_folder/$fileId.img') return null;
    await markFromInternet(path as String);
    return path;
  }
}

class GoogleChatBridge extends OfficeBridge implements GoogleChatConnection {
  GoogleChatBridge({String clientId = const String.fromEnvironment('GHOST_GCHAT_CLIENT_ID')}) : super('googlechat', 'Google Chat', clientId);
  @override
  Future<String?> begin() async => await _ask('begin') as String?;
  @override
  Future<void> cancel() async {
    await _ask('cancel');
  }

  @override
  String get lookupHint => 'Google Workspace directory · name or email';
  @override
  bool get hasThreads => true;
  @override
  bool threadsIn(String chatId) => chatById(chatId)?.group ?? false;
}
