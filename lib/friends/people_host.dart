part of 'buddies.dart';

/// What the core asks of the app for the friends it keeps: the key somebody is reached with, the relay's directory, this
/// person's own profile, and what is sounded and counted.
mixin PeopleHost implements core.Host {
  Net get network;
  bool holdsKeyOf(String who);

  /// Whose they are.
  Buddies? people;

  Buddies get _people => people ?? (throw const _Nobody());
  BuddiesPort get _port => _people._port;

  /// Only as the account that the friends are of: it may have been left meanwhile.
  @override
  Future<Uint8List> sign(String by, Uint8List words) async {
    final port = _port;
    if (port is! BuddiesSigner || (await port.me()).id != by) throw const _Nobody();
    return (port as BuddiesSigner).sign(words);
  }

  /// The phone works out from the list which key something for somebody is sealed with, so what was said of it last is kept
  /// first.
  @override
  Future<bool> netKey(String who) async {
    await people?._keeping;
    who == network.id ? await network.mine() : await network.refresh();
    return holdsKeyOf(who);
  }

  @override
  Future<core.WhoHere> whoisHere(String name) async {
    try {
      return (who: await _port.whois(name), trouble: '');
    } on MeError catch (e) {
      return (who: null, trouble: e.message);
    }
  }

  @override
  Future<String> heldName() async => _port is _AppBuddiesPort ? await Me.instance.heldName() ?? '' : throw const _Nobody();

  @override
  Future<List<String>> myPart(String part) async => [for (final piece in await Me.instance.ownPieces(part)) jsonEncode(piece)];

  @override
  void takeMyPart({required String part, required int at, required String said}) => Me.instance.takeOwn(part, at, jsonDecode(said) as Map);

  @override
  void myWordsDue() => unawaited(Me.instance.syncOwnWords());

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
      case .plays:
        GameActivities.instance.heard(id, what.isEmpty ? null : jsonDecode(what));
    }
  }

  @override
  void nameNotice(core.NameChange change) => Buddies._nameNotices.add(change);

  @override
  void friendMoveProgress({required int number, String? id, required int told, required int of}) {
    final moving = people?._moving;
    if (id != null) {
      moving?[number]?.done.add(id);
    } else {
      moving?.remove(number)?.finish.complete((told: told, of: of));
    }
  }

  @override
  void friendDid(int number, core.Did did) => people?._doing.remove(number)?.complete(did);
}

/// Nobody is here for whom it could be done.
class _Nobody implements Exception {
  const _Nobody();
}
