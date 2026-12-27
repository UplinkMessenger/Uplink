/// Notes: one note, written as Markdown in Ghost.md's editor (uplink_notes), the same on every device
/// of the account. It was Notes to self, a conversation with yourself (lib/chat/notes_to_self.dart); what was written there
/// is folded into the note the first time it is opened ([NotesDoc.fold]), and the conversation is kept as it was.
///
/// The note goes between the account's devices as what they tell each other of friends does: by the relay to the devices
/// on it, and by the account's own room to those on others and those away. What goes is the account's history format: each save as the lines it changed, kept in the room ('kept'), a merge made here the same way, and
/// the note whole only for a device that asks, live: the room's keeping is shared with the copies of messages, which a whole note at each save would push out.
///
/// A save is made once typing stops for [NotesDoc.saveAfter], and when the note is left ([NotesDoc.flush]). As the app
/// starts, and when another device of the account says it is here, this device asks for the note whole (live): one
/// that has another version answers, and the two are merged here.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../account/own_things.dart';
import '../app_state.dart';
import '../friends/buddies.dart';
import 'package:uplink_crypto/crypto.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import '../sms.dart';

/// Where the note is kept and how it reaches the account's other devices. The app's is [AppNotesPort]; a test's is
/// its own.
abstract class NotesPort {
  /// The note's history as it was last kept, or empty.
  String read();
  void write(String json);

  /// Sends [body] to the account's other devices, [keep] for those away too. Whether it went.
  Future<bool> send(Map<String, Object?> body, {required bool keep});

  /// Now, in milliseconds since the epoch.
  int now();
}

class NotesDoc extends ChangeNotifier {
  NotesDoc(this._port) {
    final opened = core.noteOpen(_port.read());
    _note = opened.note;
    _foldedTo = opened.folded;
    _outbox = opened.outbox;
  }

  static NotesDoc? _instance;
  static NotesDoc get instance => _instance ??= NotesDoc(AppNotesPort._unstarted());

  /// Whether Notes is the note on this install: the app has started it and runs the account's own network. A computer
  /// that follows its phone (before the phone hands it the account, or where the phone cannot) has neither a place to
  /// keep the note nor a way to the other devices, and opens Notes to self as the conversation it is on the phone.
  static bool get ready {
    if (readyForTest != null) return readyForTest!;
    final port = _instance?._port;
    return port is AppNotesPort && port.app != null && Sms.ownNetwork;
  }

  @visibleForTesting
  static bool? readyForTest;

  /// The app's own, once it has an [AppState] to keep the note in.
  static void startApp(AppState app) {
    if (_instance?._port is AppNotesPort && (_instance!._port as AppNotesPort).app != null) return;
    _instance = NotesDoc(AppNotesPort(app))..start();
  }

  /// What a message about the note is sent as.
  static const kind = 'note-mine';

  /// How long after the last letter typed a save is made.
  static const saveAfter = Duration(milliseconds: 1500);

  /// The least time between two answers of the same version, and between two askings.
  static const answerEvery = Duration(seconds: 30);

  /// How soon an asking that could not be sent (the network not up yet, as the app starts) is tried again, and how
  /// many times.
  static const askRetry = Duration(seconds: 5);
  final NotesPort _port;
  late core.NoteView _note;
  late core.NoteOutbox _outbox;
  int? _foldedTo;
  core.NoteRequests _requests = (asked: null, failed: 0, greeted: const [], waiting: false);
  final _answered = <String, int>{};

  String get text => _typed ?? _note.text;
  String? _typed;
  bool get empty => _note.head == null && _typed == null;
  bool _disposed = false;
  Timer? _saveTimer, _keepTimer, _askLater, _tellLater;
  int? _due;

  void start() {
    final port = _port;
    if (port is AppNotesPort) port.listen(this);
    unawaited(ask());
  }

  /// The note typed in: saved once typing stops.
  void edited(String words) {
    if (words == text) return;
    _typed = words;
    _saveTimer?.cancel();
    _saveTimer = Timer(saveAfter, flush);
    notifyListeners();
  }

  /// Saves what was typed now: as the note is left, the app goes to the background, or typing stops.
  void flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final words = _typed;
    _typed = null;
    if (words == null) return;
    _apply(core.noteWrite(history: _note.history, text: words, at: _port.now(), id: _newId()));
    // The app may be leaving the foreground, so keep the save immediately.
    keepNow();
  }

  /// What was written in Notes to self (lib/chat/notes_to_self.dart), oldest first, with when each was written. Where the
  /// note has nothing yet, all of it is folded into the note: each message a paragraph, a card of files its first line,
  /// which names them. That version's name is made of its words, so two devices that fold the same messages make the
  /// same version, and whatever is taken out of the note after on one is taken out of it on the other when they meet.
  ///
  /// Messages that come into the conversation after (from a device on a version before Notes was one note, or shared
  /// into it) are put at the note's end the next time it is opened. Where the note was begun on another device, the
  /// conversation as it is now is taken as in it already: that device folded the same conversation.
  void fold(List<({String body, int at})> messages) {
    final next = core.noteFold(folded: _foldedTo, text: empty ? null : text, messages: messages);
    _foldedTo = next.folded;
    final words = next.text;
    if (words == null) return keepNow();
    if (next.id case final id?) {
      _apply(core.noteWrite(history: _note.history, text: words, at: 0, id: id));
      keepNow();
    } else {
      edited(words);
      flush();
    }
    notifyListeners();
  }

  static String foldedText(List<String> messages) => core.noteParagraphs(messages);

  Future<void> hello(String device) => _ask(device: device);
  Future<void> ask() => _ask();

  Future<void> _ask({String device = '', bool? went}) async {
    if (_disposed) return;
    final now = _port.now();
    final step = core.noteAsk(requests: _requests, head: _note.head, device: device, went: went, now: now);
    _requests = step.requests;
    if (step.after case final delay?) {
      final due = now + delay;
      if (_askLater == null || due < _due!) {
        _askLater?.cancel();
        _due = due;
        _askLater = Timer(Duration(milliseconds: delay), () {
          _askLater = null;
          _due = null;
          unawaited(ask());
        });
      }
    }
    if (step.send case final body?) {
      _askLater?.cancel();
      _askLater = null;
      _due = null;
      await _ask(went: await _send(body, keep: false));
    } else if (went == true) {
      _deliver();
    }
  }

  /// Save outstanding typing only for a message the core can read. Then merge against the saved head.
  void heard(Map body) {
    final String message;
    try {
      message = jsonEncode(body);
    } catch (_) {
      return;
    }
    var change = core.noteReceive(_note.history, message);
    if (change == null) return;
    if (_typed != null) {
      flush();
      change = core.noteReceive(_note.history, message);
      if (change == null) return;
    }
    final before = _note.head;
    _apply(change);
    if (_note.head != before) {
      _keepTimer?.cancel();
      _keepTimer = Timer(const Duration(seconds: 2), keepNow);
      notifyListeners();
    }
  }

  Future<bool> _send(String body, {required bool keep}) => _port.send(jsonDecode(body) as Map<String, Object?>, keep: keep);

  void _apply(core.NoteEdit edit) {
    _note = edit.note;
    if (edit.tell case final body?) {
      if (_outbox.waiting.isNotEmpty) {
        _deliver(body: body);
      } else {
        unawaited(_send(body, keep: true).then((sent) {
          if (!sent) _deliver(body: body);
        }));
      }
    }
    if (edit.answer case final body?) {
      final id = core.noteAnswerKey(body);
      final now = _port.now();
      _answered.removeWhere((_, at) => now - at >= answerEvery.inMilliseconds);
      if (id != null && !_answered.containsKey(id)) {
        _answered[id] = now;
        unawaited(_send(body, keep: false));
      }
    }
    if (edit.ask) unawaited(ask());
  }

  void _deliver({String? body, int? sent, bool went = false}) {
    final plan = core.noteSend(outbox: _outbox, body: body, sent: sent, went: went, now: _port.now());
    _outbox = plan.outbox;
    if (body != null || went) keepNow();
    if (_disposed) return;
    if (plan.retry case final delay?) {
      _tellLater?.cancel();
      _tellLater = Timer(Duration(milliseconds: delay), _deliver);
    }
    if (plan.send case final item?) {
      _tellLater?.cancel();
      unawaited(_send(item.body, keep: true).then((sent) => _deliver(sent: item.number, went: sent)));
    }
  }

  @visibleForTesting
  void keepNow() {
    _keepTimer?.cancel();
    _keepTimer = null;
    _port.write(core.noteKeep(history: _note.history, folded: _foldedTo, outbox: _outbox));
  }

  static String _newId() => 's${NetCrypto.hex(NetCrypto.randomBytes(9))}';

  @visibleForTesting
  ({String text, ({String id,})? head}) get history => (text: _note.text, head: _note.head == null ? null : (id: _note.head!,));

  @override
  void dispose() {
    _disposed = true;
    _tellLater?.cancel();
    _saveTimer?.cancel();
    _keepTimer?.cancel();
    _askLater?.cancel();
    super.dispose();
  }
}

/// The app's: the note kept with the app's choices, and sent to the account's own devices as Buddies' own things are.
class AppNotesPort implements NotesPort {
  AppNotesPort(AppState this.app);
  AppNotesPort._unstarted() : app = null;

  final AppState? app;

  static const _key = 'notes_doc';

  @override
  String read() => app?.choice(_key, '') ?? '';

  @override
  void write(String json) {
    if (!OwnThings.turned) app?.keep(_key, json);
  }

  @override
  int now() => DateTime.now().millisecondsSinceEpoch;

  /// Only where this install runs the account's own network: a computer that follows its phone has none.
  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async {
    if (app == null || !Sms.ownNetwork) return false;
    try {
      return (await Net.instance.sendMine(Envelope(kind: NotesDoc.kind, body: body), room: keep ? 'kept' : 'live')).sent;
    } catch (_) {
      return false;
    }
  }

  /// What the account's other devices say of the note, and their saying they are here, which has the note asked for.
  void listen(NotesDoc doc) {
    Net.instance.listen((r) {
      if (!r.sealed || !Sms.ownNetwork) return;
      final me = Buddies.instance.me?.id;
      if (me == null || r.peer.id != me) return;
      if (r.envelope.kind == NotesDoc.kind) {
        doc.heard(r.envelope.body);
      } else if (r.envelope.kind == OwnRoom.helloKind) {
        final device = r.envelope.body['d'];
        unawaited(doc.hello(r.device ?? (device is String ? device : '')));
      }
    });
  }
}
