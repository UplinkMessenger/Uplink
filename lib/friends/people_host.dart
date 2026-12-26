part of 'buddies.dart';

/// What the core asks of the app for the friends it keeps: the routes and the relay, this person's own profile, the
/// accounts that moved to new keys, and what is sounded and counted.
mixin PeopleHost implements core.Host {
  /// Whose they are.
  Buddies? people;

  Buddies get _people => people ?? (throw const _Nobody());
  BuddiesPort get _port => _people._port;
  Homes? get _homes => _people._homes;

  /// Sends the account's other devices what they tell each other of people; null for anything else.
  Future<bool>? tellMine(Envelope envelope, {required bool keep}) => switch (people?._port) {
    final BuddiesMine port when Buddies._ownKinds.contains(envelope.kind) => port.sendMine(envelope, keep: keep),
    _ => null,
  };

  /// Only as the account that the friends are of: it may have been left meanwhile.
  @override
  Future<Uint8List> sign(String by, Uint8List words) async {
    final port = _port;
    if (port is! BuddiesSigner || (await port.me()).id != by) throw const _Nobody();
    return (port as BuddiesSigner).sign(words);
  }

  @override
  Future<core.Went> say({required String to, required String kind, required String body, required core.Way way}) async {
    final port = _port, envelope = _Said(kind, jsonDecode(body) as Map<String, Object?>, quiet: way == .quiet);
    await _people._keeping;
    var sent = false;
    try {
      sent = way == .every && port is _AppBuddiesPort ? await port.sendEveryWay(to, envelope) : await port.send(to, envelope, sealed: way != .clear);
    } catch (_) {}
    final held = port is BuddiesHeld ? port as BuddiesHeld : null;
    return (sent: sent, passedOn: people?._across?.passedOn(to) ?? false, held: held?.heldFor(to) ?? false, here: held?.hereNow(to) ?? false);
  }

  @override
  Future<List<String>> friendsHere(List<String> ids) async => switch (_port) {
    final BuddiesHeld port => [for (final id in ids) if (port.hereNow(id)) id],
    _ => const [],
  };

  /// A plain name is the same person on all of Uplink's relays: where this one does not have them, it is asked of the one that does.
  @override
  Future<core.WhoIs> whoIs({required String name, required String host, required bool dial}) async {
    final homes = _homes, at = host.isEmpty ? homes?.directoryHost : host;
    core.AccountKey? who;
    FoundOnRelay? found;
    var trouble = '';
    try {
      if (at == null) {
        who = await _port.whois(name);
      } else {
        found = await (homes ?? (throw const _Nobody())).whois(name, at, dial: dial || host.isEmpty);
        who = found == null ? null : (id: found.id, key: found.key);
      }
    } on MeError catch (e) {
      trouble = e.message;
    } on HomeError catch (e) {
      trouble = e.message;
    }
    final home = found?.home;
    return (
      who: who,
      home: home == null ? '' : jsonEncode(home.toJson()),
      here: at == null || (found?.here ?? false),
      talks: found?.talks ?? true,
      trouble: trouble,
      tooMany: trouble.contains('Too many lookups'),
    );
  }

  @override
  Future<String> heldName() async => _port is _AppBuddiesPort ? await Me.instance.heldName() ?? '' : throw const _Nobody();

  @override
  Future<bool> mayIntroduce() async => switch ((_port, _people._me)) {
    (final IntroductionPort port, final me?) => port.allowsIntroduction(me.id),
    _ => false,
  };

  @override
  Future<bool> handingOver() async => switch (_port) {
    final BuddiesMine port => port.handingOver,
    _ => false,
  };

  @override
  Future<List<String>> myPart(String part) async => [for (final piece in Me.instance.ownPieces(part)) jsonEncode(piece)];

  @override
  void takeMyPart({required String part, required int at, required String said}) => Me.instance.takeOwn(part, at, jsonDecode(said) as Map);

  @override
  void myWordsDue() => unawaited(Me.instance.syncOwnWords());

  @override
  void friendHome(String id, String home) => home.isEmpty ? _homes?.forget(id) : _homes?.give(jsonDecode(home) as Map<String, Object?>);

  @override
  void ownHome(String record) => _homes?.fromOwnDevice(jsonDecode(record));

  @override
  Future<List<String>> takeMove(String statement) async {
    final moves = Moves.instance, move = MoveStatement.check(jsonDecode(statement), now: DateTime.utc(9999));
    if (move == null) return const [];
    moves.take(move);
    return [if (moves.contested(move.o)) for (final other in moves.claims(move.o)) if (other.n != move.n) other.newKeyHex];
  }

  @override
  void chooseMove(String old, String to) {
    final moves = Moves.instance;
    if (moves.contested(old) && moves.claims(old).any((move) => move.n == to)) moves.choose(old, to);
  }

  @override
  void friendNews({required String id, required core.FriendNews news, required String what}) {
    void count(String event, [Map<String, Object> of = const {}]) => Analytics.instance.capture(event, of);
    void sound() => Sounds.instance.play(UiSound.notification);
    switch (news) {
      case .asked:
        count(UsageEvent.friendRequested, {'retry': false});
      case .askedAgain:
        count(UsageEvent.friendRequested, {'retry': true});
      case .asks:
        sound();
      case .saidYes:
        sound();
        count(UsageEvent.friendEstablished, {'direction': 'outgoing'});
      case .accepted:
        count(UsageEvent.friendAccepted);
        count(UsageEvent.friendEstablished, {'direction': 'incoming'});
      case .blocked:
        count(UsageEvent.blocked);
      case .paidBack || .paidKept:
        Buddies.onPaidAnswer?.call(id, what, news == .paidKept);
      case .plays:
        GameActivities.instance.heard(id, what.isEmpty ? null : jsonDecode(what));
    }
  }

  @override
  void nameNotice(core.NameChange change) => Buddies._nameNotices.add(change);

  @override
  void friendDid(int number, core.Did did) => people?._doing.remove(number)?.complete(did);
}

/// Nobody is here for whom it could be done.
class _Nobody implements Exception {
  const _Nobody();
}

/// What goes to a friend. A phone that is closed is not woken for what is [quiet].
class _Said extends Envelope {
  _Said(String kind, Map<String, Object?> body, {required bool quiet}) : _quiet = quiet, super(kind: kind, body: body);
  final bool _quiet;

  @override
  bool get nobodyWrote => _quiet || super.nobodyWrote;
}
