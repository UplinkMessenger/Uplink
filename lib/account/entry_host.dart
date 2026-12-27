part of 'account.dart';

/// Applies the core's account steps in order. The device number goes to disk before the next relay
/// question, and a batch of identity, profile and account changes is finished before a restart.
extension _EntryHost on Account {
  static int _number = 0;

  rust.EntryDevice get _device => (by: relay.hubId, name: profiles.deviceName, platform: Account._platform, hub: HubCarrier.device, computer: Sms.computer);

  String get _profile => jsonEncode(profiles.fill(AccountBackup(words: const [], identity: '')).toJson());

  Future<String> _stretch(String password, [String? settings]) async => await rust.accountStretch(password, settings) ?? (throw AccountError('That account could not be read.'));

  Future<rust.EntryStep?> _run(
    Future<List<rust.EntryStep>> Function(rust.Core, int) begin, {
    String? password,
    String? active,
    bool resuming = false,
    AccountRestore? restore,
    Recovery? recovery,
    String? identity,
  }) => AppCore.use((app) async {
    final core = app.running, work = ++_number, left = _left;
    var id = identity ?? '';
    void check() {
      if (!rust.accountContinues(left: _left, since: left, leaving: _leaving, address: address, active: active, resuming: resuming)) {
        throw AccountError('This device is not signed in.');
      }
    }

    try {
      check();
      var steps = await begin(core, work);
      while (steps.isNotEmpty) {
        check();
        final batch = steps;
        steps = [];
        for (final step in batch) {
          switch (step.act) {
            case rust.EntryAct.ask:
              check();
              String? reply;
              try {
                reply = jsonEncode(await relay.ask(_message(step.value)));
              } on AccountUnanswered {
                // The core decides whether to retry.
              } on AccountError catch (e) {
                reply = jsonEncode({'dir': 'err', 'err': e.message});
              }
              check();
              steps = await core.entryHeard(work, reply);
            case rust.EntryAct.stretch:
              final key = await _stretch(password!, step.value);
              steps = await core.entryStretched(work, key);
            case rust.EntryAct.wait:
              await Future<void>.delayed(Account.addAgainAfter ?? Duration(milliseconds: step.number!));
              steps = await core.entryAwake(work);
            case rust.EntryAct.choose:
              store.set(step.name, step.value);
            case rust.EntryAct.secret:
              if (step.name == Recovery.secretName) {
                await recovery!._save(step.value);
              } else {
                await port.secretKeep(step.name, step.value);
                if (_left != left && address == null) await port.secretKeep(step.name, '');
              }
              check();
            case rust.EntryAct.become:
              final keys = NetKeys.fromScalar(NetCrypto.unhex(step.value));
              id = keys.id;
              if (restore != null && identical(this, Account._instance) && Buddies.instance.me?.id != id) await Buddies.forget();
              check();
              await port.identityImport(keys.scalar, keys.public);
              check();
            case rust.EntryAct.take:
              await SharedChoices.rest();
              check();
              await profiles.apply(restore!.backup);
              check();
            case rust.EntryAct.turn:
              if (step.yes) {
                await SharedChoices.rest();
                check();
                OwnThings.moved(store, recovery?._progress?._it.previous ?? address ?? store.choice(OwnThings.ofKey, ''), step.name);
              } else if (OwnThings.turnTo(store, step.name, was: address, identity: id)) {
                KeptLists.instance.holdBack(step.name);
              }
            case rust.EntryAct.wipeInbox:
              await recovery!.world.wipeIdentityKeys();
              check();
            case rust.EntryAct.switchKeys:
              steps = await core.recoverySwitch(work: work, device: _device, profile: _profile);
            case rust.EntryAct.moved:
              await Moves.instance.take(_message(step.value));
              check();
            case rust.EntryAct.tell:
              steps = await recovery!._tell(core, work, step.value, step.key!);
            case rust.EntryAct.opened:
            case rust.EntryAct.done:
              return step;
            case rust.EntryAct.unanswered:
              throw AccountUnanswered();
            case rust.EntryAct.refused:
              throw AccountError(step.value);
            case rust.EntryAct.nobody:
              throw AccountNotFound();
            case rust.EntryAct.needsCode:
              throw AccountNeedsCode(approves: step.yes, automatic: step.number == 1);
            case rust.EntryAct.needsApproval:
              throw AccountNeedsApproval(step.name, step.value, online: step.number);
            case rust.EntryAct.mustWait:
              throw AccountMustWait(DateTime.fromMillisecondsSinceEpoch(step.number!));
            case rust.EntryAct.wrongPassword:
              throw AccountError("That password isn't right.");
            case rust.EntryAct.unreadable:
              throw _Unreadable();
            case rust.EntryAct.notListed:
              throw AccountError("Your account was made, but this device couldn't be added to it just now. Sign in to it with your username and password in Settings › Me.");
            case rust.EntryAct.badWords:
              throw AccountError("Those words don't add up. Check each one, and their order.");
            case rust.EntryAct.needsPassword:
              throw AccountError('Choose a password to keep a backup.');
            case rust.EntryAct.sameWords:
              throw AccountError('Those are your words now: new ones are needed.');
            case rust.EntryAct.wrongAccount:
              throw AccountError("That backup is not this account's.");
          }
        }
      }
      return null;
    } catch (_) {
      await core.entryCancel(work);
      rethrow;
    }
  });

  Map<String, dynamic> _message(String text) => (jsonDecode(text) as Map).cast<String, dynamic>();

  AccountRestore _opened(rust.EntryStep? step) {
    if (step == null) throw _Unreadable();
    final backup = AccountBackup.fromJson(jsonDecode(step.value));
    if (backup == null) throw _Unreadable();
    return AccountRestore(step.name, backup, step.sealed, passwordKey: PasswordKey.fromJson(step.key), backedUp: step.sealed != null);
  }

  Future<AccountRestore> _unlock(String password) async {
    final here = address;
    if (here == null) throw AccountError('This device is not signed in.');
    final opened = await rust.accountUnlock(password: password, copy: store.choice('acct_sealed', ''), address: here);
    if (opened == null) throw AccountError("That password isn't right.");
    if (!_in(here)) throw AccountError('This device is not signed in.');
    return _opened(opened);
  }

  Future<bool> _renew(AccountBackup backup, PasswordKey key, String here, {bool password = false}) async {
    if (!_in(here)) return false;
    try {
      final result = await _run(
        (core, work) => core.accountRenew(
          work: work,
          device: _device,
          address: here,
          backup: jsonEncode(backup.toJson()),
          key: key.toJson(),
          renewal: (password: password, lists: Me.instance.goodListsKey.isNotEmpty),
        ),
        active: here,
      );
      return result != null;
    } on _Unreadable {
      if (password) rethrow;
      return false;
    } on AccountError {
      if (!_in(here) && !password) return false;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _roster(rust.RosterRequest what, {String? number, AccountKeys? keys}) async {
    final here = address;
    if (here == null) throw AccountError('This device is not signed in.');
    if (rust.accountRosterPassword(request: what, browser: Sms.browser, keys: keys != null)) {
      throw AccountError('Type your password first: this browser keeps nothing that can change your account.');
    }
    final words = keys?._words ?? await _keptWords();
    final request = await rust.rosterAsk(what: what, device: _device, words: words?.join(' '), address: here, number: number ?? device, now: _now);
    if (request == null || !rust.accountRosterCurrent(request: what, address: address, was: here, inFlight: _leaving)) {
      throw AccountError("This device's copy of the account can't be read. Sign in again.");
    }
    return relay.ask(_message(request));
  }

  int get _now => AppCore.clock().millisecondsSinceEpoch;
}

class _Unreadable extends AccountError {
  _Unreadable() : super('That account could not be read.');
}
