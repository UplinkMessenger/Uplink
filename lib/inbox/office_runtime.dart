/// Headless host for a single provider. Only its own session and the current
/// visibility of the app are handed to the child over its private stdio pipes.
library;

import 'dart:async';
import 'inbox_models.dart';
export 'inbox_models.dart';

/// One provider can read and update only its own session.
class AdapterSession {
  AdapterSession(String provider, [this._session = '', this._save]) : _key = '${provider}_session';
  final String _key;
  String _session;
  final void Function(String)? _save;

  String choice(String key, String fallback) => key == _key ? _session : fallback;

  void set(String key, String value) {
    if (key != _key) throw ArgumentError.value(key);
    _session = value;
    _save?.call(value);
  }
}

class PacedTimer {
  PacedTimer(this.visible, this.away, this.tick) {
    _active.add(this);
    _arm();
  }
  static final _active = <PacedTimer>{};
  static bool _visible = true;
  final Duration visible;
  final Duration? away;
  final void Function() tick;
  Timer? _timer;
  void _arm() {
    _timer?.cancel();
    final delay = _visible ? visible : away;
    if (delay != null) _timer = Timer.periodic(delay, (_) => tick());
  }

  static void update(bool visible) {
    if (visible == _visible) return;
    _visible = visible;
    for (final timer in _active.toList()) {
      timer._arm();
      if (visible) timer.tick();
    }
  }

  void cancel() {
    _timer?.cancel();
    _active.remove(this);
  }
}

abstract class InboxNetwork {
  static bool sameChats(List<InboxChat> a, List<InboxChat> b) => sameInboxChats(a, b);
  void Function()? changed;
  Set<String> hiddenFromDirectory = {};
  void sendFailed() => (Zone.current[#failure] as void Function()?)?.call();
  void notifyListeners() => changed?.call();
  void dispose() => changed = null;
  bool acceptsLookup(String q) => q.trim().length >= 2 && q.trim().length <= 100;
  String get id;
  String get name;
  bool get soon;
  String? get portableAccountId;
  String? get account;
  String? get error;
  InboxState get state;
  InboxStep get step;
  List<InboxChat> get chats;
  List<InboxMessage> messagesOf(String chat);
  Future<void> start(AdapterSession app);
  Future<Object?> begin();
  void cancel();
  TeamsCode? get code => null;
  Future<void> signOut();
  String? faceOf(String user) => null;
  Future<void> clearLeft(AdapterSession app) async {}
  set watching(String? chat);
  bool get canReply;
  bool get canReact;
  String get lookupHint;
  bool get hasThreads => false;
  bool threadsIn(String chat) => false;
  List<String> get reactionChoices => const [];
  bool get anyReaction => true;
  Future<List<InboxContact>> lookupPeople(String q, {String? scope});
  Future<List<InboxContact>> findPeople(String query) async => const [];
  Future<String?> chatWith(InboxContact contact) async => null;
  bool canDeleteForEveryone(String chat, InboxMessage message);
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async => throw UnsupportedError('Cannot delete');
  Future<void> load(String chat, {bool older = false});
  Future<void> send(String chat, String text);
  Future<void> reply(String chat, String message, String text);
  Future<void> markRead(String chat);
  Future<void> react(String chat, String message, String emoji, {bool remove = false});
  void wantFile(int fileId) {}
  Future<String?> fileOf(int fileId) async => null;
}

abstract class TeamsConnection extends InboxNetwork {}

abstract class GoogleChatConnection extends InboxNetwork {}
