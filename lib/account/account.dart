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
import '../net/p2p/p2p.dart';
import '../net/switchboard.dart' show Switchboard;
import '../sms.dart';
import '../voice/channels.dart' show Voice;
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
      if (!keepsWords) await _dropKeptWords();
      if (signedIn) {
        await Circles.instance.readInitialList(check);
      } else {
        await resume();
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
  static bool get keepsWords => !Sms.browser;

  /// A browser's store from a build before it kept no words: the key made from them kept in their place, and the
  /// words and the password's key deleted.
  Future<void> _dropKeptWords() async {
    try {
      final words = await _keptWords();
      final pk = await port.secretRead(_pwKey);
      if (words == null && (pk == null || pk.isEmpty)) return;
      if (words != null) await port.secretKeep(Me.mineSecret, NetCrypto.hex(Me.mineKeyOf(words)));
      await port.secretKeep(_words, '');
      await port.secretKeep(_pwKey, '');
    } catch (_) {}
  }

  /// The account's address, EIP-55 capitals; null where this device is in none.
  String? get address {
    final a = store.choice('acct_address', '');
    return a.isEmpty ? null : a;
  }

  bool get signedIn => address != null;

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
  bool _in(String address) => _leaving == 0 && this.address == address;

  /// This device's number under the account (32 hex digits), what the devices list knows it by.
  String get device {
    var d = store.choice('acct_device', '');
    if (d.length != 32) {
      d = rust.rosterNumber();
      store.set('acct_device', d);
    }
    return d;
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
  int get joinedAt => int.tryParse(store.choice('acct_joined', '')) ?? 0;

  /// Whether [proof] (what `acct-hello` hands back with `known: false`, services/relay/lib/accounts.dart) is the account's own
  /// signed removal of [device]: the account key's signature (EIP-191) over a `devices` body naming [address] and
  /// removing [device], made no earlier than ten minutes (the relay's allowance for clocks) before [joinedAt]. Nothing
  /// else that a relay says, or makes up, passes: only the account's words can make it.
  static bool removalProven(Object? proof, {required String address, required String device, int joinedAt = 0}) {
    if (proof is! Map) return false;
    try {
      return rust.rosterRemoved(proof: jsonEncode(proof), address: address, number: device, joined: joinedAt);
    } catch (_) {
      return false;
    }
  }

  Future<List<String>?> _keptWords() async {
    final w = await port.secretRead(_words);
    if (w == null || w.isEmpty) return null;
    final words = w.split(' ');
    return AccountCrypto.validWords(words) ? words : null;
  }

  /// The recovery words this device keeps, to hand to a new device of the person's that a phone signed in here scanned
  /// the code of (GMFB-45; lib/account/handover.dart). Asked only once the phone's own lock was passed
  /// (lib/ui/account/handover_screens.dart). Null where this device is signed in to nothing or keeps no words (a browser,
  /// [keepsWords]): the password opens them there ([revealWords]).
  Future<List<String>?> wordsForNewDevice() async => signedIn && keepsWords ? _keptWords() : null;

  /// The recovery words the built-in wallet's key is made from (lib/wallet/own_wallet.dart), each time it is loaded:
  /// null where this device is signed in to nothing or keeps no words (a browser), which then has no built-in wallet.
  Future<List<String>?> walletWords() async => signedIn && keepsWords ? _keptWords() : null;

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
    final password = NetCrypto.hex(NetCrypto.randomBytes(24));
    store.set('acct_pw_auto', 'yes');
    try {
      return await create(draft, password);
    } catch (_) {
      if (!signedIn) store.set('acct_pw_auto', '');
      rethrow;
    }
  }

  /// Whether this device's account was made without a password its person chose ([createWithoutPassword]), and none
  /// has been set since.
  bool get noPasswordYet => signedIn && store.choice('acct_pw_auto', '') == 'yes';

  /// The recovery words this device keeps, where its account has no password of its person's yet ([noPasswordYet]);
  /// null otherwise, where they are opened with the password ([revealWords]).
  Future<List<String>?> wordsWithoutPassword() async => noPasswordYet && keepsWords ? _keptWords() : null;

  /// A first password for an account made without one ([noPasswordYet]): the backup made again from the words this
  /// device keeps and sealed both ways with [password], so the username and it sign in on another device.
  Future<void> setPassword(String password) async {
    final address = this.address;
    if (address == null) throw AccountError('This device is not signed in.');
    final words = await _keptWords();
    if (words == null || !noPasswordYet) throw AccountError('Change your password from its own page, after the one now.');
    final identity = await port.identityExport();
    final backup = profiles.fill(AccountBackup(words: words, identity: NetCrypto.hex(identity), mode: mode));
    final key = PasswordKey.fromJson(await _stretch(password))!;
    if (!_in(address) || !noPasswordYet) throw AccountError('This device is not signed in.');
    await _renew(backup, key, address, password: true);
    notifyListeners();
  }

  /// A test can skip the wait before a listing is tried again.
  @visibleForTesting
  static Duration? addAgainAfter;

  // A page in a browser is none of the five: "web" (a device list from before this draws it as a computer).
  static String get _platform => Sms.browser ? 'web' : PlatformInfo.isAndroid ? 'android' : PlatformInfo.isIOS ? 'ios' : PlatformInfo.isMacOS ? 'macos' : PlatformInfo.isWindows ? 'windows' : 'linux';

  Future<void> textCode(String username, String number) async {
    await relay.ask(_message(rust.entryText(username, number)));
  }

  /// The relay's questions and the proof it sees are made in the core.
  Future<AccountRestore> signInWithPassword(String username, String password, {String? number, String? code, bool approve = false, bool autoText = false}) async {
    final opened = await _run(
      (core, work) => core.accountPassword(work: work, device: _device, username: username, code: code, number: number, approve: approve, text: autoText),
      password: password,
    );
    return _opened(opened);
  }

  /// How long a sign-in waits for a device's answer (the relay's Accounts.askFor).
  static const askFor = Duration(minutes: 10);

  rust.EntryWaiting _waiting = (asks: [], answered: []);

  List<SignInAsk> get asks {
    _waiting = rust.entryWaiting(was: _waiting, said: null, address: address, over: null, now: _now);
    return [for (final a in _waiting.asks) SignInAsk._from(a)];
  }

  bool? _answered(String request) {
    final index = _waiting.answered.indexWhere((it) => it.request == request);
    if (index < 0) return null;
    final answers = [..._waiting.answered];
    final result = answers.removeAt(index).yes;
    _waiting = (asks: _waiting.asks, answered: answers);
    return result;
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
    final before = _waiting;
    _waiting = rust.entryWaiting(was: before, said: jsonEncode(m), address: address, over: null, now: _now);
    if (!listEquals(before.asks, _waiting.asks)) notifyListeners();
    if (!listEquals(before.answered, _waiting.answered) && _waiting.answered.isNotEmpty) _goes.add(_waiting.answered.last.request);
  }

  Future<void> answerAsk(SignInAsk ask, bool ok) async {
    final here = address;
    if (here == null) throw AccountError("This device isn't signed in to an account.");
    final identity = NetKeys.fromScalar(await port.identityExport());
    if (!_in(here)) throw AccountError('This device is not signed in.');
    final at = _now;
    final words = rust.entryApprove(ask: ask._wire, address: here, yes: ok, at: at);
    final sig = NetCrypto.sign(identity, utf8.encode(words));
    final request = rust.entryAnswer(ask: ask._wire, address: here, yes: ok, at: at, signature: sig);
    var answered = true;
    try {
      await relay.ask(_message(request));
    } on AccountUnanswered {
      answered = false;
      rethrow;
    } finally {
      if (answered) {
        _waiting = rust.entryWaiting(was: _waiting, said: null, address: address, over: ask.req, now: _now);
        notifyListeners();
      }
    }
  }

  /// Whether the sign-in [req] this device asked ([AccountNeedsApproval]) was approved (true) or refused (false) by a
  /// device of the account; null where nobody answered [within].
  Future<bool?> answered(String req, {Duration within = askFor}) async {
    _hearAsks();
    final had = _answered(req);
    if (had != null) return had;
    try {
      await _goes.stream.firstWhere((r) => r == req).timeout(within);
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
    var last = store.choice(Me.keptNotFor, '');
    Uint8List? was;
    try {
      was = await port.identityExport();
      if (address != null) last = NetKeys.fromScalar(was).id;
    } catch (_) {}
    final from = address ?? store.choice(OwnThings.ofKey, '');
    final moved = from.isNotEmpty && last.isNotEmpty && last != identity.id && Moves.instance.current(last) == identity.id;
    final key = restore.passwordKey?.toJson() ?? (password == null || restore.sealed != null ? null : await _stretch(password));
    await _run((core, work) => core.accountJoin(
      work: work, device: _device, backup: jsonEncode(restore.backup.toJson()), sealed: restore.sealed,
      key: key, was: was, paired: Sms.paired, friends: Buddies.instance.all.isNotEmpty, moved: moved,
    ), restore: restore);
    unknownHere = false;
    notifyListeners();
    Analytics.instance.capture(UsageEvent.signedIn);
    return restart();
  }

  /// Whether making [restore] this install would change who it is: its identity is not the one here now. On a computer
  /// paired with a phone, whose identity is the phone's, that splits the two into different people to everyone who
  /// writes to them, so Settings asks first.
  Future<bool> wouldChangeIdentity(AccountRestore restore) async {
    try {
      return NetKeys.fromScalar(await port.identityExport()).id != NetKeys.fromScalar(NetCrypto.unhex(restore.backup.identity)).id;
    } catch (_) {
      return true;
    }
  }

  /// Starts the app again; false where it cannot by itself.
  Future<bool> restart() async {
    // What waits to go to PostHog goes first: the app starting again would drop it (a sign-in's own event with it).
    await Analytics.instance.flush();
    await profiles.stopAll();
    return port.restart();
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
    final opened = await _unlock(old);
    final key = PasswordKey.fromJson(await _stretch(next))!;
    if (!_in(opened.address)) throw AccountError('This device is not signed in.');
    await _renew(profiles.fill(opened.backup), key, opened.address, password: true);
    notifyListeners();
  }

  Future<bool> refresh({bool force = false}) async {
    final here = address;
    if (here == null || (!force && !rust.accountRenewDue(store.choice('acct_refreshed', ''), _now))) return false;
    final words = await _keptWords();
    final key = PasswordKey.fromJson(await port.secretRead(_pwKey));
    if (words == null || key == null || (await _keptWords())?.join(' ') != words.join(' ')) return false;
    return _reseal(words, key, here);
  }

  Future<bool> refreshWith(String password) async {
    final here = address;
    final keys = await keysWith(password);
    return _reseal(keys._words, keys._pk, here!);
  }

  Future<bool> _reseal(List<String> words, PasswordKey key, String here) async {
    if (!_in(here) || rust.accountAddress(words.join(' ')) != here) return false;
    final identity = await port.identityExport();
    if (!_in(here)) return false;
    final mine = profiles.fill(AccountBackup(words: words, identity: NetCrypto.hex(identity), mode: mode));
    return _renew(mine, key, here);
  }

  /// A failed list request is different from a successful, empty account.
  /// Review reports this distinction without exposing the relay response.
  AccountError? lastListError;

  /// Takes in the friends and circles the account's kept copy has and this device does not. The copy is put
  /// together from every device's as each seals it again ([_reseal]), but a device read it once, as it signed in:
  /// whatever another device added afterwards stayed on that device and in the copy. Read with the words kept here
  /// (no password is needed to read), so not in a browser; at most once in ten minutes unless [force]. True where the
  /// copy was read.
  Future<bool> takeIn({bool force = false}) async {
    final address = this.address;
    final into = profiles;
    if (address == null || !keepsWords || into is! AccountTakesIn) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = int.tryParse(store.choice('acct_taken', '')) ?? 0;
    if (!force && !rust.accountTakeDue(last, now)) return false;
    final words = await _keptWords();
    if (words == null) return false;
    if (!_in(address) || rust.accountAddress(words.join(' ')) != address) return false;
    lastListError = null;
    final Map<String, dynamic> got;
    try {
      got = await _roster(rust.RosterRequest.seed);
    } on AccountError catch (error) {
      if (this.address == address) lastListError = error;
      rethrow;
    }
    if (!_in(address)) return false;
    final blob = got['blob'];
    final text = blob is String ? await rust.accountKeptCopy(words: words.join(' '), address: address, copy: blob) : null;
    final kept = text == null ? null : AccountBackup.fromJson(jsonDecode(text));
    if (kept == null || !_in(address)) return false;
    store.set('acct_taken', '$now');
    await (into as AccountTakesIn).takeIn(kept);
    return true;
  }

  /// While the app runs: the account's kept copy read again every half hour ([takeIn]), and sealed again soon after
  /// this device's own friends or circles change ([refresh]), so another device's reading finds them. It was sealed at
  /// most once a day, as the app started.
  Timer? _keeping;
  void _keepInStep() {
    _keeping ??= Timer.periodic(const Duration(minutes: 30), (_) => unawaited(inStep()));
  }

  /// One turn of keeping in step: read, and seal again where what this device has differs from what it last sealed.
  Future<void> inStep() async {
    if (address == null) return;
    try {
      await takeIn();
      if (rust.accountHolds(_profile) != store.choice('acct_sealed_for', '')) await refresh(force: true);
    } catch (_) {}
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
    if (account.isEmpty || hub.isEmpty) return null;
    try {
      final m = await relay.ask(_message(rust.rosterHello(address: account, number: device, hub: hub))).timeout(const Duration(seconds: 10));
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

  List<AccountDevice> _listed(Map<String, dynamic> response) =>
      [for (final d in rust.rosterList(jsonEncode(response), device)) AccountDevice(id: d.id, name: d.name, platform: d.platform, since: d.since, seen: d.seen, hub: d.hub, here: d.here)];

  /// Where the relay doesn't hold the account at all ([unknownHere]: another relay than the account's, or one that lost
  /// what it kept): the account put on it from this device, as [refresh] puts it each day (with what is kept there, where
  /// anything is), and this device listed under it. Not a sign-in, which puts the backup's friends and circles in place
  /// of this device's and loses whatever came since the backup was last sealed (third review). [password] where this
  /// install keeps no words (a browser). Throws [AccountError] where it can't.
  Future<void> listHereAgain({String? password}) async {
    final address = this.address;
    if (address == null) throw AccountError('This device is not signed in.');
    final List<String> words;
    final PasswordKey pk;
    AccountKeys? keys;
    if (!keepsWords || password != null) {
      if (password == null) throw AccountError('Type your password first.');
      final k = await keysWith(password);
      words = k._words;
      pk = k._pk;
      keys = k;
    } else {
      final w = await _keptWords();
      final p = PasswordKey.fromJson(await port.secretRead(_pwKey));
      if (w == null) throw AccountError('This device\'s copy of the account can\'t be read. Sign in again.');
      if (p == null) throw AccountError('Show your recovery words once (above, after your password), then try this again.');
      words = w;
      pk = p;
    }
    if (!_in(address)) throw AccountError('This device is not signed in.');
    if (rust.accountAddress(words.join(' ')) != address) throw AccountError("That backup is not this account's.");
    if (!await _reseal(words, pk, address)) throw AccountError('Your account could not be put on this relay just now. Try again in a while.');
    await _roster(rust.RosterRequest.add, keys: keys);
    unknownHere = false;
    removedHere = false;
    notifyListeners();
  }

  /// A sign-in cut short by the app starting again (2026-11-19: on a computer the account's own choices were still being
  /// written as the app closed, so it came back signed out, with the account's words in its vault and the relay listing
  /// it): finished now, where the relay still lists this device under the words' account and the identity here is that
  /// account's. True where it was; anything else is left as it is, for the person to sign in again.
  Future<bool> resume() async {
    try {
      final words = await _keptWords();
      if (words == null || signedIn) return false;
      // Tried once a day: where it cannot be taken up (another identity here), not asked of the relay at every start.
      final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      if (store.choice('acct_resumed', '') == today) return false;
      store.set('acct_resumed', today);
      // Asked as the app starts: the hub it is asked through is made a moment after (Net.start reads the identity first).
      final r = relay;
      if (r is HubAccountRelay && !await r.hubMade()) return false;
      if (signedIn) return false;
      final identity = await port.identityExport();
      final done = await _run((core, work) => core.accountResume(work: work, words: words.join(' '), device: device, identity: identity, by: relay.hubId), resuming: true);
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
    if (r is HubAccountRelay && !await r.hubMade()) return;
    if (_checking) return;
    _checking = true;
    try {
      // Signed in before devices kept when they joined: from now (a removal signed before it is an old one).
      if (store.choice('acct_joined', '').isEmpty) store.set('acct_joined', '${DateTime.now().millisecondsSinceEpoch}');
      // The address and the number as they are now, read together: they change together ([Recovery._switch]).
      final address = this.address;
      if (address == null) return;
      final number = device, hub = HubCarrier.device;
      var ask = rust.rosterHello(address: address, number: number, hub: hub);
      var first = true;
      while (_in(address)) {
        final answer = await relay.ask(_message(ask));
        if (!_in(address)) return;
        String? recovery;
        if (first && answer['known'] == false) {
          try {
            recovery = await port.secretRead(Recovery.secretName);
          } catch (_) {}
        }
        if (!_in(address)) return;
        final result = rust.rosterCheck(said: jsonEncode(answer), address: address, number: number, hub: hub,
          joined: joinedAt, browser: Sms.browser, standalone: Sms.standalone, recovery: recovery);
        switch (result.state) {
          case rust.RosterState.askAgain:
            ask = result.value;
            first = false;
            continue;
          case rust.RosterState.moved:
            await Moves.instance.take(jsonDecode(result.value));
            return;
          case rust.RosterState.removed:
            removedHere = true;
            await _wipe('removed');
            return;
          case rust.RosterState.off:
            removedHere = true;
            await _forgetHere();
            return;
          case rust.RosterState.unknown:
            if (!unknownHere) {
              unknownHere = true;
              notifyListeners();
            }
            return;
          case rust.RosterState.listAgain:
            try {
              await _roster(rust.RosterRequest.add, number: result.value);
            } catch (_) {}
          case rust.RosterState.listed:
            break;
        }
        if (!_in(address)) return;
        if (unknownHere) {
          unknownHere = false;
          notifyListeners();
        }
        await takeIn();
        await refresh();
        _keepInStep();
        return;
      }
    } catch (_) {
    } finally {
      _checking = false;
    }
  }

  bool _checking = false;

  Future<void> _forgetHere() async {
    _left++;
    _waiting = (asks: [], answered: []);
    final forgotten = identical(this, _instance) ? Buddies.forget() : null;
    // The account's keys this run holds in memory go first, and at once: the one its devices seal copies to each
    // other with (and with it the account's own room and the local network's links to its other devices), and the one
    // the synced entries are sealed with. They stayed until the app was closed, so a device removed from the account
    // went on reading and writing as it (the audit of 2026-12-12).
    _forgetKeysInMemory();
    // And the account's drive, My files, made from the first of them: stopped before anything here waits.
    final p = profiles;
    final drive = p is AccountLeavesDrive ? (p as AccountLeavesDrive).leaveDrive().catchError((_) {}) : null;
    final githubOwner = address ?? '';
    if (githubOwner.isNotEmpty) store.set(OwnThings.ofKey, githubOwner);
    final leavingGitHub = GitHub.leave(githubOwner);
    final leavingWork = Work.leave(githubOwner);
    final leavingImages = McpImageSession.leave(githubOwner);
    store.set('acct_address', '');
    store.set('inbox_links', '');
    store.set('acct_sealed', '');
    store.set('acct_mode', '');
    store.set('acct_pw_auto', '');
    // The key the lists kept on the relay are sealed with (deleted, archived: Me.keep), which the account's backup
    // carries to its other devices. A new one is made if this install keeps a list again.
    // Not under the account's own name, though, which a device taken off the list keeps (Me.keptNotFor).
    try {
      store.set(Me.keptNotFor, NetKeys.fromScalar(await port.identityExport()).id);
    } catch (_) {}
    for (final k in const ['kept_key', Me.listsKeyBefore]) {
      if (store.choice(k, '').isNotEmpty) store.set(k, '');
    }
    await port.secretKeep(_words, '');
    await port.secretKeep(_pwKey, '');
    try {
      await leavingImages;
      final name = McpImageSession.vaultKey(githubOwner);
      if ((await port.secretRead(name) ?? '').isNotEmpty) await port.secretKeep(name, '');
    } catch (_) {}
    try {
      await leavingGitHub;
      final name = GitHub.vaultKey(githubOwner);
      if ((await port.secretRead(name) ?? '').isNotEmpty) await port.secretKeep(name, '');
    } catch (_) {}
    try {
      await leavingWork;
      final name = Work.vaultKey(githubOwner);
      if ((await port.secretRead(name) ?? '').isNotEmpty) await port.secretKeep(name, '');
    } catch (_) {}
    // And what a start over made here keeps (lib/account/recovery.dart): the old words and the new.
    try {
      if ((await port.secretRead(Recovery.secretName) ?? '').isNotEmpty) await port.secretKeep(Recovery.secretName, '');
    } catch (_) {}
    // What a browser keeps in the words' place, and a computer its phone handed it.
    await port.secretKeep(Me.mineSecret, '');
    // And again now that what they are read from is gone: a read begun in between made them anew.
    _forgetKeysInMemory();
    try {
      await drive;
    } catch (_) {}
    // Out of the account, this install is no longer whoever it was before signing in either (Voice.carryOver).
    await port.secretKeep(Voice.wasKey, '');
    // And this device's forward-secrecy prekeys and what it knew of others' (GMFB-26): nothing of the account left.
    try {
      await Net.instance.board?.forget();
    } catch (_) {}
    try {
      await Circles.instance.keys.wipe();
    } catch (_) {}
    // And its place on the direct network (lib/net/p2p): the node is stopped, and its key, the cards it holds and
    // what it told whom are deleted, here too where the routes were never set up. A node id is never carried from one
    // account to the next.
    try {
      await Net.instance.p2p?.wipe();
    } catch (_) {}
    // Only what is there: a build or a device that never had a node writes nothing of the direct network now.
    for (final name in P2p.secretNames) {
      try {
        if ((await port.secretRead(name) ?? '').isNotEmpty) await port.secretKeep(name, '');
      } catch (_) {}
    }
    for (final name in P2p.keptNames) {
      if (store.choice(name, '').isNotEmpty) store.set(name, '');
    }
    // And the relay this device hosts (lib/relay_host): stopped and switched off, everyone on it seeing it gone, its pass
    // phrase forgotten and its folder kept (its key, where its people said they live); this app's relay set back to the
    // one before it. And the pass phrase given for someone else's relay.
    try {
      await Net.instance.relayHost?.signedOut();
    } catch (_) {}
    try {
      if ((await port.secretRead(Net.joinPassName) ?? '').isNotEmpty) await port.secretKeep(Net.joinPassName, '');
    } catch (_) {}
    // And the ledger the relay is checked by, and what the watch on names kept (lib/net/ledger.dart): what
    // went to whom and came from whom, and what the relay said of friends' usernames, are nothing of the next account's.
    try {
      await Net.instance.ledger?.wipe();
    } catch (_) {}
    // And where none is running, its files: they are kept apart, out of any backup (lib/net/kept_files.dart).
    try {
      final files = Net.ledgerStore();
      if (files != null) await Ledger.forget(files);
    } catch (_) {}
    // And which route each person was last on (lib/net/routes_kept.dart), kept beside the ledger's files.
    try {
      await Net.instance.forgetRoutesUsed();
    } catch (_) {}
    await forgotten;
    // (A build before the ledger had files of its own kept it with the choices.)
    for (final name in [...Ledger.keptIn(store.choice(Ledger.indexName, '')), Buddies.namesKey]) {
      if (store.choice(name, '').isNotEmpty) store.set(name, '');
    }
    notifyListeners();
  }

  void _forgetKeysInMemory() {
    try {
      Net.instance.forgetMine();
    } catch (_) {}
    try {
      Me.instance.forgetCurlKey();
    } catch (_) {}
  }

  /// Signs this device out: taken off the account's list, the words forgotten here, and a new identity of its own in
  /// place of the account's, so it is no longer the account to anyone; then the app starts again. What stays on the
  /// device is said where this is asked (lib/ui/account/account_screens.dart): its conversations, spaces and choices. With
  /// [everything], always in a browser, a device of its own deletes everything of the account it keeps instead
  /// ([_wipe]).
  Future<bool> signOut({bool everything = false}) => _onTheWayOut(() => _signOut(everything));

  Future<bool> _signOut(bool everything) async {
    await _leaveList();
    if (Sms.standalone && (everything || Sms.browser)) return _wipe('signed-out');
    await _forgetHere();
    // A computer paired with a phone goes back to the phone's identity (it is taken on again as the app starts);
    // anywhere else, a new identity of its own.
    if (!await port.identityForget()) {
      final fresh = NetKeys.generate();
      await port.identityImport(fresh.scalar, fresh.public);
    }
    await profiles.forget();
    return restart();
  }

  /// The account deleted for good (App Review 5.1.1(v): an app that makes accounts deletes them in the app too): its
  /// username given up, its record and both its backups deleted from the relay (`acct-delete`, signed with the
  /// account's key: services/relay/lib/accounts.dart), then everything of it on this device ([_wipe]), and the app started again
  /// with nothing. Only where the words are kept here, which sign it; null, and nothing deleted, where the relay can't
  /// be reached or refuses, so the person can try again. Otherwise whether the app started again by itself, as
  /// [signOut] says.
  Future<bool?> deleteAccount() => _onTheWayOut(_deleteAccount);

  Future<bool?> _deleteAccount() async {
    final words = address == null ? null : await _keptWords();
    if (words == null) return null;
    try {
      // Given up first: anyone may have it once the account is gone, and the relay forgets which install held it.
      if (Me.instance.username != null) await Me.instance.releaseUsername();
      final m = await _roster(rust.RosterRequest.delete);
      if (m['ok'] != true) return null;
    } catch (_) {
      return null;
    }
    return _wipe('deleted');
  }

  /// This device taken off the account's list: signed with the account's key where the words are kept here, or, where
  /// they are not (a browser), asked by this device's own number alone (`acct-leave`, services/relay/lib/accounts.dart), which
  /// only it and the account's devices know. A relay from before that has no answer to it is given a few seconds; the
  /// device then stays on the list, with when it was last seen, until it is removed from another.
  Future<void> _leaveList() async {
    final address = this.address;
    if (address == null) return;
    try {
      final leave = _roster(rust.RosterRequest.leave);
      await (keepsWords ? leave : leave.timeout(const Duration(seconds: 6)));
    } catch (_) {}
  }

  /// Everything here was deleted ([_wipe]) and the app could not start again by itself (an iPhone, a computer that
  /// can't open itself again): it shows only that it is to be opened again, offline (RestartScreen).
  bool ended = false;

  /// Everything of the account this device of its own keeps deleted, and the app started again with nothing, the
  /// welcome saying why ([note]: 'signed-out', 'removed'). The routes are stopped first, so nothing more is said or
  /// written as the account from the moment it begins; then the account's words and keys are forgotten by their
  /// owners, what else the device keeps of it (a computer's Files spaces' files), and the store itself: in a browser
  /// the whole database, its key with it; on an iPhone or a computer the JSON (conversations, choices, friends,
  /// circles' and spaces' keys), who it is, and every secret.
  Future<bool> _wipe(String note) async {
    await profiles.stopAll();
    // A browser's database goes whole below; what the words' owners forget is a computer's or an iPhone's Keychain.
    // The routes being stopped, forward secrecy's prekeys and the circles' keys are deleted by name here.
    if (keepsWords) {
      await _forgetHere();
      for (final name in const [Switchboard.secretsName, CircleKeys.secretsName]) {
        try {
          if ((await port.secretRead(name) ?? '').isNotEmpty) await port.secretKeep(name, '');
        } catch (_) {}
      }
    }
    await profiles.wipe();
    await port.wipeHere(note);
    final again = await restart();
    if (!again) {
      ended = true;
      notifyListeners();
    }
    return again;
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

  factory SignInAsk._from(rust.EntryAsk a) => SignInAsk(req: a.request, by: a.by, name: a.name, platform: a.platform,
      at: DateTime.fromMillisecondsSinceEpoch(a.at), until: a.until == null ? null : DateTime.fromMillisecondsSinceEpoch(a.until!));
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
  HubAccountRelay({HubCarrier? Function()? hub})
      : _hub = hub ?? (() => Net.instance.hub),
        _ofNet = hub == null;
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
    _heardSub = hub?.handles.where((m) => m['dir'] == 'acct-ask' || m['dir'] == 'acct-go').listen(_told.add);
  }

  @override
  String get hubId => _hub()?.signer.id ?? Net.instance.id ?? '';

  /// Waits for the app's hub to be made (Net.start makes it once the identity is read, a moment after the app starts);
  /// false where it is not within [within].
  Future<bool> hubMade({Duration within = const Duration(seconds: 20)}) async {
    const step = Duration(milliseconds: 250);
    for (var waited = Duration.zero; _hub() == null; waited += step) {
      if (waited >= within) return false;
      await Future<void>.delayed(step);
    }
    return true;
  }

  /// How long the connection has to say it is there before an asking ([HubCarrier.alive]).
  @visibleForTesting
  static Duration aliveWait = const Duration(seconds: 5);

  /// Waits, up to ten seconds, for [hub] to be connected.
  static Future<void> _up(HubCarrier hub) async {
    if (hub.state.value == CarrierState.up) return;
    final up = Completer<void>();
    void changed() {
      if (hub.state.value == CarrierState.up && !up.isCompleted) up.complete();
    }

    hub.state.addListener(changed);
    try {
      await up.future.timeout(const Duration(seconds: 10));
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
  Future<Map<String, dynamic>> ask(Map<String, Object?> what, {Duration wait = const Duration(seconds: 25)}) {
    final dir = what['dir'];
    final before = _turn[dir] ?? Future<void>.value();
    final done = Completer<void>();
    _turn[dir] = done.future;
    return before.then((_) => _ask(what, wait: wait)).whenComplete(() {
      done.complete();
      if (identical(_turn[dir], done.future)) _turn.remove(dir);
    });
  }

  Future<Map<String, dynamic>> _ask(Map<String, Object?> what, {required Duration wait}) async {
    unawaited(Net.instance.want('account', true));
    final hub = _hub();
    if (hub == null) throw AccountError('The relay server can\'t be reached right now.');
    _follow();
    await _up(hub);
    // Up as the app sees it is not always up: a connection the phone let die (or a way out that went) says nothing
    // until something is said on it, and what is said on it then goes nowhere. Asked first whether it answers; made
    // again where it doesn't.
    if (!await hub.alive(within: aliveWait)) {
      await hub.redial();
      await _up(hub);
    }
    final dir = what['dir'];
    final answer = hub.handles.firstWhere((m) => m['dir'] == dir || (m['dir'] == 'err' && m['about'] == dir)).timeout(wait, onTimeout: () {
      // Whatever was lost, the next asking goes on a connection made again.
      unawaited(hub.redial());
      throw AccountUnanswered();
    });
    if (!hub.sayHandles(what)) throw AccountError('The relay server can\'t be reached right now.');
    final m = await answer;
    if (m['dir'] == 'err') throw AccountError((m['err'] as String?) ?? 'That did not work.');
    return m;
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
  bool get fresh => !Sms.paired && Me.instance.username == null && Buddies.instance.all.isEmpty && Circles.instance.all.isEmpty && Me.instance.links.isEmpty;

  @override
  String get deviceName {
    // A page can't learn the name of the computer it is on, and is no kind of computer itself.
    if (Sms.browser) return Sms.browserName;
    final host = PlatformInfo.localHostname;
    final kind = PlatformInfo.isAndroid ? 'Android phone' : PlatformInfo.isIOS ? 'iPhone' : PlatformInfo.isMacOS ? 'Mac' : PlatformInfo.isWindows ? 'Windows PC' : 'Computer';
    return host.isEmpty || host == 'localhost' ? kind : '$kind · $host';
  }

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
  Future<void> apply(AccountBackup b) async {
    final store = _store;
    if (store == null) return;
    store.set('me_username', b.username);
    store.set('me_display', b.displayName);
    store.set('me_bio', b.bio);
    if (b.keptKey.length == 64) store.set('kept_key', b.keptKey);
    // A list heard a moment ago is written before these, not over them after.
    await Circles.instance.stop();
    store.set('circles', jsonEncode(b.circles));
    store.set('circles_gone', '[]');
    store.set('circles_left_at', '{}');
    store.set(Buddies.goneKey, '{}');
    await Sms.instance.buddiesKeep(jsonEncode(b.friends));
  }

  /// Friends first: a circle's people are named by them. Neither takes anything away ([Buddies.join],
  /// [Circles.fromAccount]).
  @override
  Future<void> takeIn(AccountBackup kept) async {
    if (_store == null) return;
    final friends = await Buddies.instance.join(jsonEncode(kept.friends));
    await Circles.instance.fromAccount(kept.circles);
    // What a friend new here said was passed over until now: asked for again, from the start.
    if (friends > 0) Friends.instance.catchUpAgain();
  }

  /// What this install keeps of its circles, much of it by each circle's seed (its key), and each as it reads when
  /// empty: it goes with the circles at sign-out, and comes back with them at sign-in. The blends'
  /// (lib/circles/blends.dart) and the spaces' read marks (lib/voice/channels.dart) are by each space's seed. (Older
  /// versions read them as JSON, several in one go: an empty text would lose the others with it.)
  static const circleLeftovers = {...Circles.emptyTexts, 'circles_blends': '{}', 'voice_read': '{}'};

  @override
  Future<void> forget() async {
    final store = _store;
    if (store == null) return;
    // Who was heard in the circles a moment ago is written first: a phone keeps that past this. Nothing is after it.
    await Circles.instance.stop();
    for (final k in ['me_username', 'me_display', 'me_bio', 'kept_key']) {
      store.set(k, '');
    }
    store.set('circles', '[]');
    store.set('circles_left_at', '{}');
    store.set(Buddies.goneKey, '{}');
    // The history handover's asking and answers are this account's (GMFB-53): the next account signed in here asks
    // for its own, with an asking of its own.
    for (final k in [Account.desktopSyncKey, 'history_n', 'history_done', 'history_tries', 'history_last', 'history_answered', 'history_note', 'history_empty', 'history_partial']) {
      store.set(k, '');
    }
    // And so are where its catching up stands with each of the account's devices, its askings still open, and the
    // copies and read marks it had yet to tell them (lib/friends/friends.dart): none is the next account's.
    for (final k in ['since_last', 'since_by', 'since_asks', 'since_done', 'copies_out', 'read_out']) {
      store.set(k, '');
    }
    await Friends.ifStarted?.forget();
    // The devices not on the account's list it noticed, and the linked computer it was told of (lib/account/strangers.dart).
    for (final k in ['acct_strangers', 'linked_hubs']) {
      store.set(k, '');
    }
    // A device of its own keeps its conversations and spaces at sign-out, and says so (lib/ui/account/account_screens.dart):
    // not the circles' seeds, kept where the circles were.
    if (Sms.standalone) {
      for (final e in circleLeftovers.entries) {
        final had = store.choice(e.key, '');
        if (had.isNotEmpty && had != e.value) store.set(e.key, e.value);
      }
    }
    await Sms.instance.buddiesKeep('[]');
  }

  @override
  Future<void> stopAll() async {
    // An iPhone's push token first (services/relay/lib/pushes.dart: `{"push": null}`), so a device that is about to be someone
    // else, or nothing, is not woken for the identity it was ("New message" alerts on a wiped iPhone). Only where one
    // was given: no other device has one.
    try {
      if (Net.instance.push != null) {
        Net.instance.setPush(null);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    } catch (_) {}
    try {
      await Net.instance.shutdown();
    } catch (_) {}
    // Nothing more is heard, and what was isn't written after this: the relay hands it over again.
    await Circles.instance.stop(late: false);
  }

  /// The other networks' folders under the app's own (lib/inbox: each network's `_dir`; Google Messages' helper on a
  /// computer, lib/desktop/gm_web.dart), deleted with everything else of the person's on a device of its own ([wipe]),
  /// after each network has signed itself out where it has a way to (Telegram logs out, Signal unlinks).
  static const otherNetworkFolders = ['tdlib', 'signal', 'whatsapp', 'matrix', 'gmessages'];

  /// My files (lib/files/drive.dart), whose seed and signing key are made from the account's copy key: what goes up
  /// or comes down stops and leaves the queue, and neither its page nor the folder synced with it reads it again.
  @override
  Future<void> leaveDrive() async {
    if (Sms.browser) return;
    try {
      if (_files == null && FolderSync.here) FolderSync.instance.driveGone();
    } catch (_) {}
    await (_files ?? FilesStore.instance).leaveDrives();
  }

  @override
  Future<void> wipe() async {
    // A browser keeps no files of anyone's (lib/files is not in a page), and runs no other network.
    if (Sms.browser) return;
    // Files spaces' files.
    try {
      await (_files ?? FilesStore.instance).wipe();
    } catch (_) {}
    // Every other network's sign-in here: signed out, and its folder deleted. A device that stops being the person keeps
    // no Telegram, Signal, WhatsApp, Matrix, Messenger, Instagram, Discord, X, Slack or Google Messages session of theirs.
    final networks = _networks ?? Inbox.instance.networks;
    await Future.wait([
      for (final n in networks)
        () async {
          try {
            // This device stops being the person: what the account keeps for its other devices stays.
            await (n is AccountHelper ? n.signOut(shared: false) : n.signOut()).timeout(const Duration(seconds: 12));
          } catch (_) {}
        }(),
    ]);
    final home = wipeFolder;
    if (home == null) return;
    final helpers = [for (final n in networks) if (n is AccountHelper) n.service.id];
    // Call recordings and their list, and the voice changer's folder (its ElevenLabs key): where an iPhone or a
    // computer keeps them (CallRecorder.folder, VoiceChanger.defaultFolder), in the app's folder. And the folder of the
    // relay this computer hosts (lib/relay_host: its key, where its people said they live), which a plain sign-out keeps.
    for (final path in [for (final name in ['recordings', 'voicechanger', 'relay', ...otherNetworkFolders, ...helpers]) '$home/$name']) {
      try {
        final dir = Directory(path);
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    }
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
