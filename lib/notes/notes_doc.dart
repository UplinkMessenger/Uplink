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
  NotesDoc(this._port) : _state = core.noteOpen(_port.read());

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
  static final kind = core.noteKind();

  static final _delays = core.noteDelays();
  static final saveAfter = Duration(milliseconds: _delays.save);
  static final answerEvery = Duration(milliseconds: _delays.answer);
  static final askRetry = Duration(milliseconds: _delays.ask);

  final NotesPort _port;
  core.NoteSession _state;
  final _timers = <core.NoteClock, Timer>{};
  bool _disposed = false;

  String get text => _state.editor.draft ?? _state.saved.text;
  bool get empty => _state.editor.empty;

  void start() {
    final port = _port;
    if (port is AppNotesPort) port.listen(this);
    unawaited(ask());
  }

  /// The note typed in: saved once typing stops.
  void edited(String words) {
    final change = core.noteEdit(text, words);
    if (change != null) {
      unawaited(_run((state: (saved: _state.saved, editor: change.editor), actions: change.actions)));
    }
  }

  /// Save immediately when the editor or the foreground is left.
  void flush() => unawaited(_run(core.noteFlush(_state, _port.now())));

  void fold(List<({String body, int at})> messages) =>
      unawaited(_run(core.noteFold(state: _state, messages: messages, now: _port.now())));

  static String foldedText(List<String> messages) => core.noteParagraphs(messages);

  Future<void> hello(String device) => _run(core.noteAsk(state: _state, device: device, now: _port.now()));
  Future<void> ask() => hello('');

  void heard(Map body) {
    final String message;
    try {
      message = jsonEncode(body);
    } catch (_) {
      return;
    }
    unawaited(_run(core.noteReceive(state: _state, message: message, now: _port.now())));
  }

  Future<void> _post(core.NotePost post) async {
    final went = await _port.send(jsonDecode(post.body) as Map<String, Object?>, keep: post.keep);
    await _run(core.notePosted(state: _state, post: post, went: went, now: _port.now()));
  }

  /// The core chooses each write, timer operation and message. Apply synchronous
  /// work before returning, even when a network operation has yet to finish.
  Future<void> _run(core.NoteWork work) {
    _state = work.state;
    if (_disposed) {
      work.actions.writes.forEach(_port.write);
      return Future.value();
    }
    for (final alarm in work.actions.alarms) {
      _timers.remove(alarm.clock)?.cancel();
      if (alarm.delay case final delay?) {
        _timers[alarm.clock] = Timer(Duration(milliseconds: delay), () {
          _timers.remove(alarm.clock);
          unawaited(_run(core.noteAlarm(state: _state, clock: alarm.clock, now: _port.now())));
        });
      }
    }
    final going = [for (final post in work.actions.posts) _post(post)];
    work.actions.writes.forEach(_port.write);
    for (var i = 0; i < work.actions.notify; i++) {
      notifyListeners();
    }
    return Future.wait(going).then<void>((_) {});
  }

  @visibleForTesting
  void keepNow() => unawaited(_run(core.noteKeep(_state)));


  @visibleForTesting
  ({String text, ({String id,})? head}) get history {
    final view = _state.saved;
    return (text: view.text, head: view.head == null ? null : (id: view.head!,));
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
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
    final room = core.noteRoom(started: app != null, own: Sms.ownNetwork, keep: keep);
    if (room == null) return false;
    try {
      return (await Net.instance.sendMine(Envelope(kind: NotesDoc.kind, body: body), room: room)).sent;
    } catch (_) {
      return false;
    }
  }

  /// What the account's other devices say of the note, and their saying they are here, which has the note asked for.
  void listen(NotesDoc doc) {
    Net.instance.listen((r) {
      final device = r.envelope.body['d'];
      final input = core.noteIncoming(
        sealed: r.sealed, own: Sms.ownNetwork, me: Buddies.instance.me?.id, peer: r.peer.id,
        kind: r.envelope.kind, hello: OwnRoom.helloKind, device: r.device, declared: device is String ? device : null,
      );
      if (input == null) return;
      if (input.message) {
        doc.heard(r.envelope.body);
      } else {
        unawaited(doc.hello(input.device));
      }
    });
  }
}
