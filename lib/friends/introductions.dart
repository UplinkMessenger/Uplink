part of 'buddies.dart';

/// What a [BuddiesPort] adds where its account can be introduced to friends of its friends.
abstract interface class IntroductionPort implements BuddiesSigner {
  String recall(String key);
  void remember(String key, String value);
}

typedef Introduction = core.IntroRow;
typedef IntroRole = core.IntroRole;

extension IntroductionShown on Introduction {
  int get until => at + Introductions.lifetime.inMilliseconds;
  bool get offered => note.isNotEmpty;

  /// Whether this person is to say something.
  bool get needsAnswer => core.introductionWaits(role: role, offered: offered, approved: approved, connected: connected);
}

/// A question to friends for somebody who can help, and those who are asked whether they would. What is asked, and what
/// is made sure of on the way, is the core's (native/core/src/people/introductions.rs).
class Introductions {
  Introductions._(this._b);
  final Buddies _b;

  static const kind = 'intro-v1';
  static final _limits = core.introductionLimits();
  static final lifetime = Duration(milliseconds: _limits.lifetime);
  static final maxQuestion = _limits.question, maxNote = _limits.note, maxFriends = _limits.friends;

  bool _open = false;

  /// The username they were read under.
  String _mine = '';
  List<Introduction> _items = const [];

  void _show(core.Introductions now) {
    final told = _open || now.open;
    _open = now.open;
    _items = now.items;
    if (told) _b._heard();
  }

  String get myName => _b._remote ? _mine : _b._port.username ?? '';

  /// Whether there can be any now.
  bool get available => _open && _mine == myName;

  /// Those that are still open, the newest first.
  List<Introduction> get items => available ? _items : const [];
  int get waiting => items.where((i) => i.needsAnswer).length;

  /// Whom something can be asked of, or who can be offered.
  List<Buddy> get choices {
    if (_b._remote) return [for (final b in _b.shownFriends) if (Me.goodUsername(b.username) && b.username != myName && _b.blockedFor(b.username) == null) b];
    _watch ??= _b._running?.introducible().listen((ids) {
      _choices = ids;
      _b._heard();
    });
    return [for (final id in _choices) ?_b.byId(id)];
  }

  List<String> _choices = const [];
  StreamSubscription<Object?>? _watch;

  /// Whom [id] led to, where a message can be written to them now.
  Buddy? chatPeer(String id) {
    final it = items.where((i) => i.id == id).firstOrNull;
    final peer = it == null || it.peer.isEmpty ? null : _b.standingFor(it.username);
    return peer?.id == it?.peer ? peer : null;
  }

  Future<void> ask(String question, Iterable<String> friends) async {
    final to = friends.toSet().toList();
    _b._remote
        ? await _phone('ask', {'q': question.trim(), 'ids': to})
        : await _b._doOr((it, number) => it.introductionAsk(number: number, question: question, friends: to));
  }

  Future<void> offer(String id, String candidate, String note) async {
    _b._remote
        ? await _phone('offer', {'id': id, 'candidate': candidate, 'note': note})
        : await _b._doOr((it, number) => it.introductionOffer(number: number, id: id, candidate: candidate, note: note));
  }

  Future<void> accept(String id) async {
    _b._remote ? await _phone('accept', {'id': id}) : await _b._doOr((it, number) => it.introductionAccept(number, id));
  }

  Future<void> close(String id) async {
    _b._remote ? await _phone('close', {'id': id}) : await (await _b._up()).introductionClose(id);
  }

  void _dispose() {
    _open = false;
    _watch?.cancel();
  }

  // A paired computer is shown what its phone has, and asks the phone for the rest.

  String? _owner;

  Future<void> _phone(String action, Map<String, Object> data) =>
      _b._ask({'op': 'introductions', 'action': action, 'owner': _owner, 'mine': myName, ...data});

  Map<String, Object>? _forComputer() => available
      ? {
          'owner': _b.me!.id,
          'mine': myName,
          'items': [
            for (final i in items)
              {
                'id': i.id,
                'at': i.at,
                'role': i.role.name,
                'q': i.question,
                'friend': i.friend,
                'name': i.friendName,
                'mine': myName,
                if (i.offered) 'note': i.note,
                if (i.candidateName.isNotEmpty) 'candidateName': i.candidateName,
                if (i.approved) 'approved': true,
                if (i.connected) 'connected': true,
                if (i.username.isNotEmpty) ...{'username': i.username, 'match': i.peer},
              },
          ],
        }
      : null;

  void _fromPhone(Object? said) {
    var items = const <Introduction>[];
    if (said case {'owner': final String owner, 'mine': final String mine, 'items': final List all}) {
      _owner = owner;
      _mine = mine;
      items = [for (final i in all) ?_read(i)];
    } else {
      _owner = null;
    }
    _show((open: _owner != null, items: items));
  }

  static Introduction? _read(Object? j) => switch (j) {
    {'id': final String id, 'at': final int at, 'role': final String role, 'q': final String question, 'friend': final String friend, 'name': final String name} =>
      (
        id: id,
        at: at,
        role: IntroRole.values.asNameMap()[role] ?? .asker,
        question: question,
        friend: friend,
        friendName: name,
        note: '${j['note'] ?? ''}',
        candidateName: '${j['candidateName'] ?? ''}',
        approved: j['approved'] == true,
        connected: j['connected'] == true,
        username: '${j['username'] ?? ''}',
        peer: '${j['match'] ?? ''}',
      ),
    _ => null,
  };

  Future<void> _onPhone(Map<String, Object?> what) async {
    if (available && what['owner'] == _b.me?.id && what['mine'] == myName) {
      switch (what) {
        case {'action': 'ask', 'q': final String question, 'ids': final List ids}:
          return ask(question, ids.whereType());
        case {'action': 'offer', 'id': final String id, 'candidate': final String candidate, 'note': final String note}:
          return offer(id, candidate, note);
        case {'action': 'accept', 'id': final String id}:
          return accept(id);
        case {'action': 'close', 'id': final String id}:
          return close(id);
      }
    }
    throw MeError(Buddies._why(.gone));
  }
}
