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
  Recovery(this.account, {RecoveryWorld? world, Duration? again}) : _world = world, _again = again ?? const Duration(minutes: 2);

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

  Map<String, Object?>? _s;
  Timer? _timer;
  bool _running = false;

  /// [Account._left] as what is held was made or read.
  int _since = 0;

  /// This device left the account since (removed from another device, or signed out): what was kept of the start over
  /// went with the account's words ([Account._forgetHere]), and none of it is gone on with or written again.
  bool get _dropped => _since != account._left;

  /// Where the start over stands, for Settings › Security and the progress page; null where none was made here.
  RecoveryProgress? get progress => _s == null || _dropped ? null : RecoveryProgress._(_s!);

  /// A start over made here and not finished.
  bool get underway => _s != null && !_dropped && _s!['step'] != 'done';

  /// Why this device can't start over, in words a person can be shown; null where it can.
  String? get whyNot {
    if (!account.signedIn) return 'Sign in to your account first.';
    if (!Account.keepsWords) return 'Start over on your phone or computer: a browser keeps no recovery words.';
    if (Sms.paired) return 'This computer is the same you as your phone: start over on your phone, and pair this computer again after.';
    if (underway) return 'You\'re starting over already.';
    return null;
  }

  /// Reads what was kept, and goes on with a start over made here.
  Future<void> start() async {
    _since = account._left;
    _s = await _read();
    if (_s != null && !_dropped) await _continue(start: true);
    notifyListeners();
    if (underway) {
      // A moment for the routes, friends and circles to start: what is told goes through them.
      _timer?.cancel();
      _timer = Timer(const Duration(seconds: 15), () => unawaited(_turn()));
    }
  }

  Future<Map<String, Object?>?> _read() async {
    try {
      final text = await account.port.secretRead(secretName);
      if (text == null || text.isEmpty) return null;
      final j = jsonDecode(text);
      return j is Map ? j.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(String value) async {
    if (_dropped) value = '';
    await account.port.secretKeep(secretName, value);
    if (value.isNotEmpty && _dropped) {
      value = '';
      await account.port.secretKeep(secretName, '');
    }
    _s = value.isEmpty ? null : (jsonDecode(value) as Map).cast<String, Object?>();
    notifyListeners();
  }

  rust.RecoveryHere _here(String id) => (address: account.address ?? '', device: account.device, id: id);

  /// Keeps the steps in the device's secure storage, before each change it has to survive.
  Future<bool> begin(AccountDraft draft, String password) async {
    final why = whyNot;
    if (why != null) throw AccountError(why);
    if (password.length < 10) throw AccountError('A password is at least 10 characters.');
    final left = account._left, oldAddress = account.address!;
    final words = await account._keptWords();
    if (words == null || rust.accountAddress(words.join(' ')) != oldAddress) throw AccountError("This device's copy of the account can't be read. Sign in again.");
    final identity = await account.port.identityExport();
    final key = await account._stretch(password);
    if (left != account._left || !account._in(oldAddress)) throw AccountError('This device is not signed in.');
    _since = left;
    try {
      await account._run((core, work) => core.recoveryMake(
        work: work, here: _here(NetKeys.fromScalar(identity).id), identity: identity, words: words.join(' '), next: draft.words.join(' '), key: key,
      ), recovery: this);
      return await account.restart();
    } catch (_) {
      _timer?.cancel();
      if (underway) _timer = Timer(_again, () => unawaited(_turn()));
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
      _timer?.cancel();
      if (underway) _timer = Timer(_again, () => unawaited(_turn()));
    }
  }

  /// Does what is left of a start over made here (steps 3 to 5): each part kept as it is done, so a turn that can't
  /// reach the relay, a friend or a circle leaves it for the next.
  Future<void> run() async {
    if (_running) return;
    _running = true;
    try {
      if (_dropped) {
        _s = null;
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
    final done = await account._run((core, work) => core.recoveryContinue(work: work, here: _here(id), kept: jsonEncode(_s), start: start), recovery: this);
    if (done?.yes == true) await account.restart();
    if (!underway) _timer?.cancel();
  }

  Future<List<rust.EntryStep>> _tell(rust.Core core, int work, String from, String to) async {
    final s = _s!;
    final mv = MoveStatement.check(s['mv'], now: DateTime.utc(9999));
    if (mv == null || !await world.ready()) {
      await core.entryCancel(work);
      return [];
    }
    _stillHere();
    final old = KeysSigner(NetKeys.fromScalar(NetCrypto.unhex(s['oi'] as String)));
    final friends = {...(s['friends'] as List).cast<String>()};
    final told = await world.tellFriends(mv, friends);
    _stillHere();
    final circles = {...(s['circles'] as List).cast<String>()};
    final said = await world.tellCircles(old, mv, circles);
    _stillHere();
    final computers = s['computers'] == true || await world.forgetComputers();
    _stillHere();
    final drive = Map<String, Object?>.from(s['drive'] as Map);
    final copied = await world.copyDrive(NetCrypto.unhex(from), NetCrypto.unhex(to), drive);
    _stillHere();
    return core.recoveryTold(
      work: work, friends: (names: friends.toList(), told: told.told, total: told.of),
      circles: (names: circles.toList(), told: said.told, total: said.of), computers: computers, files: jsonEncode(drive), copied: copied,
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
  RecoveryProgress._(Map<String, Object?> s)
      : done = s['step'] == 'done',
        switched = s['step'] != 'made',
        relay = s['relay'] as String?,
        friendsTold = (s['friends'] as List? ?? const []).length,
        friendsOf = s['friendsOf'] as int?,
        circlesTold = (s['circles'] as List? ?? const []).length,
        circlesOf = s['circlesOf'] as int?,
        computers = s['computers'] == true,
        filesCopied = ((s['drive'] as Map?)?['copied'] as int?) ?? 0,
        filesOf = (s['drive'] as Map?)?['of'] as int?,
        driveDone = (s['drive'] as Map?)?['done'] == true,
        problem = s['problem'] as String?,
        at = DateTime.fromMillisecondsSinceEpoch((s['at'] as int?) ?? 0);

  final bool done, switched, computers, driveDone;

  /// What the relay said: 'ok', 'contested' (another new key was claimed too, within the day), 'beaten' (the old keys
  /// were moved to other new keys first); null while it hasn't been reached.
  final String? relay;
  final int friendsTold, circlesTold, filesCopied;

  /// How many there are to tell or copy; null until it was counted.
  final int? friendsOf, circlesOf, filesOf;
  final String? problem;
  final DateTime at;

  /// Whether someone else's new keys were claimed for the old ones too: friends see "two new keys".
  bool get contested => relay == 'contested' || relay == 'beaten';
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
