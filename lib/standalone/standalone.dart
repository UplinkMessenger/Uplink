import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../me/me.dart' show Me;
import '../platform_info.dart';

import 'package:flutter/foundation.dart';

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
import 'history_codec.dart';
import 'restore.dart';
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
///   as android Buddies.kt does. Each friend is a conversation, addressed `@username` ([UsernameChats.addressOf]), so what
///   [Friends] does for a phone-number friend (send, acknowledge, take back) it does for them.
/// - **The conversations** are kept in `standalone.json`, with what was written and what came, and
///   each conversation's read, archived, pinned and muted.
///
/// Where all of that is kept is [StandaloneStore] (store.dart): a folder and the Keychain here, a browser's own store
/// for the app in a web page, which runs these same calls (lib/web).
class StandaloneCalls implements SmsCalls {
  /// Kept in [dir], and in the Keychain where [keychain] (a build for a device; a test keeps it all in the folder).
  StandaloneCalls(Directory dir, {bool keychain = true, SmsCalls? updates}) : this.on(StandaloneFiles(dir, keychain: keychain), updates: updates);

  /// Kept wherever [store] keeps things: a browser's own store (lib/web), which has no folder.
  StandaloneCalls.on(this.store, {SmsCalls? updates}) : _updates = updates {
    chats = UsernameChats(save: _save, saveDraft: _saveDraft, buddies: () => _buddyList, onRead: (address, at) => Friends.ifStarted?.noteRead(address, at), photos: true, notes: () => Me.instance.username != null);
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
    _forgetFields();
    _held = const {};
    _whole = true;
    _revised = false;
    _drafted.clear();
    var split = false;
    final files = store;
    final path = files is StandaloneFiles && !kIsWeb ? files.largeStatePath(_long) : null;
    final text = path == null ? await store.readState() : null;
    if (path != null || text != null) {
      try {
        final (record, length) = path != null
            ? await _decodeFileAside(path)
            : (!kIsWeb && text!.length >= _long ? await _decodeStringAside(text) : (jsonDecode(text!) as Map, text.length));
        _prefs = {for (final e in ((record['prefs'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
        _buddies = (record['buddies'] as String?) ?? '[]';
        split = record['history'] == 1 && !record.containsKey('threads');
        if (!split) {
          chats.load(record);
          final revision = record['rev'] is String ? record['rev'] as String : null;
          _revised = revision != null;
          _record = _Record(revision, Map.of(_prefs), _buddies, length);
          _whole = false;
        }
      } catch (error) {
        // I/O failures must abort startup without moving or replacing the original.
        if (error is! FormatException && error is! TypeError) rethrow;
        _prefs = {};
        _buddies = '[]';
        chats.load(const {});
        await store.unreadableState();
      }
    }
    if (!_whole) await _readBeside();
    if (split) {
      // A missing, unreadable or malformed side record must leave both
      // originals intact. A newer combined record always wins on restart.
      final source = store as SplitHistory;
      final raw = await source.readHistory();
      if (raw == null) throw StateError('Missing conversation history');
      final history = jsonDecode(raw);
      if (history is! Map || history['threads'] is! List) throw const FormatException('Invalid conversation history');
      chats.load(history);
      _keys = await _identity();
      final combined = jsonEncode({'prefs': _prefs, 'buddies': _buddies, 'next': history['next'], 'threads': history['threads']});
      await store.writeState(combined);
      if (await store.readState() != combined) throw StateError('Conversation migration was not saved');
      await source.removeHistory();
      return;
    }
    _keys = await _identity();
  }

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
  String? _historyFields;
  int _historyVersion = 0;

  /// Maximum encoded history snapshot size retained in memory between writes.
  /// Larger histories are streamed on demand off the drawing thread instead of pinning megabytes in Dart heap.
  static const historySnapshotCacheMax = _long;

  /// For tests: whether a serialized history snapshot is currently retained in memory.
  @visibleForTesting
  bool get hasCachedHistorySnapshot => _historyFields != null;

  /// The record as it was last read or written; and whether the next write is the record whatever has changed since: a
  /// conversation did, there is no record yet, or the write before failed.
  _Record? _record;
  bool _whole = true;

  /// Whether the record says its revision, for the files beside it to name ([FolderStore]): from the first time there is
  /// something to keep there, so that a store that needs none is written as it always was.
  bool _revised = false;

  /// The conversations whose draft has changed since the record was written, and whether one has since the file of them
  /// beside it was ([Bookkeeping.drafts]).
  final _drafted = <int>{};
  bool _redrafted = false;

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
    final drafts = await folder.readBeside(Bookkeeping.drafts);
    if (drafts == null) return;
    for (final MapEntry(:key, :value) in (Bookkeeping.read(drafts, revision) ?? const <String, String>{}).entries) {
      final thread = chats.threads[int.tryParse(key)];
      if (thread == null) continue;
      thread.draft = value.isEmpty ? null : value;
      _drafted.add(thread.id);
    }
  }

  /// What is written beside the record for [prefs] and [buddies], by name, where nothing but bookkeeping and drafts has
  /// changed since it was written ([Bookkeeping.beside]); null where the record is to be written.
  Map<String, String>? _beside(Map<String, String> prefs, String buddies) {
    final record = _record;
    if (_whole || record == null || record.buddies != buddies || _folder == null) return null;
    final changes = Bookkeeping.beside(base: record.prefs, kept: record.kept, now: prefs);
    final texts = changes?.map((name, changes) => MapEntry(name, Bookkeeping.write(record.revision ?? '', changes)));
    if (texts == null || Bookkeeping.tooLong(texts['marks']?.length ?? 0, record.length)) return null;
    if (_redrafted) {
      texts[Bookkeeping.drafts] = Bookkeeping.write(record.revision ?? '', {for (final id in _drafted) '$id': chats.draft(id) ?? ''});
    }
    if (texts.isEmpty || record.revision != null) return texts;
    _revised = true;
    return null;
  }

  // Keep the original top-level next and threads fields on every durable write.
  // Cache small encoded snapshots for repeated pref saves, but never retain large histories in memory.
  Future<String> _encodeFields() async {
    final cached = _historyFields;
    if (cached != null) return cached;
    final version = _historyVersion;
    final json = await chats.encodeHistory();
    final fields = json.substring(1, json.length - 1);
    if (!_closed && version == _historyVersion && fields.length <= historySnapshotCacheMax) {
      _historyFields = fields;
    }
    return fields;
  }

  void _forgetFields() {
    _historyFields = null;
    _historyVersion++;
  }

  void _saveDraft(int thread) {
    if (_closed) return;
    _forgetFields();
    _drafted.add(thread);
    _redrafted = true;
    if (!_queued) _queueWrite();
  }

  void _save({bool history = true}) {
    if (_closed) return;
    if (history) {
      _forgetFields();
      _whole = true;
    }
    if (_queued) return;
    if (history) {
      _queueWrite();
    } else {
      // Group settings changed together, even across awaited platform calls.
      _preferences ??= Timer(Duration.zero, _queueWrite);
    }
  }

  /// For a test: how many characters of the choices and the friends' list writes of the record have made into JSON.
  @visibleForTesting
  static int escaped = 0;

  // A browser keeps its spaces' messages with the choices, a hundred thousand characters for a busy one, and each was
  // made into JSON again for a word said in another. The long values of the last record made here are held with their
  // JSON, at most four million characters of it, which is used again while the value is the same.
  Map<String, ({String of, String json})> _held = const {};

  /// The record, to the letter as jsonEncode writes it: [prefs], [buddies], its [revision] where it says one, and the
  /// conversations' [fields] as they are.
  String _compose(Map<String, String> prefs, String buddies, String? revision, String fields) {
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
    return '{"prefs":{${parts.join(',')}},$friends,$says$fields}';
  }

  /// The same record in UTF-8, made by a worker: made here, a long one held the screen for tens of milliseconds at every
  /// message. Nothing waits that did not before: the write is the same link of [_last], and is over sooner.
  static Future<Uint8List> _composeAside(Map<String, String> prefs, String buddies, String? revision, String fields) => runAside(() {
        final header = JsonUtf8Encoder().convert({'prefs': prefs, 'buddies': buddies, 'rev': ?revision});
        // A comma for its closing brace, and the conversations.
        header.last = 0x2c;
        return (BytesBuilder(copy: false)..add(header)..add(utf8.encode(fields))..addByte(0x7d)).takeBytes();
      });

  /// From how many characters a folder's record is made by a worker. A shorter one is made here sooner than one starts.
  static const _long = 256 * 1024;

  // The SDK handles JSON syntax, UTF-8 boundaries and legacy escaping. Pack
  // completed conversations as they arrive, so their row maps can be collected
  // before the next conversation is decoded.
  static Object? _reviveThread(Object? key, Object? value) {
    if (key is int && value is Map && value['id'] is num && value['a'] is String && value['rows'] is List) {
      return ChatThread.fromJson(value);
    }
    return value;
  }

  static Future<(Map, int)> _decodeFileAside(String path) => runAside(() async {
    if (await restorePackedHistory(path) case final made?) return made;
    final file = File(path);
    final record = await file.openRead().transform(utf8.decoder).transform(const JsonDecoder(_reviveThread)).single;
    return (record as Map, await file.length());
  });

  static Future<(Map, int)> _decodeStringAside(String text) =>
      runAside(() => (jsonDecode(text, reviver: _reviveThread) as Map, text.length));

  // Build isolate closures outside the write queue so the captured context
  // cannot include the store or its pending futures.
  static Future<int> _writeHistoryAside(String path, Map<String, String> prefs, String buddies, String? revision, HistoryWriteSnapshot snapshot) =>
      runAside(() => writeStandaloneStateToFile(path, prefs, buddies, revision, snapshot));

  static Future<Uint8List> _historyBytesAside(Map<String, String> prefs, String buddies, String? revision, HistoryWriteSnapshot snapshot) =>
      runAside(() => encodeStandaloneStateBytes(prefs, buddies, revision, snapshot));

  void _queueWrite() {
    _preferences?.cancel();
    _preferences = null;
    _queued = true;
    _last = _last.catchError((_) {}).then((_) async {
      _queued = false;
      final prefs = Map.of(_prefs), buddies = _buddies;
      final beside = _beside(prefs, buddies);
      _whole = _redrafted = false;
      if (beside == null) _drafted.clear();
      try {
        if (beside != null) {
          for (final MapEntry(key: name, value: text) in beside.entries) {
            await _folder!.writeBeside(name, text);
          }
          _record!.kept = prefs;
          return;
        }
        final revision = _revised ? NetCrypto.hex(NetCrypto.randomBytes(8)) : null;
        final folder = _folder;
        final estimated = prefs.values.fold(buddies.length + chats.estimatedJsonLength(), (n, value) => n + value.length);
        final int length;
        if (folder != null && estimated >= _long) {
          _historyFields = null;
          _held = const {};
          final snapshot = chats.snapshotForWrite();
          if (folder is StandaloneFiles && !kIsWeb) {
            length = await folder.writeStateStreaming(
              (path) => _writeHistoryAside(path, prefs, buddies, revision, snapshot),
            );
          } else {
            final bytes = await _historyBytesAside(prefs, buddies, revision, snapshot);
            length = bytes.length;
            await folder.writeStateBytes(bytes);
          }
        } else {
          final fields = await _encodeFields();
          length = prefs.values.fold(buddies.length + fields.length, (n, value) => n + value.length);
          if (folder != null && length >= _long) {
            _historyFields = null;
            _held = const {};
            await folder.writeStateBytes(await _composeAside(prefs, buddies, revision, fields));
          } else {
            await store.writeState(_compose(prefs, buddies, revision, fields));
          }
        }
        _record = _Record(revision, prefs, buddies, length);
      } catch (_) {
        _historyFields = null;
        _whole = true;
        rethrow;
      }
      // All of it is in the record now. Where a file can't be deleted, it names a record that is gone.
      await _folder?.removeBeside().catchError((_) {});
    });
    // The caller can await flushed() for errors. A subsequent save always
    // captures the entire current state, including any failed write.
    unawaited(_last.catchError((_) {}));
  }

  /// Every write done: before the app starts again, before a page in a browser hands over to another tab of itself
  /// (lib/web), and for a test.
  Future<void> flushed() async {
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
    _forgetFields();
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
    _forgetFields();
    _held = const {};
    await store.wipe();
    endNote = note;
    chats.forgetPeers();
    _prefs = {};
    _buddies = '[]';
    chats.load(const {});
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
        return chats.peers(_keys!);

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
        chats.forgetPeers();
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
        // A friend no longer labelled by their relay: their conversation under that label joins their own.
        chats.joinRelabelled();
        _save(history: false);
        if (a['quiet'] != true) Sms.instance.prefsChanged.add(null);
        return null;
      case 'buddiesKept':
        return _buddies;
      case 'e2eList':
        return chats.states();
      case 'e2e':
        final address = '${a['address']}';
        return chats.stateOf(address);
      case 'friendSet':
        return null;

      // What friends write, kept here ([Friends] by the routes): each under its own name where one is said (`mid`), so
      // one that is here already is kept once, and what came says when it is kept at (UsernameChats.textIn). `state`:
      // where a copy of what another device of the account sent starts (UsernameChats.textOut).
      case 'netTextOut':
        return chats.textOut('${a['address']}', '${a['body']}', at: (a['at'] as num?)?.toInt(), mid: a['mid'] as String?, state: a['state'] as String?);
      case 'netTextState':
        chats.textState((a['id'] as num).toInt(), '${a['state']}');
        return null;
      case 'netTextDrop':
        chats.dropRow((a['id'] as num).toInt());
        return null;
      case 'callNote':
        chats.callNote('${a['address']}', '${a['body']}', (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, out: a['out'] == true);
        return null;
      case 'netTextIn':
        final address = '${a['address']}', body = '${a['body']}';
        final kept = chats.textIn(address, body, (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, fresh: a['fresh'] != false, mid: a['mid'] as String?);
        // Said by the computer's own notifications, where it has them ([notices]). Not of a copy the account has
        // read already on another device, nor in a conversation that is muted or open in front of the person; nor of
        // one that is here already (its copy, or the friend's app sending it again): the person was told when it came.
        final t = chats.threadWith(address);
        if (kept.added && !t.muted && t.unread) notices.soon(t, body, score: a['score']);
        // When it is kept at here, for its copy to say (lib/sms.dart netTextIn).
        return kept.at;

      // Read marks, to and from this account's other devices (Friends.readKind).
      case 'netReadMarks':
        return chats.readMarks();
      case 'netReadKeep':
        final moved = chats.readUpTo('${a['address']}', (a['at'] as num?)?.toInt() ?? 0);
        // Read on another device: its notification here goes, as it does when it is read here.
        if (moved) {
          final t = chats.threadWith('${a['address']}');
          if (!t.unread) ChatNotice.offComputer?.call(t.id);
        }
        return moved;

      // A new device's history (GMFB-53): what is held here for it, and what another device held, taken. For a device
      // catching up, only what was kept here `since` a time and `before` another, where the call says them.
      case 'netHistory':
        return chats.historyAnswer(keptSince: (a['since'] as num?)?.toInt(), keptBefore: (a['before'] as num?)?.toInt());
      case 'netHistoryKeep':
        return chats.keepHistory('${a['address']}', UsernameChats.pastRows(a['rows']), readAt: (a['readAt'] as num?)?.toInt(), ids: UsernameChats.pastIds(a['rows']));

      // The list and a conversation.
      case 'conversations':
        return [for (final t in chats.sorted()) chats.conversation(t)];
      case 'conversationsPage':
        // `pinned` asks for the pinned ones as well as the newest, as Android's does (pinnedToo): they head the list
        // however old they are.
        final all = chats.sorted(archived: a['archived'] == true);
        final offset = (a['offset'] as num?)?.toInt() ?? 0, limit = (a['limit'] as num?)?.toInt() ?? 0;
        final page = limit <= 0 ? all.skip(offset).toList() : all.skip(offset).take(limit).toList();
        if (a['pinned'] == true && offset == 0) page.addAll(all.where((t) => t.pinned && !page.contains(t)));
        final next = limit > 0 && offset + limit < all.length ? offset + limit : null;
        return {'items': [for (final t in page) chats.conversation(t)], 'next': next};
      case 'conversation':
        final t = chats.threads[thread()];
        return t == null ? null : chats.conversation(t);
      case 'archivedCount':
        return chats.sorted(archived: true).length;
      case 'messages':
        return chats.messages(thread(), (a['limit'] as num?)?.toInt() ?? 0);
      case 'people':
        final t = chats.threads[thread()];
        return t == null ? const [] : [chats.person(t.address)];
      case 'threadFor':
        final addresses = ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        if (addresses.length != 1) return -1;
        final had = chats.threads.length, t = chats.threadWith(addresses.first);
        // One that was there is only looked up; what a write before failed to keep is written now ([_whole]).
        if (chats.threads.length > had || _whole) _save();
        return t.id;
      case 'send':
        final addresses = ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        if (addresses.length != 1) throw StateError('Only words to one friend can be sent from this iPhone yet');
        return chats.send(addresses.first, '${a['body'] ?? ''}');
      case 'markRead':
        chats.markRead(thread());
        ChatNotice.offComputer?.call(thread());
        return null;
      case 'setOpenThread':
        chats.open = (a['thread'] as num?)?.toInt() ?? -1;
        return null;
      case 'deleteThread':
        chats.delete([thread()]);
        return null;
      case 'deleteThreads':
        chats.delete([for (final id in (a['threads'] as List? ?? const [])) (id as num).toInt()]);
        return null;
      case 'deleteMessage':
        chats.deleteRow((a['id'] as num).toInt());
        return null;
      case 'archive':
        chats.archive(thread(), a['archived'] == true);
        return null;
      case 'threadFlag':
        chats.flag('${a['name']}', thread(), a['on'] == true);
        return null;
      case 'draft':
        return chats.draft(thread());
      case 'setDraft':
        chats.setDraft(thread(), '${a['text'] ?? ''}');
        if (_whole) _save();
        return null;
      case 'contact':
        return chats.person('${a['address']}');
      case 'searchContacts':
        return chats.search('${a['query'] ?? ''}');

      // The app's choices, kept with the rest.
      case 'prefs':
        return Map<String, String>.from(_prefs);
      case 'setPref':
        _prefs['${a['key']}'] = '${a['value']}';
        _save(history: false);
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
