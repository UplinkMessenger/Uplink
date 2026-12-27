part of 'account.dart';

/// Starting over with new keys (docs/security/compromise-recovery.md; stage 3, the write side): for someone who thinks a device
/// of theirs was copied. New recovery words, a new identity made from them, a new password, and a move statement
/// (lib/net/move_statement.dart) carried to the relay, to friends, to circles, with paired computers forgotten and My
/// files copied to the new words' drive. Shipped off ([on]) until stage 4.
///
/// What happens, in order (each step is kept as it is done, in the install's secure storage, so a device that stops
/// half way goes on from there as it starts again):
///
/// 1. **Made** ([begin]): the new words, identity and password, the move statement, and the old words, identity and
///    account device kept beside them. Nothing is said anywhere yet.
/// 2. **Switched**: the new account put on the relay and this device listed under it (both through the connection the
///    app has now, the old identity's), this install's forward-secrecy keys and circle inbox made anew, the new words
///    and identity made this install's, and the app started again. Like [Account.finish], the new identity is written
///    before anything hangs off it; unlike it, every conversation, circle and file here stays.
/// 3. **The relay** ([run], after the start): the move handed to it from the new identity (`{"dir": "move"}`) before any
///    device or friend is told (section 3), then the account's part (`acct-move`, signed by both account keys).
/// 4. **Told**: each friend (a `moved` envelope, in the clear: a friend can open nothing sealed by the new keys until
///    they know them, and the statement carries them), each circle's room (`was` with the statement, and for a circle
///    this person owns a manifest handing it to the new keys, `om`), every paired computer forgotten, and My files
///    copied to the new drive and emptied from the old. Each is tried again as the app runs until it is done.
/// 5. **Done**: the old words and identity deleted from this device.
class Recovery extends ChangeNotifier {
  Recovery(this.account, {RecoveryWorld? world, Duration? again}) : _world = world, _again = again ?? Duration(milliseconds: rust.accountTimings().again);

  /// The switch: the flow is offered only while it is on (stage 4: on for everyone). What [run] does
  /// for a start already made goes on either way.
  static bool on = true;

  static Recovery? _instance;
  static Recovery get instance => _instance ??= Recovery(Account.instance);
  static set instance(Recovery? r) => _instance = r;

  final Account account;
  RecoveryWorld? _world;
  RecoveryWorld get world => _world ??= AppRecoveryWorld();
  final Duration _again;

  /// Where what it keeps is written: the install's secure storage, since it holds the old and new words.
  static const secretName = 'recovery';

  // The secure record passes through unchanged. Only the core opens it.
  String? _kept;
  Timer? _timer;
  bool _running = false;

  /// [Account._left] as what is held was made or read.
  int _since = 0;

  /// This device left the account since (removed from another device, or signed out): what was kept of the start over
  /// went with the account's words ([Account._forgetHere]), and none of it is gone on with or written again.
  rust.RecoverySchedule get _schedule => rust.recoverySchedule(
    since: _since, left: account._left, done: _progress?.done, againMicros: _again.inMicroseconds,
  );
  bool get _dropped => _schedule.dropped;

  /// Where the start over stands, for Settings › Security and the progress page; null where none was made here.
  RecoveryProgress? get progress => _dropped ? null : _progress;
  RecoveryProgress? _progress;
  void _replace(String? value) {
    final status = value == null ? null : rust.recoveryStatus(value);
    _kept = status == null ? null : value;
    _progress = status == null ? null : RecoveryProgress._(status);
  }

  bool get underway => _schedule.underway;

  String? _why(String? password) => rust.recoveryWhy(signedIn: account.signedIn, browser: Sms.browser, paired: Sms.paired, underway: underway, password: password);
  String? get whyNot => _why(null);

  /// Reads what was kept, and goes on with a start over made here.
  Future<void> start() async {
    _since = account._left;
    _replace(await _read());
    if (_schedule.atStart) await _continue(start: true);
    notifyListeners();
    if (_schedule.first case final delay?) _wake(Duration(milliseconds: delay));
  }

  void _wake(Duration? delay) {
    _timer?.cancel();
    _timer = delay == null ? null : Timer(delay, () => unawaited(_turn()));
  }

  void _retry() {
    final delay = _schedule.retry;
    _wake(delay == null ? null : Duration(microseconds: delay));
  }

  Future<String?> _read() async {
    try {
      return await account.port.secretRead(secretName);
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(String value) async {
    var written = false;
    while (true) {
      switch (rust.recoverySave(since: _since, left: account._left, empty: value.isEmpty, written: written)) {
        case rust.RecoverySave.keep:
          break;
        case rust.RecoverySave.clear:
          value = '';
        case rust.RecoverySave.done:
          _replace(value);
          notifyListeners();
          return;
      }
      await account.port.secretKeep(secretName, value);
      written = true;
    }
  }

  rust.RecoveryHere _here(String id) => (address: account.address ?? '', device: account.device, id: id);

  /// Keeps the steps in the device's secure storage, before each change it has to survive.
  Future<bool> begin(AccountDraft draft, String password) async {
    final why = _why(password);
    if (why != null) throw AccountError(why);
    final left = account._left, oldAddress = account.address!;
    final words = (await account._keptWords())?.join(' ');
    if (!rust.recoveryOwned(oldAddress, words)) throw AccountError("This device's copy of the account can't be read. Sign in again.");
    final identity = await account.port.identityExport();
    final key = await account._stretch(password);
    if (!rust.accountContinues(left: account._left, since: left, leaving: account._leaving, address: account.address, active: oldAddress, resuming: false)) {
      throw AccountError('This device is not signed in.');
    }
    _since = left;
    try {
      await account._run(
        (core, work) =>
            core.recoveryMake(work: work, here: _here(NetKeys.fromScalar(identity).id), identity: identity, words: words!, next: draft.words.join(' '), key: key),
        recovery: this,
      );
      return await account.restart();
    } catch (_) {
      _retry();
      rethrow;
    }
  }

  /// Stops where this device left the account meanwhile ([_dropped]).
  void _stillHere() {
    if (_dropped) throw AccountError('This device is not signed in.');
  }

  /// One turn of everything still to do, and the next turn set where anything is left.
  Future<void> _turn() async {
    try {
      await run();
    } finally {
      _retry();
    }
  }

  /// Does what is left of a start over made here (steps 3 to 5): each part kept as it is done, so a turn that can't
  /// reach the relay, a friend or a circle leaves it for the next.
  Future<void> run() async {
    if (_running) return;
    _running = true;
    try {
      if (_dropped) {
        _replace(null);
        notifyListeners();
      }
      if (underway) await _continue(start: false);
    } catch (_) {
      // Tried again on the next turn.
    } finally {
      _running = false;
    }
  }

  Future<void> _continue({required bool start}) async {
    final id = start ? '' : NetKeys.fromScalar(await account.port.identityExport()).id;
    _stillHere();
    final done = await account._run(
      (core, work) => core.recoveryContinue(work: work, here: _here(id), kept: _kept!, start: start),
      recovery: this,
    );
    if (done?.yes == true) await account.restart();
    if (!underway) _timer?.cancel();
  }

  Future<List<rust.EntryStep>> _tell(rust.Core core, int work, String from, String to) async {
    final plan = await core.recoveryDelivery(work, await world.ready());
    if (plan == null) return [];
    final mv = MoveStatement(plan.statement);
    final friends = plan.friends.toSet(), circles = plan.circles.toSet();
    final drive = (jsonDecode(plan.drive) as Map).cast<String, Object?>();
    var computers = plan.computers;
    late final ({int told, int of}) told, said;
    late final bool copied;
    for (final action in plan.actions) {
      _stillHere();
      switch (action) {
        case rust.RecoveryAction.tellFriends:
          told = await world.tellFriends(mv, friends);
        case rust.RecoveryAction.tellCircles:
          final old = KeysSigner(NetKeys.fromScalar(NetCrypto.unhex(plan.identity)));
          said = await world.tellCircles(old, mv, circles);
        case rust.RecoveryAction.forgetComputers:
          computers = await world.forgetComputers();
        case rust.RecoveryAction.copyDrive:
          copied = await world.copyDrive(NetCrypto.unhex(from), NetCrypto.unhex(to), drive);
      }
    }
    _stillHere();
    return core.recoveryTold(
      work: work,
      friends: (names: friends.toList(), told: told.told, total: told.of),
      circles: (names: circles.toList(), told: said.told, total: said.of),
      computers: computers,
      files: jsonEncode(drive),
      copied: copied,
    );
  }

  /// Forgets what was kept of a start over that is finished, so the done page isn't shown again.
  Future<void> dismiss() async {
    if (underway) return;
    await _save('');
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Where a start over stands ([Recovery.progress]).
class RecoveryProgress {
  RecoveryProgress._(this._it);
  final rust.RecoveryStatus _it;
  bool get done => _it.done;
  bool get switched => _it.switched;
  bool get computers => _it.computers;
  bool get driveDone => _it.driveDone;
  String? get relay => _it.relay;
  int get friendsTold => _it.friendsTold;
  int get circlesTold => _it.circlesTold;
  int get filesCopied => _it.filesCopied;
  int? get friendsOf => _it.friendsOf;
  int? get circlesOf => _it.circlesOf;
  int? get filesOf => _it.filesOf;
  String? get problem => _it.problem;
  DateTime get at => DateTime.fromMillisecondsSinceEpoch(_it.at);
  bool get contested => _it.contested;
}

/// What a start over tells and copies, apart from the account and the relay: the app's own ([AppRecoveryWorld]), or a
/// test's.
abstract class RecoveryWorld {
  /// Whether friends and circles are read in (they start a moment after the app): nothing is counted before.
  Future<bool> ready();

  /// This install's forward-secrecy keys and circle inbox, made for the old identity, forgotten.
  Future<void> wipeIdentityKeys();

  /// [mv] told to each friend not in [done], who are added as they are told; how many of how many are told.
  Future<({int told, int of})> tellFriends(MoveStatement mv, Set<String> done);

  /// [mv] said in each circle's room not in [done] (by seed), signed by [old] as each 'was' is, and an owned circle
  /// handed to the new keys; how many of how many.
  Future<({int told, int of})> tellCircles(NetSigner old, MoveStatement mv, Set<String> done);

  /// Every computer paired with this phone forgotten; true once done (or there are none to forget here).
  Future<bool> forgetComputers();

  /// One turn of copying My files from the drive [oldMine] makes to [newMine]'s, what is done kept in [kept]; true once
  /// the old drive is empty.
  Future<bool> copyDrive(List<int> oldMine, List<int> newMine, Map<String, Object?> kept);
}
