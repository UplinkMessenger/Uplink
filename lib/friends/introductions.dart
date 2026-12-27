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
  bool get available => core.buddyIntrosOpen(open: _open, mine: _mine, current: myName);

  /// Those that are still open, the newest first.
  List<Introduction> get items => available ? _items : const [];
  int get waiting => core.buddyWaiting(0, items);

  /// Whom something can be asked of, or who can be offered.
  List<Buddy> get choices {
    if (_b._remote) {
      final shown = _b.shownFriends;
      final rows = core.buddyIntroducible(mine: myName, shown: [for (final b in shown) b.username], blocked: [for (final b in _b.blocked) b.username]);
      return [for (final i in rows) shown[i]];
    }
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
    final peer = core.buddyIntroPeer(
      id: id,
      items: items,
      standing: [
        for (final entry in _b._index.names)
          if (entry.standing case final i?) (name: entry.username, value: _b.all[i].id),
      ],
    );
    return peer == null ? null : _b.byId(peer);
  }

  Future<void> ask(String question, Iterable<String> friends) async {
    final to = friends.toList();
    _b._remote
        ? await _phone(.ask, question: question, friends: to)
        : await _b._doOr((it, number) => it.introductionAsk(number: number, question: question, friends: to));
  }

  Future<void> offer(String id, String candidate, String note) async {
    _b._remote
        ? await _phone(.offer, id: id, candidate: candidate, note: note)
        : await _b._doOr((it, number) => it.introductionOffer(number: number, id: id, candidate: candidate, note: note));
  }

  Future<void> accept(String id) async {
    _b._remote ? await _phone(.accept, id: id) : await _b._doOr((it, number) => it.introductionAccept(number, id));
  }

  Future<void> close(String id) async {
    _b._remote ? await _phone(.close, id: id) : await (await _b._up()).introductionClose(id);
  }

  void _dispose() {
    _open = false;
    _watch?.cancel();
  }

  // A paired computer is shown what its phone has, and asks the phone for the rest.

  String? _owner;

  Future<void> _phone(core.BuddyIntroAction action, {String id = '', String candidate = '', String note = '', String question = '', List<String> friends = const []}) =>
      _b._ask(.introductions, extra: core.buddyIntroRequest(
        owner: _owner, mine: myName,
        command: (action: action, id: id, question: question, friends: friends, candidate: candidate, note: note),
      ));

  Map<String, Object>? _forComputer() => available
      ? (jsonDecode(core.buddyIntroductions(owner: _b.me!.id, mine: myName, items: items)) as Map).cast<String, Object>()
      : null;

  void _fromPhone(String said) {
    final snapshot = core.buddyIntroductionsRead(said);
    _owner = snapshot?.owner;
    _mine = snapshot?.mine ?? _mine;
    _show((open: snapshot != null, items: snapshot?.items ?? const []));
  }

  Future<void> _onPhone(String text) async {
    final command = core.buddyIntroCommand(request: text, owner: _b.me?.id, mine: myName, available: available);
    if (command == null) throw MeError(Buddies._why(.gone));
    return switch (command.action) {
      .ask => ask(command.question, command.friends),
      .offer => offer(command.id, command.candidate, command.note),
      .accept => accept(command.id),
      .close => close(command.id),
    };
  }
}
