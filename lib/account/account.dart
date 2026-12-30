import 'dart:async';
import 'dart:convert';
import '../platform_info.dart';

import 'package:flutter/foundation.dart';

import 'dart:io' show Directory;

import 'package:uplink_core/uplink_core.dart' as rust;
import '../app_core.dart';
import '../analytics/analytics.dart';
import '../chat/kept_lists.dart';
import '../circles/circles.dart';
import '../files/files_store.dart' show FilesStore;
import '../files/folder_sync.dart' show FolderSync;
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../github/github.dart';
import '../mcp_images/session.dart';
import '../inbox/account_helper.dart' show AccountHelper;
import '../inbox/inbox.dart' show Inbox, InboxNetwork;
import '../me/me.dart';
import 'package:uplink_routes/carrier.dart';
import '../net/move_statement.dart';
import '../net/moves.dart';
import 'package:uplink_crypto/crypto.dart';
import '../net/hub_carrier.dart';
import '../net/ledger.dart' show Ledger;
import '../net/net.dart';
import '../sms.dart';
import '../work/work.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'own_things.dart';
import 'recovery_world.dart';
import 'shared_choices.dart';

part 'entry_host.dart';
part 'recovery.dart';

/// An Uplink account on this install.
///
/// - **Making one** ([draft], then [create]): twelve recovery words, the address they make (the account's id), a password.
///   The Uplink identity is the words' own where this install has nothing yet (no username, friends or circles), and
///   then the install takes it on and starts again; elsewhere it is the key the install already has, so nobody who
///   knows it has to add it again. Either way the identity and the words go in a backup sealed with the password and
///   with the words, kept on the relay (services/relay/lib/accounts.dart), and the device is listed under the account.
/// - **Signing in** ([textCode], [signInWithPassword]; or [signInWithWords]) opens the backup, then
///   [finish] makes its identity this install's, puts its profile, friends and circles in place, and starts the app
///   again from nothing, so nothing goes on as the fresh install it was.
/// - **On this device**: the address and this device's number in the preferences, the password's sealed copy there
///   too (it is sealed; it is what "show my recovery words" and a new password open), and the words in the install's
///   secure storage (Android's Keystore-sealed vault, the Keychain), never in the preferences. A page in a browser
///   keeps no words and no password key at all ([keepsWords]): it opens them from the sealed copy with the password
///   each time they are wanted ([keysWith]).
/// - **Signed out, or removed from the account from another device**, a device of its own (an iPhone, a computer with
///   no phone, a page in a browser) can delete everything of the account it keeps ([signOut] with everything; always
///   in a browser, and always once removed); an Android phone, or a computer paired with one, forgets the account's
///   words and keys.
class Account extends ChangeNotifier {
  Account({required this.relay, required this.port, required this.store, required this.profiles});

  /// The app's account, made on first use; a test puts its own in place.
  static Account? _instance;
  static Account get instance => _instance ??= Account(relay: HubAccountRelay(), port: SmsAccountPort(), store: _NoStore(), profiles: AppAccountProfiles());
  static set instance(Account? a) => _instance = a;

  // What it works through: the relay's accounts, the install itself (its key, its vault, starting again), the
  // preferences, and the profile that goes in a backup.
  final AccountRelay relay;
  final AccountPort port;
  MeStore store;
  final AccountProfiles profiles;

  /// Puts the app's preferences in place (people.dart) and asks the relay whether this device is still signed in; or,
  /// where a sign-in here was cut short, finishes it ([resume]).
  void start(MeStore store) {
    this.store = store;
    notifyListeners();
    _hearAsks();
    unawaited(() async {
      var cleaned = false;
      while (true) {
        switch (rust.accountStart(browser: Sms.browser, cleaned: cleaned, signedIn: signedIn)) {
          case rust.AccountStart.removeWords:
            await _dropKeptWords();
            cleaned = true;
          case rust.AccountStart.check:
            await Circles.instance.readInitialList(check);
            return;
          case rust.AccountStart.resume:
            await resume();
            return;
        }
      }
    }());
  }

  // --- what this device keeps -----------------------------------------------------------------------------------------

  // Names in the install's secure storage: the recovery words, and the key the password made ([PasswordKey]).
  static const _words = 'account_words';
  static const _pwKey = 'account_pwkey';

  /// Whether this install keeps the recovery words and the key the password makes where it keeps its keys (Android's
  /// Keystore-sealed vault, the Keychain): every device but a page in a browser. A browser keeps neither: anything that
  /// runs in the page can open what the page keeps (lib/web/store.dart), so there the words are opened from the
  /// password's copy of the backup each time they are wanted ([keysWith], [revealWords]) and forgotten again, and only
  /// what the app needs from them day to day is kept: the key the account's devices seal copies to each other with
  /// ([Me.mineSecret]), which opens those copies of what is said with friends by username, both ways and never
  /// changing, and none of the account's other keys.
  static bool get keepsWords => rust.accountKeepsWords(Sms.browser);

  /// A browser's store from a build before it kept no words: the key made from them kept in their place, and the
  /// words and the password's key deleted.
  Future<void> _dropKeptWords() async {
    try {
      final words = await port.secretRead(_words);
      final pk = await port.secretRead(_pwKey);
      for (final step in rust.accountBrowserUpgrade(words, pk?.isNotEmpty ?? false)) {
        await port.secretKeep(step.name, step.value);
      }
    } catch (_) {}
  }

  /// The account's address, EIP-55 capitals; null where this device is in none.
  rust.AccountInstall get _install =>
      rust.accountInstall(address: store.choice('acct_address', ''), automatic: store.choice('acct_pw_auto', ''), joined: store.choice('acct_joined', ''), browser: Sms.browser);
  String? get address => _install.address;
  bool get signedIn => _install.signedIn;

  /// Counted up each time this device leaves its account ([_forgetHere]): a start over kept from before is let go of
  /// ([Recovery]), since what it keeps holds the account's words.
  int _left = 0;

  /// More than nothing while this device is on its way out of its account ([signOut], [deleteAccount]). The relay is
  /// told first, and the address goes only once it has answered: what was begun as the account before that, and waited
  /// (for the account's keys, for an answer), goes no further ([_in]). A backup being sealed would put an account just
  /// deleted on the relay again, and a listing a device just signed out back on the account's list.
  int _leaving = 0;

  Future<T> _onTheWayOut<T>(Future<T> Function() work) async {
    _leaving++;
    try {
      return await work();
    } finally {
      _leaving--;
    }
  }

  /// Whether this device is in the account at [address] still, and not on its way out of it.
  bool _in(String address) => rust.accountActive(address: store.choice('acct_address', ''), expected: address, leaving: _leaving);

  /// This device's number under the account (32 hex digits), what the devices list knows it by.
  String get device {
    final had = store.choice('acct_device', '');
    final made = rust.accountNumber(had);
    if (made != null) store.set('acct_device', made);
    return made ?? had;
  }

  /// 'seed' where the identity is the words' own, 'bound' where it was the install's before the account.
  String get mode => store.choice('acct_mode', 'seed');

  /// The relay said this device was removed from the account (from another device): with the account's own signed
  /// words for it, on a device of its own ([removalProven]); on an Android phone or a paired computer, by its saying so.
  bool removedHere = false;

  /// A device of its own the relay doesn't know as one of the account's, with nothing signed by the account to say it
  /// was removed: another relay than the account's (Settings › Routes), a relay that lost what it kept, a sign-up whose
  /// listing never arrived, or a relay saying what isn't so. Nothing is deleted or forgotten for it; Settings › Me says
  /// so, and offers to sign in again (lib/ui/account/account_screens.dart).
  bool unknownHere = false;

  /// When this device last became the account's (ms; `acct_joined`): a removal signed before it is an old one, said
  /// again (a relay replaying what it kept from before this device was added again), and is not taken.
  int get joinedAt => _install.joined;

  /// Whether [proof] (what `acct-hello` hands back with `known: false`, services/relay/lib/accounts.dart) is the account's own
  /// signed removal of [device]: the account key's signature (EIP-191) over a `devices` body naming [address] and
  /// removing [device], made no earlier than ten minutes (the relay's allowance for clocks) before [joinedAt]. Nothing
  /// else that a relay says, or makes up, passes: only the account's words can make it.
  static bool removalProven(Object? proof, {required String address, required String device, int joinedAt = 0}) {
    try {
      return rust.rosterRemoved(proof: jsonEncode(proof), address: address, number: device, joined: joinedAt);
    } catch (_) {
      return false;
    }
  }

  Future<List<String>?> _keptWords() async => rust.accountKeptWords(await port.secretRead(_words));

  /// The recovery words this device keeps, to hand to a new device of the person's that a phone signed in here scanned
  /// the code of (GMFB-45; lib/account/handover.dart). Asked only once the phone's own lock was passed
  /// (lib/ui/account/handover_screens.dart). Null where this device is signed in to nothing or keeps no words (a browser,
  /// [keepsWords]): the password opens them there ([revealWords]).
  Future<List<String>?> wordsForNewDevice() async => _install.words ? _keptWords() : null;

  /// The recovery words the built-in wallet's key is made from (lib/wallet/own_wallet.dart), each time it is loaded:
  /// null where this device is signed in to nothing or keeps no words (a browser), which then has no built-in wallet.
  Future<List<String>?> walletWords() async => _install.words ? _keptWords() : null;

  /// The recovery words and their address, for the person to confirm.
  AccountDraft draft() {
    final draft = rust.accountDraft();
    return AccountDraft(draft.words.split(' '), draft.address);
  }

  /// True where this device took on the words' identity and is to start again.
  Future<bool> create(AccountDraft draft, String password) async {
    final identity = profiles.fresh ? null : await port.identityExport();
    final key = await _stretch(password);
    final result = await _run(
      (core, work) => core.accountMake(work: work, device: _device, words: draft.words.join(' '), identity: identity, profile: _profile, key: key),
      identity: identity == null ? null : NetKeys.fromScalar(identity).id,
    );
    unknownHere = false;
    notifyListeners();
    Analytics.instance.capture(UsageEvent.accountCreated, {'password': store.choice('acct_pw_auto', '') != 'yes'});
    return result!.yes;
  }

  /// Makes the account [draft] names with no password typed: sealed with a long random one this device makes and
  /// keeps no copy of, only the key it makes, as [create] keeps any. Its person signs in elsewhere with the recovery
  /// words until they choose a
  /// password ([setPassword], Settings › Me › Set a password); this device shows the words it keeps without one
  /// ([wordsWithoutPassword]). Not in a browser, which keeps no words: there a password is what opens them.
  Future<bool> createWithoutPassword(AccountDraft draft) async {
    final password = rust.accountAutomaticPassword();
    final choice = rust.accountAutomaticChoice(false, signedIn)!;
    store.set(choice.name, choice.value);
    try {
      return await create(draft, password);
    } catch (_) {
      if (rust.accountAutomaticChoice(true, signedIn) case final write?) store.set(write.name, write.value);
      rethrow;
    }
  }

  /// Whether this device's account was made without a password its person chose ([createWithoutPassword]), and none
  /// has been set since.
  bool get noPasswordYet => _install.automatic;

  /// The recovery words this device keeps, where its account has no password of its person's yet ([noPasswordYet]);
  /// null otherwise, where they are opened with the password ([revealWords]).
  Future<List<String>?> wordsWithoutPassword() async => _install.unprotected ? _keptWords() : null;

  /// A first password for an account made without one ([noPasswordYet]): the backup made again from the words this
  /// device keeps and sealed both ways with [password], so the username and it sign in on another device.
  Future<void> setPassword(String password) async {
    await _upkeep(rust.AccountUpkeep.first, next: password);
  }

  /// A test can skip the wait before a listing is tried again.
  @visibleForTesting
  static Duration? addAgainAfter;

  // A page in a browser is none of the five: "web" (a device list from before this draws it as a computer).
  static String get _platform => rust.accountPlatform(PlatformInfo.operatingSystem, Sms.browser);

  Future<void> textCode(String username, String number) async {
    await relay.ask(_message(rust.entryText(username, number)));
  }

  /// The relay's questions and the proof it sees are made in the core.
  Future<AccountRestore> signInWithPassword(String username, String password, {String? number, String? code, bool approve = false, bool autoText = false}) async {
    final opened = await _run(
      (core, work) => core.accountPassword(
        work: work,
        device: _device,
        username: username,
        verification: (code: code, number: number, approve: approve, text: autoText),
      ),
      password: password,
    );
    return _opened(opened);
  }

  /// How long a sign-in waits for a device's answer (the relay's Accounts.askFor).
  static final askFor = Duration(milliseconds: rust.accountTimings().approval);

  rust.EntryWaiting _waiting = (asks: [], answered: []);

  List<SignInAsk> get asks {
    _waiting = rust.entryWaiting(was: _waiting, said: null, address: address, over: null, now: _now);
    return [for (final a in _waiting.asks) SignInAsk._from(a)];
  }

  bool? _answered(String request) {
    final next = rust.entryDecision(_waiting, request);
    _waiting = next.waiting;
    return next.answer;
  }

  final _goes = StreamController<String>.broadcast();
  StreamSubscription<Map<String, dynamic>>? _told;

  /// Listens to what the relay says unasked ([AccountTold]): a sign-in waiting, and the answer to one asked here.
  /// [start] does, and [answered]; a test that starts nothing calls it.
  @visibleForTesting
  void hearRelay() => _hearAsks();

  void _hearAsks() {
    final Object r = relay;
    if (_told != null || r is! AccountTold) return;
    _told = r.told.listen(heard);
  }

  /// Something the relay said unasked about a sign-in: `acct-ask` (one waits on this account, or one is over) and
  /// `acct-go` (the one this device asked was answered).
  @visibleForTesting
  void heard(Map<String, dynamic> m) {
    final event = rust.entryReceived(was: _waiting, said: jsonEncode(m), address: address, now: _now);
    _waiting = event.waiting;
    if (event.changed) notifyListeners();
    if (event.answered case final request?) _goes.add(request);
  }

  Future<void> answerAsk(SignInAsk ask, bool ok) async {
    final here = address;
    if (here == null) throw AccountError("This device isn't signed in to an account.");
    final identity = await port.identityExport();
    if (!_in(here)) throw AccountError('This device is not signed in.');
    final request = rust.entryApproval(ask: ask._wire, address: here, yes: ok, at: _now, identity: identity);
    if (request == null) throw AccountError("This device's identity could not be read.");
    var unanswered = false;
    try {
      await relay.ask(_message(request));
    } on AccountUnanswered {
      unanswered = true;
      rethrow;
    } finally {
      final next = rust.entryAnswerResult(was: _waiting, request: ask.req, unanswered: unanswered, now: _now);
      if (next != null) {
        _waiting = next;
        notifyListeners();
      }
    }
  }

  /// Whether the sign-in [req] this device asked ([AccountNeedsApproval]) was approved (true) or refused (false) by a
  /// device of the account; null where nobody answered [within].
  Future<bool?> answered(String req, {Duration? within}) async {
    _hearAsks();
    final had = _answered(req);
    if (had != null) return had;
    try {
      await _goes.stream.firstWhere((r) => r == req).timeout(within ?? askFor);
    } on TimeoutException {
      return null;
    }
    return _answered(req);
  }

  /// The account [words] make, opened with them: no password and no code, the words being the account itself. Where
  /// the relay has no backup for it ([AccountRestore.backedUp] false) the words still make the address and the Uplink
  /// identity of an account that began with them; a new password is then needed to keep a backup again.
  Future<AccountRestore> signInWithWords(List<String> words) async {
    try {
      return _opened(await _run((core, work) => core.accountWords(work: work, device: _device, words: words.join(' '))));
    } on _Unreadable {
      throw AccountError('The backup kept for these words could not be opened.');
    }
  }

  /// Local to the computer that just restored an account. A brand-new account
  /// has no data on another device to wait for.
  static const desktopSyncKey = 'desktop_initial_sync';

  /// Makes [restore] this install: its identity in place of this one's, its profile, friends and circles, this
  /// device listed under it, and the app started again ([restart]). [password] is needed where nothing was backed up.
  /// True where the app is starting again; false where it cannot by itself (an iPhone) and the person is to.
  Future<bool> finish(AccountRestore restore, {String? password}) async {
    final identity = NetKeys.fromScalar(NetCrypto.unhex(restore.backup.identity));
    final excluded = store.choice(Me.keptNotFor, '');
    Uint8List? was;
    try {
      was = await port.identityExport();
    } catch (_) {}
    final previous = rust.accountRestoreFrom(
      address: address,
      owner: store.choice(OwnThings.ofKey, ''),
      excluded: excluded,
      identity: was,
      key: restore.passwordKey != null,
      password: password != null,
      sealed: restore.sealed != null,
    );
    final moved = rust.accountRestoreMoved(from: previous.owner, was: previous.identity, next: identity.id, current: Moves.instance.current(previous.identity));
    final key = previous.stretch ? await _stretch(password!) : restore.passwordKey?.toJson();
    await _run(
      (core, work) => core.accountJoin(
        work: work,
        device: _device,
        copy: (backup: jsonEncode(restore.backup.toJson()), sealed: restore.sealed, key: key),
        was: was,
        previous: (paired: Sms.paired, friends: Buddies.instance.all.isNotEmpty, moved: moved),
      ),
      restore: restore,
    );
    unknownHere = false;
    notifyListeners();
    Analytics.instance.capture(UsageEvent.signedIn);
    return restart();
  }

  /// Whether making [restore] this install would change who it is: its identity is not the one here now. On a computer
  /// paired with a phone, whose identity is the phone's, that splits the two into different people to everyone who
  /// writes to them, so Settings asks first.
  Future<bool> wouldChangeIdentity(AccountRestore restore) async {
    Uint8List? current;
    try {
      current = await port.identityExport();
    } catch (_) {}
    return rust.accountIdentityChanges(current, restore.backup.identity);
  }

  /// The app's routes were stopped for an account change, and this platform could not restart itself. Only
  /// [RestartScreen] can be shown from here on.
  bool needsRestart = false;

  /// Whether this run has stopped for a restart: either the store was wiped ([ended]) or the routes were shut down for
  /// a sign-in or sign-out that must be finished by reopening the app ([needsRestart]).
  bool get stopped => ended || needsRestart;

  /// Starts the app again; false where it cannot by itself.
  Future<bool> restart() async {
    // What waits to go to PostHog goes first: the app starting again would drop it (a sign-in's own event with it).
    await Analytics.instance.flush();
    await profiles.stopAll();
    final again = await port.restart();
    if (!again) {
      needsRestart = true;
      notifyListeners();
    }
    return again;
  }

  // --- on a signed-in device -----------------------------------------------------------------------------------------

  /// The recovery words, for [password]: what is kept here is opened with it, so the words are shown only to someone
  /// who knows it.
  Future<List<String>> revealWords(String password) async {
    final opened = await _unlock(password);
    if (keepsWords) await port.secretKeep(_pwKey, opened.passwordKey!.toJson());
    return opened.backup.words;
  }

  Future<AccountKeys> keysWith(String password) async {
    final opened = await _unlock(password);
    return AccountKeys._(opened.backup.words, opened.passwordKey!);
  }

  Future<void> changePassword(String old, String next) async {
    await _upkeep(rust.AccountUpkeep.change, password: old, next: next);
  }

  Future<bool> refresh({bool force = false}) => _upkeep(rust.AccountUpkeep.refresh, force: force);

  Future<bool> refreshWith(String password) => _upkeep(rust.AccountUpkeep.withPassword, password: password);

  /// A failed list request is different from a successful, empty account.
  /// Review reports this distinction without exposing the relay response.
  AccountError? lastListError;

  /// Merge another device's friends and circles from the account's kept copy.
  Future<bool> takeIn({bool force = false}) => _upkeep(rust.AccountUpkeep.take, force: force);

  /// The core orders the effects. Only this stack frame holds the opened backup and keys.
  Future<bool> _upkeep(rust.AccountUpkeep task, {String? password, String? next, bool force = false}) async {
    final here = address, wall = DateTime.now().millisecondsSinceEpoch;
    var step = rust.accountBeginUpkeep(task, (
      address: here,
      browser: Sms.browser,
      accepts: profiles is AccountTakesIn,
      password: password != null,
      force: force,
      refreshed: store.choice('acct_refreshed', ''),
      taken: store.choice('acct_taken', ''),
      now: _now,
      wall: wall,
    ));
    List<String>? words;
    PasswordKey? key;
    AccountKeys? keys;
    AccountBackup? backup;
    late String reply;
    var ok = true;
    while (true) {
      switch (step) {
        case rust.UpkeepStep.readWords:
          words = await _keptWords();
        case rust.UpkeepStep.readKey:
          key = PasswordKey.fromJson(await port.secretRead(_pwKey));
        case rust.UpkeepStep.recheck:
          ok = rust.accountUnchangedWords(words!.join(' '), (await _keptWords())?.join(' '));
        case rust.UpkeepStep.unlock:
          backup = (await _unlock(password!)).backup;
        case rust.UpkeepStep.openKeys:
          keys = await keysWith(password!);
          words = keys._words;
          key = keys._pk;
        case rust.UpkeepStep.verify:
          ok = rust.accountPartOf(here!, words!.join(' '));
        case rust.UpkeepStep.identity:
          final identity = await port.identityExport();
          backup = AccountBackup(words: words!, identity: NetCrypto.hex(identity), mode: mode);
        case rust.UpkeepStep.fill:
          backup = profiles.fill(backup!);
        case rust.UpkeepStep.stretch:
          key = PasswordKey.fromJson(await _stretch(next!))!;
        case rust.UpkeepStep.password:
          ok = await _renew(backup!, key!, here!, password: true);
        case rust.UpkeepStep.renew:
          ok = await _renew(backup!, key!, here!);
        case rust.UpkeepStep.seed:
          lastListError = null;
          try {
            reply = jsonEncode(await _roster(rust.RosterRequest.seed));
          } on AccountError catch (error) {
            if (address == here) lastListError = error;
            rethrow;
          }
        case rust.UpkeepStep.openCopy:
          final text = await rust.accountRelayCopy(words: words!.join(' '), address: here!, reply: reply);
          backup = text == null ? null : AccountBackup.fromJson(jsonDecode(text));
          ok = backup != null;
        case rust.UpkeepStep.merge:
          final write = rust.accountCopyStamp(wall);
          store.set(write.name, write.value);
          await (profiles as AccountTakesIn).takeIn(backup!);
        case rust.UpkeepStep.list:
          await _roster(rust.RosterRequest.add, keys: keys);
          unknownHere = false;
          removedHere = false;
        case rust.UpkeepStep.notify:
          notifyListeners();
        case rust.UpkeepStep.skip:
          return false;
        case rust.UpkeepStep.done:
          return true;
        case rust.UpkeepStep.signedOut:
          throw AccountError('This device is not signed in.');
        case rust.UpkeepStep.hasPassword:
          throw AccountError('Change your password from its own page, after the one now.');
        case rust.UpkeepStep.askPassword:
          throw AccountError('Type your password first.');
        case rust.UpkeepStep.unreadable:
          throw AccountError("This device's copy of the account can't be read. Sign in again.");
        case rust.UpkeepStep.showWords:
          throw AccountError('Show your recovery words once (above, after your password), then try this again.');
        case rust.UpkeepStep.wrongAccount:
          throw AccountError("That backup is not this account's.");
        case rust.UpkeepStep.cannotList:
          throw AccountError('Your account could not be put on this relay just now. Try again in a while.');
      }
      step = rust.accountUpkeepStep(
        task: task,
        after: step,
        status: (active: _in(here!), automatic: noPasswordYet, words: words != null, key: key != null, ok: ok),
      );
    }
  }

  /// While the app runs: the account's kept copy read again every half hour ([takeIn]), and sealed again soon after
  /// this device's own friends or circles change ([refresh]), so another device's reading finds them. It was sealed at
  /// most once a day, as the app started.
  Timer? _keeping;
  void _keepInStep() {
    _keeping ??= Timer.periodic(Duration(milliseconds: rust.accountTimings().keeping), (_) => unawaited(inStep()));
  }

  /// One turn of keeping in step: read, and seal again where what this device has differs from what it last sealed.
  Future<void> inStep() async {
    try {
      await _sync(rust.accountSync(standing: null, active: signedIn, unknown: unknownHere));
    } catch (_) {}
  }

  Future<void> _sync(List<rust.AccountSync> actions) async {
    for (final action in actions) {
      switch (action) {
        case rust.AccountSync.unknown:
        case rust.AccountSync.known:
          unknownHere = action == rust.AccountSync.unknown;
          notifyListeners();
        case rust.AccountSync.take:
          await takeIn();
        case rust.AccountSync.refresh:
          await refresh();
        case rust.AccountSync.ifChanged:
          if (rust.accountChanged(_profile, store.choice('acct_sealed_for', ''))) await refresh(force: true);
        case rust.AccountSync.periodic:
          _keepInStep();
      }
    }
  }

  /// Whether the device numbered [device] is on this account's list now and is [hub] on the hub, the name the hub
  /// vouched for on a packet the account sent its own name (GMFB-53: a history goes only to the listed device that asked
  /// for it); with its name on the list. The relay's `acct-hello` with both numbers, which needs no key. Null where it
  /// isn't, or the relay can't say (one from before keeps no hub names: nothing is vouched for there).
  Future<String?> vouches(String device, String hub) async {
    final a = address;
    return a == null ? null : vouchesFor(a, device, hub);
  }

  /// [vouches] for the account at [account], whichever account this install is signed in to, if any: a computer paired
  /// with a phone asks so of its phone's account, which it is not signed in to itself (lib/friends/own_devices.dart).
  /// The relay answers anyone who knows the address and both numbers, and says nothing else of the account.
  Future<String?> vouchesFor(String account, String device, String hub) async {
    if (!rust.accountVouchable(account, hub)) return null;
    try {
      final m = await relay.ask(_message(rust.rosterHello(address: account, number: device, hub: hub))).timeout(Duration(milliseconds: rust.accountTimings().connect));
      return rust.rosterVouched(jsonEncode(m));
    } catch (_) {
      return null;
    }
  }

  Future<List<AccountDevice>> devices({AccountKeys? keys}) async => _listed(await _roster(rust.RosterRequest.list, keys: keys));

  Future<void> wasntMe() async {
    await _roster(rust.RosterRequest.wasNotMe);
  }

  Future<List<AccountDevice>> removeDevice(String d, {AccountKeys? keys}) async => _listed(await _roster(rust.RosterRequest.remove, number: d, keys: keys));

  List<AccountDevice> _listed(Map<String, dynamic> response) => [
    for (final d in rust.rosterList(jsonEncode(response), device))
      AccountDevice(id: d.id, name: d.name, platform: d.platform, since: d.since, seen: d.seen, hub: d.hub, here: d.here),
  ];

  /// Where the relay doesn't hold the account at all ([unknownHere]: another relay than the account's, or one that lost
  /// what it kept): the account put on it from this device, as [refresh] puts it each day (with what is kept there, where
  /// anything is), and this device listed under it. Not a sign-in, which puts the backup's friends and circles in place
  /// of this device's and loses whatever came since the backup was last sealed (third review). [password] where this
  /// install keeps no words (a browser). Throws [AccountError] where it can't.
  Future<void> listHereAgain({String? password}) async {
    await _upkeep(rust.AccountUpkeep.relist, password: password);
  }

  /// A sign-in cut short by the app starting again (2026-11-19: on a computer the account's own choices were still being
  /// written as the app closed, so it came back signed out, with the account's words in its vault and the relay listing
  /// it): finished now, where the relay still lists this device under the words' account and the identity here is that
  /// account's. True where it was; anything else is left as it is, for the person to sign in again.
  Future<bool> resume() async {
    try {
      final words = await _keptWords();
      final attempt = rust.accountResumeAttempt(
        words: words != null, address: store.choice('acct_address', ''), last: store.choice('acct_resumed', ''), now: DateTime.now().millisecondsSinceEpoch,
      );
      if (attempt == null) return false;
      store.set(attempt.name, attempt.value);
      final r = relay;
      final connected = r is! HubAccountRelay || await r.hubMade();
      if (!rust.accountReadyToResume(connected, signedIn)) return false;
      final identity = await port.identityExport();
      final done = await _run((core, work) => core.accountResume(work: work, words: words!.join(' '), device: device, identity: identity, by: relay.hubId), resuming: true);
      if (done == null) return false;
      unknownHere = false;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Whether the relay still has this device under the account; where it does not, this device forgets the account.
  Future<void> check() async {
    if (address == null) return;
    // Asked as the app starts, before the hub it goes through is made (Net.start reads the identity first): it used to
    // fail there every time, unsaid, so the backup was never sealed again and a device taken off was never told.
    final r = relay;
    final connected = r is! HubAccountRelay || await r.hubMade();
    if (!rust.accountReadyToCheck(connected: connected, checking: _checking, signedIn: signedIn)) return;
    _checking = true;
    try {
      // Signed in before devices kept when they joined: from now (a removal signed before it is an old one).
      if (rust.accountJoinTime(store.choice('acct_joined', ''), DateTime.now().millisecondsSinceEpoch) case final at?) store.set('acct_joined', at);
      // The address and the number as they are now, read together: they change together ([Recovery._switch]).
      final address = this.address;
      if (address == null) return;
      var number = device;
      final hub = HubCarrier.device;
      var ask = rust.rosterHello(address: address, number: number, hub: hub);
      var first = true;
      while (_in(address)) {
        final answer = await relay.ask(_message(ask));
        if (!_in(address)) return;
        String? recovery;
        if (rust.accountCheckBefore(first, jsonEncode(answer))) {
          try {
            recovery = await port.secretRead(Recovery.secretName);
          } catch (_) {}
        }
        if (!_in(address)) return;
        final result = rust.rosterCheck(
          said: jsonEncode(answer),
          here: (
            address: address,
            number: number,
            hub: hub,
            joined: joinedAt,
            browser: Sms.browser,
            standalone: Sms.standalone,
          ),
          recovery: recovery,
        );
        switch (result.state) {
          case rust.RosterState.askAgain:
            number = result.number;
            ask = result.value;
            first = false;
            continue;
          case rust.RosterState.moved:
            await Moves.instance.take(jsonDecode(result.value));
            return;
          case rust.RosterState.removed:
            removedHere = true;
            await _exit(rust.AccountExit.removed);
            return;
          case rust.RosterState.off:
            removedHere = true;
            await _forgetHere();
            return;
          case rust.RosterState.listAgain:
            try {
              await _roster(rust.RosterRequest.add, number: result.value);
            } catch (_) {}
          case rust.RosterState.unknown:
          case rust.RosterState.listed:
            break;
        }
        await _sync(rust.accountSync(standing: result.state, active: _in(address), unknown: unknownHere));
        return;
      }
    } catch (_) {
    } finally {
      _checking = false;
    }
  }

  bool _checking = false;

  Future<void> _clearSecret(String key, [Future<void>? leave]) async {
    try {
      if (leave != null) await leave;
      if ((await port.secretRead(key) ?? '').isNotEmpty) await port.secretKeep(key, '');
    } catch (_) {}
  }

  Future<void> _forgetHere() async {
    _left++;
    if (identical(this, _instance)) await AppCore.leaveAccount();
    _waiting = (asks: [], answered: []);
    final owner = address ?? '';
    final plan = rust.accountCleanup(address: owner, current: identical(this, _instance), drive: profiles is AccountLeavesDrive);
    late final Future<void> friends, drive, github, work, images;
    for (final step in plan) {
      try {
        switch (step.act) {
          case rust.AccountClear.friends:
            friends = Buddies.forget();
          case rust.AccountClear.mine:
            Net.instance.forgetMine();
          case rust.AccountClear.curl:
            Me.instance.forgetCurlKey();
          case rust.AccountClear.leaveDrive:
            drive = (profiles as AccountLeavesDrive).leaveDrive().catchError((_) {});
          case rust.AccountClear.put:
            store.set(step.name, step.value);
          case rust.AccountClear.leaveGithub:
            github = GitHub.leave(owner);
          case rust.AccountClear.leaveWork:
            work = Work.leave(owner);
          case rust.AccountClear.leaveImages:
            images = McpImageSession.leave(owner);
          case rust.AccountClear.exclude:
            store.set(step.name, NetKeys.fromScalar(await port.identityExport()).id);
          case rust.AccountClear.clearChoice:
            if (store.choice(step.name, '').isNotEmpty) store.set(step.name, '');
          case rust.AccountClear.clearSecret:
            await port.secretKeep(step.name, '');
          case rust.AccountClear.imagesKey:
            await _clearSecret(McpImageSession.vaultKey(owner), images);
          case rust.AccountClear.githubKey:
            await _clearSecret(GitHub.vaultKey(owner), github);
          case rust.AccountClear.workKey:
            await _clearSecret(Work.vaultKey(owner), work);
          case rust.AccountClear.clearIfKept:
            await _clearSecret(step.name);
          case rust.AccountClear.waitDrive:
            await drive;
          case rust.AccountClear.prekeys:
            await Net.instance.board?.forget();
          case rust.AccountClear.circleKeys:
            await Circles.instance.keys.wipe();
          case rust.AccountClear.direct:
            await Net.instance.p2p?.wipe();
          case rust.AccountClear.relayHost:
            await Net.instance.relayHost?.signedOut();
          case rust.AccountClear.ledger:
            await Net.instance.ledger?.wipe();
          case rust.AccountClear.ledgerFiles:
            final files = Net.ledgerStore();
            if (files != null) await Ledger.forget(files);
          case rust.AccountClear.routes:
            await Net.instance.forgetRoutesUsed();
          case rust.AccountClear.waitFriends:
            await friends;
          case rust.AccountClear.legacyLedger:
            for (final name in Ledger.keptIn(store.choice(step.name, ''))) {
              if (store.choice(name, '').isNotEmpty) store.set(name, '');
            }
        }
      } catch (_) {
        if (!step.optional) rethrow;
      }
    }
    notifyListeners();
  }

  /// Signs this device out, keeping its messages and choices unless the core requests a full wipe.
  Future<bool> signOut({bool everything = false}) => _onTheWayOut(() async => (await _exit(rust.AccountExit.signOut, everything: everything))!);

  /// Returns null if the request failed. The relay must confirm deletion before this device forgets anything.
  Future<bool?> deleteAccount() => _onTheWayOut(() => _exit(rust.AccountExit.delete));

  /// The store was wiped, but the app could not restart. Only RestartScreen can be shown now.
  bool ended = false;

  Future<bool?> _exit(rust.AccountExit reason, {bool everything = false}) async {
    final plan = rust.accountExit(
      reason: reason,
      standalone: Sms.standalone,
      browser: Sms.browser,
      everything: everything,
      signedIn: signedIn,
      named: Me.instance.username != null,
    );
    for (final step in plan.actions) {
      switch (step) {
        case rust.ExitAction.leaveList:
          if (identical(this, _instance)) await AppCore.leaveAccount();
          try {
            final leave = _roster(rust.RosterRequest.leave);
            await (plan.wait == null ? leave : leave.timeout(Duration(milliseconds: plan.wait!)));
          } catch (_) {}
        case rust.ExitAction.requireWords:
          if (await _keptWords() == null) return null;
        case rust.ExitAction.releaseName:
          try {
            await Me.instance.releaseUsername();
          } catch (_) {
            return null;
          }
        case rust.ExitAction.deleteAccount:
          try {
            final reply = await _roster(rust.RosterRequest.delete);
            if (!rust.accountDeleted(jsonEncode(reply))) return null;
          } catch (_) {
            return null;
          }
        case rust.ExitAction.stopAll:
          if (identical(this, _instance)) await AppCore.leaveAccount();
          await profiles.stopAll();
        case rust.ExitAction.forgetAccount:
          await _forgetHere();
        case rust.ExitAction.renewIdentity:
          // A computer paired with a phone takes its identity again on restart.
          if (rust.accountRefreshIdentity(await port.identityForget()) case final key?) {
            final fresh = NetKeys.fromScalar(key);
            await port.identityImport(fresh.scalar, fresh.public);
          }
        case rust.ExitAction.forgetProfile:
          await profiles.forget();
        case rust.ExitAction.clearKeys:
          // With the routes stopped, clear the device's prekeys and circle keys by name.
          for (final name in rust.accountExitKeys()) {
            await _clearSecret(name);
          }
        case rust.ExitAction.wipeProfile:
          await profiles.wipe();
        case rust.ExitAction.wipeStore:
          await port.wipeHere(plan.note!);
        case rust.ExitAction.restart:
          final again = await restart();
          if (rust.accountEnded(again, plan.note)) {
            ended = true;
            notifyListeners();
          }
          return again;
      }
    }
    return null;
  }
}

/// The account opened with its password ([Account.keysWith]), held by a screen while it lists or removes devices or
/// brings the backup up to date, where the install keeps no words (a browser). Nothing outside this file reads what is
/// in it, and it is never kept.
class AccountKeys {
  AccountKeys._(this._words, this._pk);
  final List<String> _words;
  final PasswordKey _pk;
}

/// An account not yet made: its recovery words and the address they make ([Account.draft]).
class AccountDraft {
  const AccountDraft(this.words, this.address);
  final List<String> words;
  final String address;
}

/// An account opened on a new device, not yet made its own ([Account.finish]).
class AccountRestore {
  const AccountRestore(this.address, this.backup, this.sealed, {this.backedUp = true, this.passwordKey});
  final String address;
  final AccountBackup backup;

  /// The password's copy, to keep on this device; null where the relay had none.
  final String? sealed;

  /// Whether the relay held a backup for it. False for words with none kept: [Account.finish] then needs a password.
  final bool backedUp;

  /// The key the password made, where it was typed: kept with the words, so the backup can be sealed again.
  final PasswordKey? passwordKey;
}

/// A device signed in to the account, as the relay lists it.
class AccountDevice {
  const AccountDevice({required this.id, required this.name, required this.platform, required this.since, required this.seen, this.here = false, this.hub = ''});
  final String id;

  /// Its name on the hub (HubCarrier.device), as it said when it was listed; empty for one listed by a build from before
  /// GMFB-53, or before its routes had started. What the account's other devices know it by in forward secrecy
  /// (lib/account/strangers.dart).
  final String hub;
  final String name;
  final String platform;

  /// When it was added and when it was last seen, as the relay wrote them.
  final String since;
  final String seen;

  /// This device.
  final bool here;
}

/// Why something about the account did not work, in words a person can be shown.
class AccountError implements Exception {
  AccountError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Said to the relay and nothing came back in time: lost on the way there or back, on a connection that is made again
/// for whatever is asked next ([HubAccountRelay]).
class AccountUnanswered extends AccountError {
  AccountUnanswered() : super('The relay server did not answer.');
}

/// Nobody on the relay asked has that username. An account is kept on the relay it was made on, so on a relay of one's
/// own this may only mean the account is on another: the sign-in screen says which relay was asked (GMFB-25).
class AccountNotFound extends AccountError {
  AccountNotFound() : super('No account has that username.');
}

/// The account has a verified number, and a code texted to it is wanted before its backup is handed over.
class AccountNeedsCode extends AccountError {
  AccountNeedsCode({this.approves = false, this.automatic = false}) : super('A code texted to the account\'s number is needed.');

  /// The relay can send and verify the code without this app knowing the number.
  final bool automatic;

  /// Whether a device already signed in can approve this sign-in in the code's place (docs/security/device-approval.md).
  final bool approves;
}

/// The password was taken and the account's sealed backup is held back until a device already signed in approves this
/// one (docs/security/device-approval.md). [req] names the request ([Account.answered]); [code] is shown here and on the
/// approving device, to tell this request from any other; [online] is how many of the account's devices were
/// connected and told, where the relay says (it does not for an account with a verified number).
class AccountNeedsApproval extends AccountError {
  AccountNeedsApproval(this.req, this.code, {this.online}) : super('Approve this sign-in on a device already signed in to your account.');
  final String req;
  final String code;
  final int? online;
}

/// The password was taken, and nobody is signed in to the account to approve this device: the password alone signs in
/// here from [until] (three days, the relay's Accounts.laterFor), unless a device of the account refuses before then.
/// The recovery words sign in at once.
class AccountMustWait extends AccountError {
  AccountMustWait(this.until) : super('No device is signed in to this account to approve this one.');
  final DateTime until;
}

/// A sign-in to this account waiting for one of its devices to answer ([Account.asks]).
class SignInAsk {
  const SignInAsk({required this.req, required this.by, required this.name, required this.platform, required this.at, this.until});

  /// Where the account lists no device to approve it: when its password lets it in, unless a device refuses first
  /// (the relay's Accounts.laterFor). Null for one that waits for an answer and is gone without.
  final DateTime? until;

  /// The request's name, and the hub's name for the asking connection: the answer is signed over both.
  final String req;
  final String by;

  /// The asking device as it described itself. Nothing vouches for either: someone who is not the person can say
  /// anything here.
  final String name;
  final String platform;
  final DateTime at;

  /// Six digits both screens show (the relay's Accounts.checkCode), so the person can tell this request from another
  /// made at the same moment by someone else who knows the password.
  String get code => codeOf(req, by);

  static String codeOf(String req, String by) => rust.entryCode(req, by);

  factory SignInAsk._from(rust.EntryAsk a) => SignInAsk(
    req: a.request,
    by: a.by,
    name: a.name,
    platform: a.platform,
    at: DateTime.fromMillisecondsSinceEpoch(a.at),
    until: a.until == null ? null : DateTime.fromMillisecondsSinceEpoch(a.until!),
  );
  rust.EntryAsk get _wire => (request: req, by: by, name: name, platform: platform, at: at.millisecondsSinceEpoch, until: until?.millisecondsSinceEpoch);
}

// --- what the account is spoken through --------------------------------------------------------------------------------

/// The relay's accounts (services/relay/lib/accounts.dart): [ask] says something and gives back its answer, or throws
/// [AccountError] with the relay's words.
abstract class AccountRelay {
  Future<Map<String, dynamic>> ask(Map<String, Object?> what);

  /// The hub's name for this connection: written into what is signed, so it can't be said again from another.
  String get hubId;
}

/// A relay that says things unasked: a sign-in to the account waiting for a device's answer (`acct-ask`), and the
/// answer to one this device asked (`acct-go`).
abstract class AccountTold {
  Stream<Map<String, dynamic>> get told;
}

/// Through the app's hub connection, as Settings › Me speaks to handles (lib/me/me.dart).
class HubAccountRelay implements AccountRelay, AccountTold {
  HubAccountRelay({HubCarrier? Function()? hub}) : _hub = hub ?? (() => Net.instance.hub), _ofNet = hub == null;
  final HubCarrier? Function() _hub;

  // Whether the hub is the app's own (Net's), which is made a moment after the app starts and again where the relay
  // changes: followed as Net says it changed.
  final bool _ofNet;
  final _told = StreamController<Map<String, dynamic>>.broadcast();
  HubCarrier? _heardOn;
  StreamSubscription<Map<String, dynamic>>? _heardSub;
  bool _following = false;

  @override
  Stream<Map<String, dynamic>> get told {
    if (!_following) {
      _following = true;
      if (_ofNet) Net.instance.addListener(_follow);
    }
    _follow();
    return _told.stream;
  }

  /// Listens to the hub there is now, where it is another than the one listened to.
  void _follow() {
    if (!_following) return;
    final hub = _hub();
    if (identical(hub, _heardOn)) return;
    _heardSub?.cancel();
    _heardOn = hub;
    _heardSub = hub?.handles.where((m) => rust.accountUnasked(m['dir']?.toString())).listen(_told.add);
  }

  @override
  String get hubId => _hub()?.signer.id ?? Net.instance.id ?? '';

  /// Waits for the app's hub to be made (Net.start makes it once the identity is read, a moment after the app starts);
  /// false where it is not within [within].
  Future<bool> hubMade({Duration? within}) async {
    final limit = within?.inMilliseconds ?? rust.accountTimings().hub;
    for (var elapsed = 0; _hub() == null;) {
      final step = rust.accountWaitHub(elapsed, limit);
      if (step == null) return false;
      await Future<void>.delayed(Duration(milliseconds: step));
      elapsed += step;
    }
    return true;
  }

  /// How long the connection has to say it is there before an asking ([HubCarrier.alive]).
  @visibleForTesting
  static Duration aliveWait = Duration(milliseconds: rust.accountTimings().alive);

  /// Waits, up to ten seconds, for [hub] to be connected.
  static Future<void> _up(HubCarrier hub) async {
    if (hub.state.value == CarrierState.up) return;
    final up = Completer<void>();
    void changed() {
      if (hub.state.value == CarrierState.up && !up.isCompleted) up.complete();
    }

    hub.state.addListener(changed);
    try {
      await up.future.timeout(Duration(milliseconds: rust.accountTimings().connect));
    } on TimeoutException {
      throw AccountError('The relay server can\'t be reached right now.');
    } finally {
      hub.state.removeListener(changed);
    }
  }

  /// What is being asked now, by its `dir`: the next of the same `dir` waits for it ([ask]).
  final Map<Object?, Future<void>> _turn = {};

  /// Says [what] to the relay once the hub is up (waited for, up to ten seconds) and gives the first answer with the
  /// same `dir`. An `err` about it is thrown as an [AccountError]. One thing of a `dir` is asked at a time: an answer
  /// says its `dir` and nothing of which asking it is for, and two devices asked about at once (`acct-hello`, as two of
  /// an account's devices ask for what they missed) were each given whichever answer came first.
  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what, {Duration? wait}) {
    final dir = what['dir'];
    final before = _turn[dir] ?? Future<void>.value();
    final done = Completer<void>();
    _turn[dir] = done.future;
    return before.then((_) => _ask(what, wait: wait ?? Duration(milliseconds: rust.accountTimings().answer))).whenComplete(() {
      done.complete();
      if (identical(_turn[dir], done.future)) _turn.remove(dir);
    });
  }

  Future<Map<String, dynamic>> _ask(Map<String, Object?> what, {required Duration wait}) async {
    final dir = what['dir']?.toString();
    HubCarrier? hub;
    StreamIterator<Map<String, dynamic>>? replies;
    Future<bool>? pending;
    var step = rust.accountChannel(null, true);
    try {
      while (true) {
        var ok = true;
        switch (step) {
          case rust.AccountChannel.want:
            unawaited(Net.instance.want('account', true));
            hub = _hub();
            ok = hub != null;
          case rust.AccountChannel.follow:
            _follow();
          case rust.AccountChannel.waitUp:
          case rust.AccountChannel.waitAgain:
            await _up(hub!);
          case rust.AccountChannel.probe:
            ok = await hub!.alive(within: aliveWait);
          case rust.AccountChannel.redial:
            await hub!.redial();
          case rust.AccountChannel.send:
            // Subscribe before the send, even on an in-memory connection that answers immediately.
            final connection = hub!;
            replies = StreamIterator(connection.handles.where((m) => rust.accountReply(dir: dir, reply: m['dir']?.toString(), about: m['about']?.toString())));
            pending = replies.moveNext();
            ok = connection.sayHandles(what);
          case rust.AccountChannel.receive:
            final received = await pending!.timeout(wait, onTimeout: () => ok = false);
            if (ok && !received) throw StateError('No element');
          case rust.AccountChannel.reset:
            unawaited(hub!.redial());
          case rust.AccountChannel.unavailable:
            throw AccountError("The relay server can't be reached right now.");
          case rust.AccountChannel.unanswered:
            throw AccountUnanswered();
          case rust.AccountChannel.answer:
            final m = replies!.current;
            if (rust.accountReplyError(m['dir']?.toString(), m['err']?.toString()) case final error?) throw AccountError(error);
            return m;
        }
        step = rust.accountChannel(step, ok);
      }
    } finally {
      pending?.ignore();
      await replies?.cancel();
    }
  }
}

/// What the account asks of the install: its key, keeping a secret, starting again.
abstract class AccountPort {
  /// This install's identity: its private key read out, and another put in its place.
  Future<Uint8List> identityExport();
  Future<void> identityImport(List<int> scalar, List<int> public);

  /// The install's secure storage, by name; '' is kept in place of a secret to forget it.
  Future<void> secretKeep(String name, String value);
  Future<String?> secretRead(String name);

  /// Starts the app again; false where it can't by itself.
  Future<bool> restart();

  /// Lets go of this install's identity where it has one to go back to (a computer paired with a phone takes the
  /// phone's on again); false where it has none, and signing out makes a new one.
  Future<bool> identityForget();

  /// Everything a device of its own keeps deleted (lib/standalone: its conversations and choices, who it is, every
  /// secret), with [note] kept for the welcome to say as it starts again. Asked only where [Sms.standalone].
  Future<void> wipeHere(String note);
}

/// The install as the app reaches it: its native side, through [Sms].
class SmsAccountPort implements AccountPort {
  /// A paired computer that has not taken on an identity of its own asks everything of the phone: an account's calls
  /// would change the phone's identity and vault from the computer, so none is made from there.
  static Future<T> _own<T>(Future<T> Function() call) async {
    if (Sms.followsPhone) throw AccountError('This computer hasn\'t become the same you as your phone yet.');
    return call();
  }

  @override
  Future<Uint8List> identityExport() => _own(() => Sms.instance.identityExport());
  @override
  Future<void> identityImport(List<int> scalar, List<int> public) => _own(() => Sms.instance.identityImport(scalar, public));
  @override
  Future<void> secretKeep(String name, String value) => _own(() => Sms.instance.secretKeep(name, value));
  @override
  Future<String?> secretRead(String name) => _own(() => Sms.instance.secretRead(name));
  @override
  Future<bool> restart() => _own(() => Sms.instance.restartApp());
  @override
  Future<bool> identityForget() => Sms.instance.identityForget();
  @override
  Future<void> wipeHere(String note) => Sms.instance.wipeHere(note);
}

/// What an account carries besides its identity: the profile, friends by username, circles, the key Uplink's own kept
/// lists are sealed with.
abstract class AccountProfiles {
  /// Nothing here yet that anyone knows this install's key by: no username, friends or circles.
  bool get fresh;

  /// What this device is called in the account's list.
  String get deviceName;

  /// [backup] with this install's profile, friends and circles as they are now.
  AccountBackup fill(AccountBackup backup);

  /// [backup]'s profile, friends and circles put in place here.
  Future<void> apply(AccountBackup backup);

  /// This install's profile, friends and circles forgotten (signing out).
  Future<void> forget();

  /// Everything that speaks as this install stopped, before it starts again as another.
  Future<void> stopAll();

  /// What this install keeps of the account besides its store deleted, as everything of it is ([Account.signOut] with
  /// everything, or removed): a computer's or an iPhone's Files spaces' files.
  Future<void> wipe();
}

/// A profile that can take in what the account's kept copy has and this device does not ([Account.takeIn]): the
/// app's own. Apart from [AccountProfiles], so a stand-in for that need not have it.
abstract class AccountTakesIn {
  Future<void> takeIn(AccountBackup kept);
}

/// The app's own: the profile in Settings › Me, the friends list and the circles.
/// A profile that lets go of the account's drive as this device leaves the account ([Account._forgetHere]): the app's
/// own. Apart from [AccountProfiles], so a stand-in for that need not have it.
abstract class AccountLeavesDrive {
  Future<void> leaveDrive();
}

class AppAccountProfiles implements AccountProfiles, AccountTakesIn, AccountLeavesDrive {
  /// The app's own, but for a test's [home] (in place of [appFolder]), [files] and [networks]: a test must never delete
  /// what the computer running it keeps.
  AppAccountProfiles({String? home, FilesStore? files, List<InboxNetwork>? networks}) : _home = home, _files = files, _networks = networks;

  /// The folder this copy of the app keeps everything in, as it started: an iPhone's Application Support folder
  /// (lib/main.dart), a computer's store folder, GHOST_DESK_DIR's where that is set (lib/desktop/main.dart). What
  /// [wipe] deletes folders under; where it was never said (an Android phone, a browser, a test), none. Not
  /// DeskStore.defaultDir(): a copy of the app started with another folder (a developer's beside the installed one; on
  /// Windows the two share %APPDATA%) deleted the installed one's sessions (third review).
  static String? appFolder;

  /// Where [wipe] deletes folders: [home] for a test, else [appFolder].
  String? get wipeFolder => _home ?? appFolder;
  final String? _home;
  final FilesStore? _files;
  final List<InboxNetwork>? _networks;

  MeStore? get _store => Account.instance.store is _NoStore ? null : Account.instance.store;

  @override
  // A computer paired with a phone is never fresh: its identity is the phone's, and an account made there keeps it
  // (bound), so the two stay one person rather than the computer taking the words' identity alone.
  bool get fresh => rust.accountProfileFresh(
    paired: Sms.paired,
    username: Me.instance.username,
    friends: Buddies.instance.all.isNotEmpty,
    circles: Circles.instance.all.isNotEmpty,
    links: Me.instance.links.isNotEmpty,
  );

  @override
  String get deviceName =>
      rust.accountDeviceName(browser: Sms.browser ? Sms.browserName : null, host: Sms.browser ? '' : PlatformInfo.localHostname, platform: PlatformInfo.operatingSystem);

  @override
  AccountBackup fill(AccountBackup backup) => backup.copyWith(
    username: Me.instance.username ?? '',
    displayName: Me.instance.displayName,
    bio: Me.instance.bio,
    keptKey: _store?.choice('kept_key', '') ?? '',
    friends: [for (final b in Buddies.instance.friends) b.toJson()],
    circles: [for (final c in Circles.instance.all) c.toJson()],
  );

  @override
  Future<void> apply(AccountBackup b) => _effects(rust.AccountProfileTask.apply, store: _store, backup: b);

  @override
  Future<void> takeIn(AccountBackup kept) => _effects(rust.AccountProfileTask.take, store: _store, backup: kept);

  /// What this install keeps of its circles, by seed and as each reads when empty.
  static const circleLeftovers = {...Circles.emptyTexts, 'voice_read': '{}'};

  @override
  Future<void> forget() => _effects(rust.AccountProfileTask.forget, store: _store);

  @override
  Future<void> stopAll() async {
    var push = false;
    try {
      push = Net.instance.push != null;
    } catch (_) {}
    await _effects(rust.AccountProfileTask.stop, push: push);
  }

  static final otherNetworkFolders = rust.accountNetworkFolders();

  @override
  Future<void> leaveDrive() => _effects(rust.AccountProfileTask.leave);

  @override
  Future<void> wipe() => _effects(rust.AccountProfileTask.wipe);

  Future<void> _effects(rust.AccountProfileTask task, {MeStore? store, AccountBackup? backup, bool push = false}) async {
    final host = (store: store != null, browser: Sms.browser, push: push, custom: _files != null);
    late rust.ProfileWrites writes;
    late int friends;
    late final networks = _networks ?? Inbox.instance.networks;
    for (final effect in rust.accountProfileEffects(task, host)) {
      switch (effect) {
        case rust.ProfileEffect.prepare:
          final b = backup!;
          writes = rust.accountProfileApply(
            username: b.username, display: b.displayName, bio: b.bio, key: b.keptKey, circles: jsonEncode(b.circles), friends: jsonEncode(b.friends),
          );
        case rust.ProfileEffect.stopCircles:
          await Circles.instance.stop();
        case rust.ProfileEffect.removal:
          writes = rust.accountProfileForget(
            standalone: Sms.standalone,
            empty: [for (final e in circleLeftovers.entries) (name: e.key, value: e.value)],
            kept: [for (final key in circleLeftovers.keys) (name: key, value: store!.choice(key, ''))],
          );
        case rust.ProfileEffect.first:
          _write(store!, writes.first);
        case rust.ProfileEffect.last:
          _write(store!, writes.after);
        case rust.ProfileEffect.forgetFriends:
          await Friends.ifStarted?.forget();
        case rust.ProfileEffect.saveFriends:
          await Sms.instance.buddiesKeep(writes.friends);
        case rust.ProfileEffect.joinFriends:
          friends = await Buddies.instance.join(jsonEncode(backup!.friends));
        case rust.ProfileEffect.joinCircles:
          await Circles.instance.fromAccount(backup!.circles);
        case rust.ProfileEffect.catchUp:
          if (rust.accountCatchUp(friends)) Friends.instance.catchUpAgain();
        case rust.ProfileEffect.releasePush:
          try {
            Net.instance.setPush(null);
            await Future<void>.delayed(Duration(milliseconds: rust.accountTimings().releasePush));
          } catch (_) {}
        case rust.ProfileEffect.shutdown:
          try {
            await Net.instance.shutdown();
          } catch (_) {}
        case rust.ProfileEffect.finishCircles:
          await Circles.instance.stop(late: false);
        case rust.ProfileEffect.stopSync:
          try {
            if (FolderSync.here) FolderSync.instance.driveGone();
          } catch (_) {}
        case rust.ProfileEffect.leaveDrives:
          await (_files ?? FilesStore.instance).leaveDrives();
        case rust.ProfileEffect.wipeFiles:
          try {
            await (_files ?? FilesStore.instance).wipe();
          } catch (_) {}
        case rust.ProfileEffect.leaveNetworks:
          await Future.wait(networks.map(_leaveNetwork));
        case rust.ProfileEffect.eraseFolders:
          final home = wipeFolder;
          if (home == null) return;
          final helpers = [for (final n in networks.whereType<AccountHelper>()) n.service.id];
          for (final path in rust.accountWipeFolders(home, helpers)) {
            try {
              final dir = Directory(path);
              if (dir.existsSync()) dir.deleteSync(recursive: true);
            } catch (_) {}
          }
      }
    }
  }

  static void _write(MeStore store, List<rust.ToKeep> writes) {
    for (final one in writes) {
      store.set(one.name, one.value);
    }
  }

  static Future<void> _leaveNetwork(InboxNetwork network) async {
    try {
      // Only this installation leaves the account. Other devices keep their shared sign-in.
      await (network is AccountHelper ? network.signOut(shared: false) : network.signOut()).timeout(Duration(milliseconds: rust.accountTimings().network));
    } catch (_) {}
  }
}

/// Stands in for the preferences until [Account.start]: kept in memory only, so nothing reads as signed in.
class _NoStore implements MeStore {
  final Map<String, String> _kept = {};
  @override
  String choice(String key, String fallback) => _kept[key] ?? fallback;
  @override
  bool flag(String key, {bool fallback = true}) => _kept[key] == null ? fallback : _kept[key] == 'on';
  @override
  void set(String key, String value) => _kept[key] = value;
  @override
  void setFlag(String key, bool on) => set(key, on ? 'on' : 'off');
}
