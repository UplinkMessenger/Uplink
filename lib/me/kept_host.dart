part of 'me.dart';

/// Why something that the relay keeps for the account was not read or written.
class KeptFault implements Exception {
  const KeptFault(this.not);
  final core.KeptNot not;
  @override
  String toString() => 'KeptFault: ${not.name}';
}

/// What the core asks for what the relay keeps for the account, answered by [Me].
mixin KeptHost implements core.Host {
  core.Core get running;

  /// Whose account it is. A question that comes before there is one is not answered.
  Me? keeper;
  Me get _keeper => keeper ?? (throw const core.CoreRefusal('No account yet'));

  /// Keeps in [store] what goes with the account: how far each of its records was seen, and this device's copy of them.
  void keepAccount(MeStore store, {required Me of}) {
    keeper = of;
    running.add(
      core.CorePart(
        kept: {for (final begin in _under) ...store.withPrefix(begin)},
        under: _under,
        // A screen draws the switch from the app's choices.
        keep: (name, value) => name == 'plugins_sync_on' ? store.set(name, value) : store.keep(name, value),
        begin: (_) {
          for (final work in [..._works.keys]) {
            accountSaid(work: work, not: core.KeptNot.away);
          }
        },
      ),
    );
  }

  static const _under = ['curl_', 'shared_', 'portable_', 'plugins_sync'];

  final _works = <int, Completer<String?>>{};
  int _asked = 0;

  /// Has the core do [what] for the account, and gives what it says of it. Throws a [KeptFault] where that could not be done.
  Future<String?> forAccount(Future<void> Function(core.Core core, int work) what) {
    final work = ++_asked, done = _works[work] = Completer<String?>();
    what(running, work).catchError((Object _) => accountSaid(work: work, not: core.KeptNot.away));
    return done.future;
  }

  @override
  void accountSaid({required int work, String? said, core.KeptNot? not}) {
    final done = _works.remove(work);
    not == null ? done?.complete(said) : done?.completeError(KeptFault(not));
  }

  @override
  Future<core.AccountHere> accountHere() => _keeper._here();

  @override
  Future<core.RelayWords> relayAsk(String ask, int within) => _keeper._askKept(ask, Duration(milliseconds: within));

  @override
  void listsKey({required String own, required String before, required bool good, required bool taken}) => keeper?._listsKey(own, before, good: good, taken: taken);

  @override
  void keptLost(bool lost) => keeper?.curlLost.value = lost;

  @override
  Future<bool> listsRecover(String copy) async {
    await KeptLists.instance.recover((jsonDecode(copy) as Map).cast<String, Object?>());
    await KeptLists.instance.pull();
    return true;
  }

  @override
  Future<core.OwnWordsAt> ownWordsAt() async => (words: _keeper.ownAt('words'), callSign: _keeper.ownAt('callsign'));
}
