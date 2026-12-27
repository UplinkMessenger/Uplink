import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../me/me.dart' show Me;
import '../platform_info.dart';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import '../desktop/desk_voice.dart';
import '../desktop/platform.dart';
import '../friends/buddies.dart';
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
    chats = UsernameChats(buddies: () => _buddyList, photos: true, notes: () => Me.instance.username != null);
    chats.seat
      ..onNotice = notices.soon
      ..onNoticeGone = (thread) => ChatNotice.offComputer?.call(thread);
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
    _changed.clear();
    _due = false;
    _directoryChanged = false;
    final text = await store.readState();
    final folder = _folder;
    final record = await chats.seat.running.standaloneRead(
      text: text,
      marks: text == null ? null : await folder?.readBeside('marks'),
      activity: text == null ? null : await folder?.readBeside('activity'),
    );
    // I/O errors propagate. Only a record the core could read but could not
    // interpret is put aside. A later save then needs a complete snapshot.
    if (record == null) await store.unreadableState();
    _prefs = Bookkeeping.prefs(record?.prefs ?? const []);
    _buddies = record?.buddies ?? '[]';
    for (final row in record?.halves ?? const <core.ChoiceUnits>[]) {
      _prefs[row.name] = String.fromCharCodes(row.units.map((v) => v.toUnsigned(16)));
    }
    final within = _within = record?.within ?? false;
    _keys = await _identity();
    try {
      await chats.open(
        file: store.chatsFile,
        oldForm: store.oldChatsFile,
        blocks: await store.readBlocks(old: record?.ours != true),
        keepBlock: _keepBlock,
        marks: _prefs[_marks] ?? '',
        keepMarks: (marks) => _set(_marks, marks),
        record: within ? utf8.encode(text!) : null,
        recordFile: within ? store.stateFile : null,
        unreadable: store.unreadableState,
      );
    } on core.CoreRefusal {
      // Every block was sealed whole by this page: one that makes no sense says none of them can be trusted.
      if (store.chatsFile == null) throw StoreLost('chats');
      rethrow;
    }
    if (!within) return;
    // Written without them, now that they are kept twice over (in a browser, once its blocks are written).
    _save();
  }

  /// The choice the core keeps the person's words on conversations under.
  static const _marks = 'chat_marks';

  // The normal FFI text codec replaces an isolated UTF-16 unit. Supply
  // those units to the core losslessly, without sending two copies of any
  // well-formed value. Unicode mode skips valid surrogate pairs.
  static final _unpaired = RegExp(r'[\uD800-\uDFFF]', unicode: true);
  static List<core.ChoiceUnits> _originals(Map<String, String> changes) => [
    for (final MapEntry(:key, :value) in changes.entries)
      if (_unpaired.hasMatch(value)) (name: key, units: value.codeUnits),
  ];

  /// [load], tried [tries] times a moment apart where what is kept couldn't be read just now; the last error where it
  /// never could, for the caller to say (StoreUnreadableNotice) rather than start with nothing. A store lost is not
  /// tried again.
  Future<void> loadAgain({int tries = 3, Duration apart = const Duration(milliseconds: 400)}) async {
    for (var i = 1;; i++) {
      try {
        return await load();
      } on NoRoom {
        rethrow;
      } catch (error) {
        final problem = switch (error) {
          StoreLost() => core.StoreProblem.lost,
          KeychainUnavailable() => core.StoreProblem.keychain,
          _ => core.StoreProblem.unavailable,
        };
        if (core.storeFailed(problem: problem, page: false, attempt: i, tries: tries) != core.StoreAction.retry) rethrow;
        await Future<void>.delayed(apart);
      }
    }
  }

  Future<NetKeys> _identity() async {
    final identity = core.standaloneIdentity(await store.readIdentity());
    if (identity.write case final text?) await store.writeIdentity(text);
    return NetKeys.fromScalar(identity.scalar);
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

  // The host mirrors the current choices for phone calls and replay after
  // a failed turn. Normal writes deliver only the pending changes to Rust.
  final _changed = <String, String>{};
  bool _directoryChanged = false;
  bool _due = false;

  void _set(String key, String value) {
    _prefs[key] = _changed[key] = value;
    _save();
  }

  /// Whether the record still has the conversations in it, as an older version keeps them: it is not written without them
  /// before every block that has them now is.
  bool _within = false;

  /// The core's blocks to be written, by name (a browser's: [StandaloneStore.writeBlock]).
  final _blocks = <String, Uint8List?>{};

  FolderStore? get _folder {
    final s = store;
    return s is FolderStore ? s : null;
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
        if (core.standaloneDue(changed: _due, within: _within, blocks: _blocks.isNotEmpty)) await _writeRecord();
      }
    }).catchError((_) {}));
  }

  Future<void> _writeRecord() async {
    _due = false;
    final folder = _folder, running = chats.seat.running;
    final prefs = Map.of(_prefs), buddies = _buddies, halves = _originals(_changed);
    final changes = Bookkeeping.entries(_changed);
    final directory = _directoryChanged ? buddies : null;
    _changed.clear();
    _directoryChanged = false;
    try {
      final write = await running.standaloneSave(folder: folder != null, changes: changes, buddies: directory, restore: false, halves: halves) ??
          (await running.standaloneSave(
            folder: folder != null, changes: Bookkeeping.entries(prefs), buddies: buddies, restore: true, halves: _originals(prefs),
          ))!;
      if (write.beside case final patch?) {
        if (patch.marks case final text?) await folder!.writeBeside('marks', text);
        if (patch.activity case final text?) await folder!.writeBeside('activity', text);
        return;
      }
      if (write.bytes case final bytes?) {
        await folder!.writeStateBytes(bytes);
      } else {
        await store.writeState(write.text!);
      }
      _within = false;
      await folder?.removeBeside().catchError((_) {});
    } catch (_) {
      // Replay everything on the next attempt even if this turn failed
      // before the core received the batch.
      _due = true;
      _changed.addAll(_prefs);
      _directoryChanged = true;
      await running.standaloneFailed().catchError((_) {});
      rethrow;
    }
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
    _last.whenComplete(() {
      _changed.clear();
      return chats.seat.running.standaloneForget();
    }).ignore();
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
    _blocks.clear();
    _changed.clear();
    await chats.seat.running.standaloneForget().catchError((_) {});
    await chats.close();
    await store.wipe();
    endNote = note;
    chats.friends.forgetPeers();
    _prefs = {};
    _buddies = '[]';
    await chats.open();
    if (core.standaloneNote(note) case final record?) {
      try {
        await store.writeState(record);
      } catch (_) {}
    }
  }

  /// The pref that carries why the app starts again with nothing ([wipe]), for the welcome to say.
  static const noteKey = 'acct_note';

  List<Buddy> get _buddyList => _decoded ??= FriendDirectory.read(_buddies);

  // --- the calls ---------------------------------------------------------------------------------------------------

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final a = arguments is Map ? arguments : const {};
    return (await _answer(method, a)) as T?;
  }

  /// Answers one of the phone's calls by its name, in the shape the phone answers in.
  Future<Object?> _answer(String method, Map a) async {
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
        _directoryChanged = true;
        _save();
        if (a['quiet'] != true) Sms.instance.prefsChanged.add(null);
        return null;
      case 'buddiesKept':
        return _buddies;
      case 'e2eList':
        return chats.friends.states();
      case 'conversations':
        return [for (final chat in await chats.sorted()) chats.conversation(chat)];
      case 'conversationsPage':
        final page = await chats.page(
          archived: a['archived'] == true, offset: (a['offset'] as num?)?.toInt() ?? 0,
          limit: (a['limit'] as num?)?.toInt() ?? 0, pinned: a['pinned'] == true,
        );
        return {'items': [for (final t in page.items) chats.conversation(t)], 'next': page.next};
      case 'archivedCount':
        return (await chats.sorted(archived: true)).length;
      case 'threadFor':
      case 'send':
        final address = core.usernameRecipient([for (final x in a['addresses'] as List? ?? const []) '$x']);
        if (method == 'threadFor') return address == null ? -1 : chats.threadWith(address);
        if (address == null) throw StateError('Only words to one friend can be sent from this iPhone yet');
        return chats.send(address, '${a['body'] ?? ''}');
      case 'deleteThreads':
        await chats.delete([for (final id in (a['threads'] as List? ?? const [])) (id as num).toInt()]);
        return null;
      case 'searchContacts':
        return chats.friends.search('${a['query'] ?? ''}');

      // The app's choices, kept with the rest.
      case 'prefs':
        return Map<String, String>.from(_prefs);
      case 'setPref':
        _set('${a['key']}', '${a['value']}');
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
    return chats.answer(method, a, (id) => ChatNotice.offComputer?.call(id));
  }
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
