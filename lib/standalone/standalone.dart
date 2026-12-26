import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../me/me.dart' show Me;
import '../platform_info.dart';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' show CoreRefusal;
import 'package:uplink_crypto/aside.dart';
import '../desktop/desk_voice.dart';
import '../desktop/platform.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart' show Friends;
import 'package:uplink_crypto/crypto.dart';
import '../sms.dart';
import 'bookkeeping.dart';
import 'chat_notice.dart';
import 'chats.dart';
import 'friend_directory.dart';
import 'store.dart';
import 'store_files.dart';

/// Uplink on an iPhone of its own.
///
/// iOS lets no app read or send texts (outside the EU, where iOS 26 gives the default messaging app a framework for
/// it), and the Google Messages bridge needs an Android phone running Google Messages. So here there are no texts:
/// people are reached by username, over the relay server, sealed as the phone seals its routes' packets.
///
/// This stands where the Android phone's channel stands ([SmsCalls]): the same calls by the same names, answered
/// here, so the phone's own screens and start-up run unchanged ([Sms.standalone]).
///
/// - **Who this iPhone is**: a P-256 key made here, kept in the Keychain ([NetKeys]); the same arithmetic the phone's
///   E2eCrypto does, so an iPhone and an Android phone seal to each other.
/// - **Friends by username** ([Buddies]): their list is kept here, and each one's sealing key is made here from it,
///   as android Buddies.kt does. Each friend is a conversation, addressed `@username` ([FriendDirectory.addressOf]), so what
///   [Friends] does for a phone-number friend (send, acknowledge, take back) it does for them.
/// - **The conversations** are the core's to keep ([UsernameChats]): what was written and what came, and each one's read,
///   archived, pinned and muted.
///
/// Where all of that is kept is [StandaloneStore] (store.dart): a folder and the Keychain here, a browser's own store
/// for the app in a web page, which runs these same calls (lib/web).
class StandaloneCalls implements SmsCalls {
  /// Kept in [dir], and in the Keychain where [keychain] (a build for a device; a test keeps it all in the folder).
  StandaloneCalls(Directory dir, {bool keychain = true, SmsCalls? updates}) : this.on(StandaloneFiles(dir, keychain: keychain), updates: updates);

  /// Kept wherever [store] keeps things: a browser's own store (lib/web), which has no folder.
  StandaloneCalls.on(this.store, {SmsCalls? updates}) : _updates = updates {
    chats = UsernameChats(buddies: () => _buddyList, onRead: (address, at) => Friends.ifStarted?.noteRead(address, at), photos: true, notes: () => Me.instance.username != null);
  }

  /// Where the JSON, the identity's key and the secrets are kept (store.dart).
  final StandaloneStore store;

  /// Desktop updates belong to the computer even when no phone is linked.
  final SmsCalls? _updates;

  /// Who this iPhone is, once [load] has run; the person's choices; and the friends by username, as the JSON
  /// [Buddies] gave to be kept.
  NetKeys? _keys;
  Map<String, String> _prefs = {};
  String _directory = '[]';
  List<Buddy>? _decoded;
  String get _buddies => _directory;
  set _buddies(String value) {
    if (_directory == value) return;
    _directory = value;
    _decoded = null;
    chats.directoryChanged();
  }

  /// The conversations: every one an iPhone has is with a friend by username.
  late final UsernameChats chats;

  /// A friend's notification: what it says and when ([ChatNotice]), said by the computer's own notifications where it
  /// has them (a Mac: lib/desktop/notices.dart). An iPhone of its own shows none while it is open, and is woken by a
  /// push while it is closed (lib/standalone/wake.dart).
  late final ChatNotice notices = ChatNotice(chats, say: (n) => ChatNotice.onComputer?.call(n));

  /// Starts the app again: on a Mac a new copy of the app is opened and this one ends; an iPhone cannot, and says so
  /// (false), and the person is asked to. Never under a test.
  Future<bool> Function() restart = _restartHere;

  /// Opens a web address in this device's own browser, and says whether it could ([MacPlatform.openLink]); a page
  /// in a browser opens it beside itself (lib/web).
  Future<bool> Function(String url) openLink = MacPlatform.openLink;

  static Future<bool> _restartHere() async {
    if (PlatformInfo.environment.containsKey('FLUTTER_TEST') || !PlatformInfo.isMacOS) return false;
    // …/Uplink.app/Contents/MacOS/Uplink, three folders up.
    final app = File(PlatformInfo.resolvedExecutable).parent.parent.parent.path;
    if (!app.endsWith('.app')) return false;
    await Process.start('/bin/sh', ['-c', 'sleep 1; /usr/bin/open -n "\$0"', app], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// Where an iPhone keeps it: the app's Application Support folder, which iOS keeps and backs up. iOS gives a Flutter
  /// app no HOME, so the container is found from its tmp folder, which is in it.
  static Directory defaultDir() {
    final home = PlatformInfo.environment['HOME'] ?? Directory.systemTemp.parent.path;
    return Directory('$home/Library/Application Support/Ghost Messaging');
  }

  /// Throws [StoreLost] where what is kept is there and can't be opened (a browser's store, lib/web/store.dart): the
  /// page wipes it and the person signs in again, rather than this device quietly becoming someone new. Throws
  /// whatever else stopped it being read just now (a browser's store busy or full, a file that can't be read): this
  /// start is not made, and its caller says so and tries again ([loadAgain]). Started empty, its first write would
  /// have replaced the conversations it couldn't read.
  Future<void> load() async {
    await _load();
    UsernameChats.app = chats;
  }

  Future<void> _load() async {
    await store.open();
    _held = const {};
    _record = null;
    _due = _revised = false;
    _prefs = {};
    _buddies = '[]';
    final text = await store.readState();
    // An older version keeps the conversations in the record itself, and does again where it was put back since.
    var within = false, ours = false;
    if (text != null) {
      try {
        final record = text.length < _long ? _withoutChats(text) : await _withoutChatsAside(text);
        _prefs = {for (final e in ((record['prefs'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
        _buddies = (record['buddies'] as String?) ?? '[]';
        final revision = record['rev'] is String ? record['rev'] as String : null;
        _revised = revision != null;
        _record = _Record(revision, Map.of(_prefs), _buddies, text.length);
        within = record.containsKey('threads');
        ours = record['core'] == 1;
        await _readBeside();
      } catch (error) {
        // One that couldn't be read just now is left where it is, and stops the start.
        if (error is! FormatException && error is! TypeError) rethrow;
        _prefs = {};
        _buddies = '[]';
        _record = null;
        await store.unreadableState();
      }
    }
    _keys = await _identity();
    try {
      await chats.open(
        file: store.chatsFile,
        oldForm: store.oldChatsFile,
        blocks: await store.readBlocks(old: !ours),
        keepBlock: _keepBlock,
        marks: _prefs[_marks] ?? '',
        keepMarks: (marks) {
          _prefs[_marks] = marks;
          _save();
        },
        record: within ? utf8.encode(text!) : null,
        unreadable: store.unreadableState,
      );
    } on CoreRefusal {
      // Every block was sealed whole by this page: one that makes no sense says none of them can be trusted.
      if (store.chatsFile == null) throw StoreLost('chats');
      rethrow;
    }
    if (!within) return;
    // Written without them, now that they are kept twice over.
    _record = null;
    _save();
  }

  /// The choice the core keeps the person's words on conversations under.
  static const _marks = 'chat_marks';

  /// The record in [text], with no more of the conversations than that they were in it.
  static Map _withoutChats(String text) {
    final record = jsonDecode(text) as Map;
    if (record.containsKey('threads')) record['threads'] = null;
    return record;
  }

  static Future<Map> _withoutChatsAside(String text) => runAside(() => _withoutChats(text));

  /// [load], tried [tries] times a moment apart where what is kept couldn't be read just now; the last error where it
  /// never could, for the caller to say (StoreUnreadableNotice) rather than start with nothing. A store lost is not
  /// tried again.
  Future<void> loadAgain({int tries = 3, Duration apart = const Duration(milliseconds: 400)}) async {
    for (var i = 1;; i++) {
      try {
        return await load();
      } on StoreLost {
        rethrow;
      } on KeychainUnavailable {
        // A retry would ask for the same permission again.
        rethrow;
      } catch (_) {
        if (i >= tries) rethrow;
        await Future<void>.delayed(apart);
      }
    }
  }

  Future<NetKeys> _identity() async {
    final kept = await store.readIdentity();
    if (kept != null && kept.length == 64) {
      try {
        return NetKeys.fromScalar(NetCrypto.unhex(kept));
      } catch (_) {}
    }
    final made = NetKeys.generate();
    await store.writeIdentity(NetCrypto.hex(made.scalar));
    return made;
  }

  /// The write before this one: each waits for the last, so the file is never written by two at once.
  Future<void> _last = Future.value();

  /// Nothing more is kept ([close], or everything here wiped): what is asked to be written after is let go.
  bool _closed = false;
  bool get closed => _closed;

  /// Why everything here was wiped ('signed-out', 'removed'), for the page in a browser that loads again after
  /// (lib/web/app.dart); null where it wasn't.
  String? endNote;

  bool _queued = false;
  Timer? _preferences;

  /// Whether a choice or a friend is to be kept that the last write did not have; and the record as it was last read or
  /// written, null where the next write is the whole of it whatever has changed: there is none yet, or the write before
  /// failed.
  bool _due = false;
  _Record? _record;

  /// Whether the record says its revision, for the files beside it to name ([FolderStore]): from the first time there is
  /// something to keep there, so that a store that needs none is written as it always was.
  bool _revised = false;

  /// The core's blocks to be written, by name (a browser's: [StandaloneStore.writeBlock]).
  final _blocks = <String, Uint8List?>{};

  FolderStore? get _folder {
    final s = store;
    return s is FolderStore ? s : null;
  }

  /// Takes in what is kept beside the record just read. What can't be read, or goes with another record, is only older
  /// bookkeeping: the app starts without it.
  Future<void> _readBeside() async {
    final record = _record!, revision = record.revision, folder = _folder;
    if (revision == null || folder == null) return;
    for (final MapEntry(key: name, value: of) in Bookkeeping.files.entries) {
      final text = await folder.readBeside(name);
      if (text != null) _prefs.addAll(Bookkeeping.read(text, revision, of) ?? const {});
    }
    record.kept = Map.of(_prefs);
  }

  /// What is written beside the record for [prefs] and [buddies], by name, where nothing but bookkeeping has changed
  /// since it was written ([Bookkeeping.beside]); null where the record is to be written.
  Map<String, String>? _beside(Map<String, String> prefs, String buddies) {
    final record = _record;
    if (record == null || record.buddies != buddies || _folder == null) return null;
    final changes = Bookkeeping.beside(base: record.prefs, kept: record.kept, now: prefs);
    final texts = changes?.map((name, changes) => MapEntry(name, Bookkeeping.write(record.revision ?? '', changes)));
    if (texts == null || Bookkeeping.tooLong(texts['marks']?.length ?? 0, record.length)) return null;
    if (texts.isEmpty || record.revision != null) return texts;
    _revised = true;
    return null;
  }

  void _save() {
    if (_closed) return;
    _due = true;
    // Choices changed together, even across awaited platform calls.
    if (!_queued) _preferences ??= Timer(Duration.zero, _queueWrite);
  }

  void _keepBlock(String name, Uint8List? bytes) {
    if (_closed) return;
    _blocks[name] = bytes;
    if (!_queued) _queueWrite();
  }

  /// For a test: how many characters of the choices and the friends' list writes of the record have made into JSON.
  @visibleForTesting
  static int escaped = 0;

  // A browser keeps its spaces' messages with the choices, a hundred thousand characters for a busy one, and each was
  // made into JSON again for a word said in another. The long values of the last record made here are held with their
  // JSON, at most four million characters of it, which is used again while the value is the same.
  Map<String, ({String of, String json})> _held = const {};

  /// The record, to the letter as jsonEncode writes it: [prefs], [buddies], its [revision] where it says one, that the
  /// conversations are beside it (`history`), where an older version looks ([StandaloneStore.oldChatsFile]), and that no
  /// such version has written it since (`core`).
  String _compose(Map<String, String> prefs, String buddies, String? revision) {
    final had = _held, hold = _held = <String, ({String of, String json})>{};
    var room = 4 * 1024 * 1024;
    // `"key":"value"` for every one of [values], with commas between.
    String fresh(Map<String, String> values) {
      assert(() {
        escaped += values.entries.fold(0, (n, e) => n + e.key.length + e.value.length);
        return true;
      }());
      final json = jsonEncode(values);
      return json.substring(1, json.length - 1);
    }

    String long(String key, String value) {
      final was = had[key], json = was != null && was.of == value ? was.json : fresh({key: value});
      if (json.length <= room) {
        room -= json.length;
        hold[key] = (of: value, json: json);
      }
      return json;
    }

    final parts = <String>[], short = <String, String>{};
    void add() {
      if (short.isNotEmpty) parts.add(fresh(short));
      short.clear();
    }

    for (final MapEntry(:key, :value) in prefs.entries) {
      if (value.length < 4096) {
        short[key] = value;
      } else {
        add();
        parts.add(long(key, value));
      }
    }
    add();
    final friends = long('buddies', buddies), says = revision == null ? '' : '"rev":"$revision",';
    return '{"prefs":{${parts.join(',')}},$friends,$says"history":1,"core":1}';
  }

  /// The same record in UTF-8, made by a worker: made here, a long one held the screen for tens of milliseconds.
  static Future<Uint8List> _composeAside(Map<String, String> prefs, String buddies, String? revision) => runAside(
    () => Uint8List.fromList(JsonUtf8Encoder().convert({'prefs': prefs, 'buddies': buddies, 'rev': ?revision, 'history': 1, 'core': 1})),
  );

  /// From how many characters a folder's record is made by a worker. A shorter one is made here sooner than one starts.
  static const _long = 256 * 1024;

  /// Runs [write] once the writes before it are done. The caller can await it, or [flushed], for errors.
  Future<void> _write(Future<void> Function() write) {
    final writing = _last = _last.catchError((_) {}).then((_) => write());
    unawaited(writing.catchError((_) {}));
    return writing;
  }

  void _queueWrite() {
    _preferences?.cancel();
    _preferences = null;
    _queued = true;
    unawaited(_write(() async {
      _queued = false;
      try {
        // One that fails is written with the next.
        for (final name in [..._blocks.keys]) {
          final bytes = _blocks[name];
          await store.writeBlock(name, bytes);
          if (identical(_blocks[name], bytes)) _blocks.remove(name);
        }
      } finally {
        if (_due) await _writeRecord();
      }
    }).catchError((_) {}));
  }

  Future<void> _writeRecord() async {
    _due = false;
    final prefs = Map.of(_prefs), buddies = _buddies;
    try {
      final beside = _beside(prefs, buddies);
      if (beside != null) {
        for (final MapEntry(key: name, value: text) in beside.entries) {
          await _folder!.writeBeside(name, text);
        }
        _record!.kept = prefs;
        return;
      }
      final revision = _revised ? NetCrypto.hex(NetCrypto.randomBytes(8)) : null;
      final folder = _folder, length = prefs.values.fold(buddies.length, (n, value) => n + value.length);
      if (folder != null && length >= _long) {
        _held = const {};
        await folder.writeStateBytes(await _composeAside(prefs, buddies, revision));
      } else {
        await store.writeState(_compose(prefs, buddies, revision));
      }
      _record = _Record(revision, prefs, buddies, length);
    } catch (_) {
      // The next save has everything of this one.
      _record = null;
      _due = true;
      rethrow;
    }
    // All of it is in the record now. Where a file can't be deleted, it names a record that is gone.
    await _folder?.removeBeside().catchError((_) {});
  }

  /// Every write done: before the app starts again, before a page in a browser hands over to another tab of itself
  /// (lib/web), and for a test.
  Future<void> flushed() async {
    await chats.settled();
    while (true) {
      if (_preferences != null) _queueWrite();
      final writing = _last;
      await writing;
      if (identical(writing, _last) && _preferences == null) return;
    }
  }

  /// Nothing more is written from here: a page in a browser handing over to another tab, which will write the same
  /// store (lib/web/app.dart). What was asked before is still written ([flushed]).
  void close() {
    _closed = true;
    _preferences?.cancel();
    _preferences = null;
    _held = const {};
    store.close();
  }

  /// Everything this device keeps deleted: the conversations and choices, who it is, every secret (lib/account: signed
  /// out with everything deleted, or removed from the account from another device). What was being written is
  /// finished first, so it can't put back what is deleted; nothing is written after but, where it is given, [note]
  /// alone, for the welcome to say as the app starts again (lib/standalone/welcome.dart). A page in a browser keeps
  /// nothing at all, and is loaded again with the note instead ([endNote]).
  Future<void> wipe({String? note}) async {
    _closed = true;
    _preferences?.cancel();
    _preferences = null;
    await _last.catchError((_) {});
    _held = const {};
    _blocks.clear();
    await chats.close();
    await store.wipe();
    endNote = note;
    chats.friends.forgetPeers();
    _prefs = {};
    _buddies = '[]';
    await chats.open();
    if (note != null) {
      try {
        await store.writeState(jsonEncode({
          'prefs': {noteKey: note},
        }));
      } catch (_) {}
    }
  }

  /// The pref that carries why the app starts again with nothing ([wipe]), for the welcome to say.
  static const noteKey = 'acct_note';

  List<Buddy> get _buddyList => _decoded ??= _decodeBuddies();

  List<Buddy> _decodeBuddies() {
    try {
      return [for (final j in jsonDecode(_buddies) as List) ?Buddy.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }

  // --- the calls ---------------------------------------------------------------------------------------------------

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final a = arguments is Map ? arguments : const {};
    return (await _answer(method, a)) as T?;
  }

  /// Answers one of the phone's calls by its name, in the shape the phone answers in.
  Future<Object?> _answer(String method, Map a) async {
    int thread() => (a['thread'] as num).toInt();
    switch (method) {
      case 'update' || 'updateCheck' || 'updateInstall' || 'updatePage' || 'updateBackground':
        return _updates?.invokeMethod<Object?>(method, a);
      // Who this iPhone is, and who it reaches.
      case 'netIdentity':
        final k = _keys!;
        return {'id': k.id, 'key': base64Encode(k.public)};
      case 'netSign':
        return NetCrypto.sign(_keys!, (a['message'] as List).cast<int>());
      case 'netPeers':
        return chats.friends.peers(_keys!);

      // An Uplink account (lib/account): this
      // install's key to seal into the account's backup, a restored key put in its place, the account's words kept
      // beside the key in the Keychain, and a clean start once a device has signed in.
      case 'identityExport':
        return _keys!.scalar;
      case 'identityImport':
        // Once everything here is wiped (or another tab has the store), nothing is put back.
        if (_closed) return null;
        final made = NetKeys.fromScalar((a['scalar'] as List).cast<int>());
        await store.writeIdentity(NetCrypto.hex(made.scalar), imported: true);
        chats.friends.forgetPeers();
        _keys = made;
        return null;
      case 'secretKeep':
        if (_closed) return null;
        final name = '${a['name']}', value = '${a['value'] ?? ''}';
        if (value.isEmpty) {
          await store.deleteSecret(name);
          return null;
        }
        await store.writeSecret(name, value);
        return null;
      case 'secretRead':
        return store.readSecret('${a['name']}');
      // Everything of the account on this device deleted (lib/account: signed out with everything, or removed).
      case 'wipeHere':
        await wipe(note: a['note'] is String ? a['note'] as String : null);
        return null;
      case 'restartApp':
        await flushed();
        return restart();
      case 'buddiesKeep':
        _buddies = (a['json'] as String?) ?? '[]';
        _save();
        if (a['quiet'] != true) Sms.instance.prefsChanged.add(null);
        return null;
      case 'buddiesKept':
        return _buddies;
      case 'e2eList':
        return chats.friends.states();
      case 'e2e':
        return chats.friends.stateOf('${a['address']}');
      case 'friendSet':
        return null;

      // What friends write, kept here ([Friends] by the routes): each under its own name where one is said (`mid`), so
      // one that is here already is kept once, and what came says when it is kept at (UsernameChats.textIn). `state`:
      // where a copy of what another device of the account sent starts (UsernameChats.textOut).
      case 'netTextOut':
        return chats.textOut('${a['address']}', '${a['body']}', at: (a['at'] as num?)?.toInt(), mid: a['mid'] as String?, state: a['state'] as String?);
      case 'netTextState':
        await chats.textState((a['id'] as num).toInt(), '${a['state']}');
        return null;
      case 'netTextDrop':
        await chats.dropRow((a['id'] as num).toInt());
        return null;
      case 'callNote':
        await chats.callNote('${a['address']}', '${a['body']}', (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, out: a['out'] == true);
        return null;
      case 'netTextIn':
        final body = '${a['body']}';
        final kept = await chats.textIn('${a['address']}', body, (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, fresh: a['fresh'] != false, mid: a['mid'] as String?);
        // Said by the computer's own notifications, where it has them ([notices]). Not of a copy the account has
        // read already on another device, nor in a conversation that is muted or open in front of the person; nor of
        // one that is here already (its copy, or the friend's app sending it again): the person was told when it came.
        if (kept.tell) notices.soon(kept.thread, body, score: a['score']);
        // When it is kept at here, for its copy to say (lib/sms.dart netTextIn).
        return kept.at;

      // Read marks, to and from this account's other devices (Friends.readKind).
      case 'netReadMarks':
        return chats.readMarks();
      case 'netReadKeep':
        final address = '${a['address']}', moved = await chats.readUpTo(address, (a['at'] as num?)?.toInt() ?? 0);
        // Read on another device: its notification here goes, as it does when it is read here.
        if (moved) {
          if (chats.withAddress(address) case final chat? when !chat.unread) ChatNotice.offComputer?.call(chat.id);
        }
        return moved;

      // A new device's history (GMFB-53): what is held here for it, and what another device held, taken. For a device
      // catching up, only what was kept here `since` a time and `before` another, where the call says them.
      case 'netHistory':
        return chats.historyAnswer(keptSince: (a['since'] as num?)?.toInt(), keptBefore: (a['before'] as num?)?.toInt());
      case 'netHistoryKeep':
        return chats.keepHistory('${a['address']}', UsernameChats.pastRows(a['rows']), readAt: (a['readAt'] as num?)?.toInt());

      // The list and a conversation.
      case 'conversations':
        return [for (final chat in await chats.sorted()) chats.conversation(chat)];
      case 'conversationsPage':
        // `pinned` asks for the pinned ones as well as the newest, as Android's does (pinnedToo): they head the list
        // however old they are.
        final all = await chats.sorted(archived: a['archived'] == true);
        final offset = (a['offset'] as num?)?.toInt() ?? 0, limit = (a['limit'] as num?)?.toInt() ?? 0;
        final page = limit <= 0 ? all.skip(offset).toList() : all.skip(offset).take(limit).toList();
        if (a['pinned'] == true && offset == 0) page.addAll(all.where((t) => t.pinned && !page.contains(t)));
        final next = limit > 0 && offset + limit < all.length ? offset + limit : null;
        return {'items': [for (final t in page) chats.conversation(t)], 'next': next};
      case 'conversation':
        final chat = chats[thread()];
        return chat == null ? null : chats.conversation(chat);
      case 'archivedCount':
        return (await chats.sorted(archived: true)).length;
      case 'messages':
        return chats.messages(thread(), (a['limit'] as num?)?.toInt() ?? 0);
      case 'people':
        final chat = chats[thread()];
        return chat == null ? const [] : [chats.friends.person(chat.address)];
      case 'threadFor':
        final addresses = ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        if (addresses.length != 1) return -1;
        return chats.threadWith(addresses.first);
      case 'send':
        final addresses = ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        if (addresses.length != 1) throw StateError('Only words to one friend can be sent from this iPhone yet');
        return chats.send(addresses.first, '${a['body'] ?? ''}');
      case 'markRead':
        await chats.markRead(thread());
        ChatNotice.offComputer?.call(thread());
        return null;
      case 'setOpenThread':
        await chats.setOpen((a['thread'] as num?)?.toInt() ?? -1);
        return null;
      case 'deleteThread':
        await chats.delete([thread()]);
        return null;
      case 'deleteThreads':
        await chats.delete([for (final id in (a['threads'] as List? ?? const [])) (id as num).toInt()]);
        return null;
      case 'deleteMessage':
        await chats.deleteRow((a['id'] as num).toInt());
        return null;
      case 'archive':
        await chats.archive(thread(), a['archived'] == true);
        return null;
      case 'threadFlag':
        await chats.flag('${a['name']}', thread(), a['on'] == true);
        return null;
      case 'draft':
        return chats.draft(thread());
      case 'setDraft':
        await chats.setDraft(thread(), '${a['text'] ?? ''}');
        return null;
      case 'contact':
        return chats.friends.person('${a['address']}');
      case 'searchContacts':
        return chats.friends.search('${a['query'] ?? ''}');

      // The app's choices, kept with the rest.
      case 'prefs':
        return Map<String, String>.from(_prefs);
      case 'setPref':
        _prefs['${a['key']}'] = '${a['value']}';
        _save();
        return null;

      // Where it stands: set up (there is nothing to be made the default for), no texts, nothing waiting.
      case 'status':
        return {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': false, 'sms': false};
      case 'netSmsAvailable':
        return false;
      case 'netSmsDrain':
        return const [];
      case 'ownNumber':
        return null;
      case 'groups':
        return const [];
      case 'deskList':
      case 'blockedNumbers':
        return const [];

      // A link opened in this device's own browser: a link in a message, and signing up with Discord, which had
      // nothing here.
      case 'openLink':
        return openLink('${a['url'] ?? ''}');

      // A picture picked to send, by its path here: what the composer shows of it before it goes. With `head`, no more
      // than that many of its first bytes (Sms.partToDraw).
      case 'photo':
        final uri = '${a['uri'] ?? ''}';
        if (!uri.startsWith('/') || !await File(uri).exists()) return null;
        final head = (a['head'] as num?)?.toInt();
        return head == null ? await File(uri).readAsBytes() : Uint8List.fromList(await File(uri).openRead(0, head).expand((b) => b).toList());

      // The iPhone's own: pictures, the microphone, playing (ios/Runner/DeskChannels.swift, as on a Mac).
      case 'pickImages':
        return await MacPlatform.pickPictures(most: (a['most'] as num?)?.toInt() ?? 5);
      case 'voiceLength':
        final bytes = a['bytes'];
        return bytes is Uint8List ? await MacPlatform.voiceLength(bytes) : 0;
      // A voice message from this device's own microphone, for a network's chat, a space or a friend (GMFB-32): no
      // texts here, so always a file, never a carrier's limit (lib/desktop/desk_voice.dart).
      case 'voiceStart':
        return DeskVoice.start();
      case 'voiceLevel':
        return DeskVoice.level();
      case 'voiceCancel':
        await DeskVoice.cancel();
        return null;
      case 'voiceFinish':
        return DeskVoice.finish();
    }
    // Everything else is the Android phone's alone (texts, MMS, the default app, its updates): nothing here.
    return null;
  }
}

/// The record as it was last read or written whole: what a change since is told from.
class _Record {
  _Record(this.revision, this.prefs, this.buddies, this.length) : kept = prefs;

  final String? revision;
  final Map<String, String> prefs;
  final String buddies;
  final int length;

  /// Its choices with what is kept beside it.
  Map<String, String> kept;
}

/// Sets the app up as an iPhone of its own, before anything is drawn: the calls answered here, and the routes,
/// directory and calls run here ([Sms.standalone]).
Future<void> standaloneSetup({Directory? dir, bool? keychain}) async {
  final calls = StandaloneCalls(dir ?? StandaloneCalls.defaultDir(), keychain: keychain ?? kReleaseMode);
  // What can't be read just now is not started on (lib/main.dart says so instead).
  await calls.loadAgain();
  Sms.calls = calls;
  Sms.standalone = true;
}
