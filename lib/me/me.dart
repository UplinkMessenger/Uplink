import 'dart:async';
import '../platform_info.dart';
export '../friends/names.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'cosmetics.dart';
import 'own_links.dart';
import 'picture_make.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import '../app_state.dart';
import '../stardust/stardust_here.dart';
import '../store_build.dart';
import '../voice/channels.dart' show Voice;
import '../wallet/money_host.dart';
import '../invites/invite_seal.dart' show WaitingInvite;
import '../invites/text_invites.dart';
import '../inbox/curl_sync.dart';
import '../inbox/telegram_approval.dart';
import '../chat/kept_lists.dart';
import 'package:uplink_routes/carrier.dart';

import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../net/official_relays.dart' show soulsKeptElsewhere;

import '../plugins/plugin_sync.dart';
import '../sms.dart' show Sms;
import '../analytics/analytics.dart';
import '../stardust/stardust_v2.dart';
import 'chain_stardust.dart';
import 'locked_souls.dart';

part 'kept_host.dart';
part 'profile_core.dart';

/// A network an account can be linked on. Discord, Telegram and X are proved by signing in there; Bluesky, Mastodon
/// and GitHub by a code put in the account's public profile, and those three say who an account follows, which the
/// others do not let an app read.
class Network {
  const Network(this.id, this.name, this.hue, this.mark, {required this.signIn, this.example = 'username', this.where = '', this.soon = false, bool? follows}) : _follows = follows;
  final String id;
  final String name;

  /// Its colour among Settings' (kit/settings_css.dart), and the letter on its chip where its logo is not to hand
  /// (its logo is lib/me/network_marks.g.dart's).
  final String hue;
  final String mark;

  /// Proved by signing in there; otherwise by a code in the profile.
  final bool signIn;
  final String example;

  /// Where in the account the code goes, for a network proved by code.
  final String where;

  /// Shown as "Coming soon", and neither linked nor watched for yet.
  final bool soon;

  /// Who you follow there can be read, and so brought into the watch list.
  final bool? _follows;
  bool get follows => _follows ?? core.handleCanFollow(signIn, soon);

  /// The page of [handle]'s account, or null where a username alone does not make an address (Discord).
  String? profile(String handle) => core.handlePage(id, handle);
}

/// Every network the app knows, in the order they are listed.
final networks = [for (final network in core.handleNetworks()) _network(network)];

Network _network(core.HandleNetwork entry) {
  final (name, hue, mark, example, where) = switch (entry.network) {
    'discord' => ('Discord', 'indigo', 'D', 'username', ''),
    'telegram' => ('Telegram', 'cyan', 'T', 'username', ''),
    'x' => ('X', 'graphite', 'X', 'username', ''),
    'bluesky' => ('Bluesky', 'blue', 'B', 'you.bsky.social', 'your Bluesky bio (Edit profile › Description)'),
    'mastodon' => ('Mastodon', 'purple', 'M', 'you@mastodon.social', 'your Mastodon bio, or one of its profile fields (Edit profile)'),
    'github' => ('GitHub', 'slate', 'G', 'username', 'your GitHub bio (Edit profile › Bio)'),
    _ => (entry.network, 'slate', '?', 'username', ''),
  };
  return Network(entry.network, name, hue, mark, signIn: entry.signIn, example: example, where: where, soon: entry.soon, follows: entry.follows);
}

/// The networks that can be linked and watched for now.
List<Network> get openNetworks => [for (final index in core.handleOpenNetworks()) networks[index]];

/// The network with [id]; the first of [networks] where there is none, so a caller always has one to draw.
Network networkOf(String id) => networks.firstWhere((n) => n.id == id, orElse: () => networks.first);

/// A handle as it is compared: no "@" in front, no spaces around, lower case (the server's `Handles.tidy`).
String tidyHandle(String handle) => core.handleTidy(handle);
bool handleFits(String network, String handle) => core.handleFits(network, handle);
String tidyNumber(String typed) => core.handleNumber(typed).number;
bool numberFits(String number) => core.handleNumberFits(number);

String showNumber(String number) => core.handleNumber(number).shown;
String? ownCodeIn(String text) => core.handleTextCode(text);
String handleKey(String network, String handle) => core.handleKey(network, handle);

/// Someone being watched for.
@immutable
class Watched {
  const Watched(this.network, this.handle);
  final String network;
  final String handle;

  /// What the server knows it by ([handleKey]), and what it is kept under on the phone.
  String get key => handleKey(network, handle);
  String get id => '$network:$handle';

  @override
  bool operator ==(Object other) => other is Watched && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// Someone watched for who is on Uplink.
class Joined {
  const Joined(this.network, this.handle, this.at, {this.seen = false});
  final String network;
  final String handle;

  /// When this phone heard they were here, and whether the person has looked since ([Me.markSeen]).
  final DateTime at;
  final bool seen;
}

/// Where what is kept on the phone is kept: the app's preferences ([AppMeStore]), or a map (a test).
abstract class MeStore {
  String choice(String key, String fallback);
  bool flag(String key, {bool fallback = true});
  void set(String key, String value);
  void setFlag(String key, bool on);
}

/// The app's own preferences, as a [MeStore].
class AppMeStore implements MeStore {
  AppMeStore(this.app);
  final AppState app;
  @override
  String choice(String key, String fallback) => app.choice(key, fallback);
  @override
  bool flag(String key, {bool fallback = true}) => app.flag(key, fallback: fallback);
  @override
  void set(String key, String value) => app.set(key, value);
  @override
  void setFlag(String key, bool on) => app.setFlag(key, on);
}

/// A store's own bookkeeping, kept without telling the whole app where the store is the app's own preferences
/// ([AppState.keep]): for what no screen draws from the choices, whose owner tells its own listeners.
extension MeStoreKeep on MeStore {
  void keep(String key, String value) {
    final store = this;
    store is AppMeStore ? store.app.keep(key, value) : store.set(key, value);
  }

  /// All that is kept under a name that begins with [prefix].
  Map<String, String> withPrefix(String prefix) => switch (this) {
    final AppMeStore store => store.app.withPrefix(prefix),
    final MemoryMeStore store => {
      for (final e in store.kept.entries)
        if (e.key.startsWith(prefix)) e.key: e.value,
    },
    _ => const {},
  };
}

/// A [MeStore] in a map, for a test: nothing is written anywhere.
class MemoryMeStore implements MeStore {
  final Map<String, String> kept = {};
  @override
  String choice(String key, String fallback) => kept[key] ?? fallback;
  @override
  bool flag(String key, {bool fallback = true}) => kept[key] == null ? fallback : kept[key] == 'on';
  @override
  void set(String key, String value) => kept[key] = value;
  @override
  void setFlag(String key, bool on) => kept[key] = on ? 'on' : 'off';
}

/// Why something asked of [Me] did not work, in words a person can be shown.
class MeError implements Exception {
  MeError(this.message, {this.code}) : unheard = false;
  MeError._(this.message, this.code, this.unheard);

  /// Nobody answered.
  MeError.unheard(this.message) : code = null, unheard = true;
  final String message;
  final bool unheard;

  /// The relay's own name for why, where it said one (`chain`: the shop sells by signature now, Stardust v2).
  final String? code;
  @override
  String toString() => message;
}

/// You, to the people who know you somewhere else: the accounts you proved are yours, whether friends are told you
/// are here, the handles you asked to be told about, and who of them has joined.
///
/// Everything is kept on the phone. What the relay server keeps of it is hashes (services/relay/lib/handles.dart), and only
/// once an account is linked or a handle watched for: until then nothing about this is said to it at all.
class Me extends ChangeNotifier {
  Me._();
  static final Me instance = Me._();

  /// A fresh one, for tests and their isolated directory stand-ins.
  factory Me.forTest() => Me._();

  // What [start] was given: where things are kept, which relay the app is on now, and how to ask for it to be kept
  // connected.
  MeStore? _app;
  HubCarrier? Function()? _hubNow;
  void Function(bool yes)? _needHub;

  /// Settings › Me has been opened since the app started: the server is said hello to as soon as it can be.
  bool _woken = false;

  // Only a standalone carrier supplies its own core. A change of carrier may replace it.
  HubCarrier? _hub;
  bool _ownHub = false;

  /// network -> handle, for the accounts proved; and "phone" -> this phone's number, once a code texted to it
  /// came back ([textCode], [tryCode]).
  Map<String, String> links = {};

  /// This phone's number, where it has been shown to be: nobody is told it, listed or not.
  String? get number => links['phone'];

  /// The accounts linked: every link but the number.
  Map<String, String> get accounts => (jsonDecode(core.handleAccounts(jsonEncode(links))) as Map).cast<String, String>();

  /// Whether the server we are connected to can text a number its code.
  bool get texts => core.handleTexts(ways['phone']);

  /// Whether friends who watch for one of [links] are told. Off until switched on.
  bool listed = false;

  /// The handles asked to be told about, newest first, and those of them found to be here.
  List<Watched> watch = [];
  List<Joined> joined = [];

  /// How each network is linked on the server we are connected to: "signin", "proof" or "off". Empty until it says.
  Map<String, String> ways = {};

  /// The relay server has answered: linking and watching work.
  bool ready = false;

  /// The first relay response starts the normal account-wide sync jobs.
  /// The desktop splash can follow those jobs without starting a second pull.
  final _firstSync = Completer<void>();
  Future<void> get firstSync => _firstSync.future;

  /// How many of [joined] the person has not looked at yet.
  int get unseen => _unseen;
  int _unseen = 0;

  _ProfileCore? _profile;
  bool _temporary = false;
  _ProfileCore get _mine {
    // Some pages can run on their own before the app signs in.
    if (_profile == null) {
      unawaited(start(MemoryMeStore(), ValueNotifier(0), () => null));
      _temporary = true;
    }
    return _profile!;
  }

  void _changed() => notifyListeners();
  Listenable? _routes;

  /// Follows the app's routes: whichever relay server the app is connected to is the one spoken to. [routes] says
  /// when that may have changed, and [hub] which it is now (the app: its routes, lib/net/net.dart, and their hub).
  /// [needHub] is told whether the relay server must be kept connected for this (the app: Net.want): from the
  /// start where anything has ever been said to it, and from the moment Settings › Me is opened.
  /// [core] is the app's core; one of its own where none is given (a test).
  Future<void> start(MeStore app, Listenable routes, HubCarrier? Function() hub, {void Function(bool yes)? needHub, AppCore? core}) async {
    _temporary = false;
    _routes?.removeListener(_attach);
    _profile?.end();
    _app = app;
    _freeUsername = null;
    _hub = hub();
    _ownHub = core == null;
    _seat = core ?? _hub?.core;
    if (core == null && _seat != null) _seat!.keepAccount(app, of: this);
    _hubNow = hub;
    _needHub = needHub;
    _startShop(app);
    _routes = routes..addListener(_attach);
    final current = _profile = _ProfileCore(this, seat.running);
    await current.begin(app);
    notifyListeners();
  }

  /// The directory runs on the same core as the link. An isolated carrier
  /// (a device in a test) may be replaced with one on a different core.
  void _attach() {
    final hub = _hubNow?.call();
    if (identical(hub, _hub)) return;
    if (_ownHub && hub != null && !identical(hub.core, _seat)) {
      unawaited(start(_app!, _routes!, _hubNow!, needHub: _needHub));
      return;
    }
    _freeUsername = null;
    _hub = hub;
    _mine.engine.profileHub(hub?.link).ignore();
  }

  void wake() {
    _woken = true;
    _profile?.engine.profileWake().ignore();
  }

  /// Whether the relay server is connected now.
  bool get reachable => _hub != null && _hub!.state.value == CarrierState.up;

  /// Whether this relay numbers each sync request.
  bool syncV2 = false;

  void Function()? onPortableSync;

  /// Told when the record that lib/account/shared_choices.dart keeps may have changed, and as the relay is reached.
  void Function()? onSharedChoices;

  /// Reads that record now: whether this device's choices are the account's as it stands, or there is no account to ask.
  Future<bool> Function()? readShared;

  /// Who is asked in place of the relay server: the phone, on a paired computer ([followPhone]); or a stand-in where a
  /// page is drawn with no server (test/me/number_screen_test.dart). Its answer, or its [MeError].
  Future<Map<String, dynamic>> Function(Map<String, Object?> what)? _asking;
  Future<Map<String, dynamic>> Function(Map<String, Object?> what)? get asking => _asking;

  @visibleForTesting
  set asking(Future<Map<String, dynamic>> Function(Map<String, Object?> what)? stand) {
    _asking = stand;
    if (stand != null && _hub == null) {
      _seedPhone();
    } else {
      _standInState = null;
      // An isolated page owns its temporary directory. Its subscriptions
      // belong to this page's event loop, not the next test's.
      if (_temporary) {
        _temporary = false;
        _routes?.removeListener(_attach);
        _profile?.end();
        _profile = null;
        unawaited(_seat?.end());
        _seat = null;
      }
    }
  }

  bool get _standIn => _standInState != null;
  String? _standInState;

  void _seedPhone() {
    // Save the stand-in's answer before the first watch shows an empty
    // directory. A page opened later gets the same answer at startup.
    _standInState = jsonEncode({'ready': ready, 'links': links, 'ways': ways, 'listed': listed});
    _profile?.request('state').ignore();
  }

  /// Why the phone could not be asked, on a computer ([followPhone]); null once it answered.
  String? phoneSaid;

  /// On a paired computer: makes [phone] who is asked ([asking]; Sms.me) and reads how things stand there, so
  /// Settings › Me is as the phone has it and the number is verified through the phone. The computer has no
  /// conversation with the relay server of its own; the phone's install is the one a number belongs to, so the code
  /// is texted to it and checked as its.
  Future<void> followPhone(Future<Map<String, dynamic>> Function(Map<String, Object?> what) phone) async {
    _standInState = null;
    _asking = (what) async {
      try {
        return await phone(what);
      } on MeError {
        rethrow;
      } catch (e) {
        throw MeError(core.profilePhoneWords('$e'));
      }
    };
    if (_profile == null) {
      await start(MemoryMeStore(), ValueNotifier(0), () => null);
    }
    await _mine.request('state');
  }

  /// On the phone: what a paired computer asks of Settings › Me ([followPhone] there). How things stand, and the
  /// number's verification, and "Tell friends I'm here"; nothing else (a computer does not link accounts or change
  /// the watch list).
  Future<Object?> forComputer(Map<String, Object?> args) async {
    final request = core.handleComputer(jsonEncode(args));
    if (request == null) throw MeError('The phone does not do that for a computer.');
    var handle = request.handle;
    var left = 0;
    switch (request.action) {
      case 'state':
        if (started) await _mine.request('computer');
      case 'listed':
        await setListed(request.on);
      case 'text':
        handle = await textCode(handle);
      case 'code':
        await tryCode(handle, request.code);
      case 'unlink':
        await unlink('phone');
      case 'invite-leave':
        final text = request.invite;
        if (text == null) throw MeError('That is not an invite.');
        left = await TextInvites().leave([for (final n in request.numbers) TextInvitee('', n)], WaitingInvite.fromJson(jsonDecode(text))!);
    }
    return jsonDecode(core.handleComputerReply(
      action: request.action,
      ready: ready,
      ways: jsonEncode(ways),
      links: jsonEncode(links),
      listed: listed,
      handle: handle,
      left: left,
    ));
  }

  /// Account services share the directory's current link, timeouts and outstanding requests.
  Future<String> _ask(String frame, {String? reply, int? within}) async {
    final stand = asking;
    if (stand != null) return jsonEncode(await stand((jsonDecode(frame) as Map).cast<String, Object?>()));
    return _mine.send((n) => _mine.engine.profileAsk(number: n, frame: frame, reply: reply, within: within));
  }

  /// The core, which keeps with the relay what the account has there: the lists, the blob and the records
  /// (native/core/src/account/).
  AppCore get seat => _seat ??= AppCore(now: () => curlNow())..keepAccount(_app!, of: this);

  AppCore? _seat;

  /// How the account stands on this device, for the core.
  Future<core.AccountHere> _here() async {
    final app = _app ?? (throw const core.CoreRefusal('Not started'));
    return (
      // The lists need no words, and go on where those can't be read now.
      key: await _curlKey().catchError((Object _) => null),
      lists: app.choice('kept_key', ''),
      before: app.choice(listsKeyBefore, ''),
      good: goodListsKey.isNotEmpty,
      me: Net.instance.id ?? _hub?.signer.id ?? '',
      left: app.choice(keptNotFor, ''),
      // A computer that is its phone's identity and was handed no key: the lists at that name are the phone's.
      lent: core.listsLent(Sms.paired, app.choice('acct_address', '')),
      relay: _hub?.roomsAt ?? _hub?.url ?? '',
      numbers: syncV2,
    );
  }

  Future<core.RelayWords> _askKept(String ask, Duration within) async {
    try {
      return (said: await _ask(ask, within: within.inMilliseconds), code: '');
    } on MeError catch (e) {
      return (said: null, code: core.profileKeptCode(e.unheard, e.code));
    }
  }

  /// Reads the lists (0) or the blob (1); none where nothing is kept, and without [strict] where it can't be used.
  Future<Map<String, Object?>?> _readKept(int index, {required bool strict}) async {
    try {
      if (_hub == null) throw const KeptFault(core.KeptNot.noAccount);
      final said = await seat.forAccount((core, work) => core.keptRead(work, index));
      return said == null ? null : (jsonDecode(said) as Map).cast<String, Object?>();
    } on KeptFault catch (e) {
      if (core.keptOptional(e.not, strict)) return null;
      throw _whyNot(index, e.not);
    }
  }

  Future<void> _writeKept(int index, Map<String, Object?> what, {bool fromRead = false}) async {
    if (_hub == null) throw MeError('The relay server can\'t be reached right now.');
    try {
      await seat.forAccount((core, work) => core.keptWrite(work: work, index: index, whole: jsonEncode(what), fromRead: fromRead));
    } on KeptFault catch (e) {
      throw _whyNot(index, e.not);
    }
  }

  static MeError _whyNot(int index, core.KeptNot not) => switch (not) {
    core.KeptNot.unreadable => MeError(index == 0 ? 'The saved lists could not be opened.' : 'What the account keeps couldn\'t be opened.'),
    core.KeptNot.old => MeError('What the account keeps is older than what this device has seen.'),
    core.KeptNot.lost => MeError('The relay says nothing is kept for the account, where this device has seen a copy.'),
    core.KeptNot.conflict || core.KeptNot.unread => MeError('The synced document changed.', code: 'conflict'),
    core.KeptNot.noAccount => MeError(index == 0 ? 'List sync is unavailable.' : 'No Uplink account on this device.'),
    core.KeptNot.moved => MeError('Sync context changed.'),
    core.KeptNot.gap => MeError('Sync revision unavailable.'),
    core.KeptNot.away => MeError('The relay server is unavailable.'),
    _ => MeError('Sync write failed.'),
  };

  // --- what this install keeps on the relay for itself, sealed with a key made from its own private key, so the
  // relay holds what it can't
  // read

  /// The key of the lists as this device has it, where it is known to open what the relay keeps; '' where it isn't.
  ///
  /// Each install made a key of its own, and the account's backup carries one only from whoever sealed it last. So two
  /// devices of an account could hold different ones, and the second could neither open the lists nor write them, and
  /// said nothing. The device whose key opens them now gives it to the others (lib/account/shared_parts.dart), as a
  /// phone does its computer (lib/friends/handover.dart).
  String get goodListsKey => core.listsKeyChecked(_goodListsKey, _app?.choice('kept_key', '') ?? '');
  String _goodListsKey = '';

  /// Keeps the lists' key, which the core made or took: each install makes one of its own (the private key is in Android's
  /// keystore, which never hands it out).
  void _listsKey(String own, String before, {required bool good, required bool taken}) {
    final app = _app;
    if (app == null) return;
    final change = core.listsKeyChange(
      checked: _goodListsKey,
      current: app.choice('kept_key', ''),
      previous: app.choice(listsKeyBefore, ''),
      own: own,
      before: before,
      good: good,
    );
    if (change.saveBefore) app.keep(listsKeyBefore, before);
    if (change.saveOwn) app.set('kept_key', own);
    _goodListsKey = change.checked;
    if (change.announce) onListsKey?.call();
    if (taken) unawaited(KeptLists.instance.unlocked());
  }

  void Function()? onListsKey;

  /// Takes [hex], the key another device of the account opens the lists with. One that is known to open them already is not
  /// given up for it.
  Future<void> takeListsKey(String hex) async {
    if (_app != null) await seat.running.listsKeyTake(hex).catchError((Object _) {});
  }

  /// The key the lists had here before another device's was taken ([takeListsKey]): given up for one that turns out to
  /// open nothing, it is this device's again.
  static const listsKeyBefore = 'kept_key_before';

  /// Whose name this install spoke under as it left an account (Account._forgetHere): what the relay keeps at that name
  /// is the account's, and nothing is kept there from here until an account is signed in to, or the name is another.
  static const keptNotFor = 'kept_not_for';

  /// Keeps [what] on the relay for this install, sealed.
  Future<void> keep(Map<String, Object?> what) => _writeKept(0, what);

  /// What this install kept on the relay, opened; null where nothing is kept or it can't be opened.
  Future<Map<String, Object?>?> kept({bool strict = false}) => _readKept(0, strict: strict);

  Uint8List? _curlKeyCache;

  /// Counted up each time the key is forgotten: a read of the words that began before makes no key ([_curlKey]).
  int _curlKeyReads = 0;

  /// The key the synced cURL entries are sealed with (lib/inbox/curl_sync.dart): HKDF of the account's BIP-39 seed,
  /// so every device of the account — and the Chrome extension (messaging/extension) — arrive at the same key, and
  /// the relay at none. Keyed on the seed rather than kept_key because the seed is the same on every account device
  /// (kept_key lands in the backup only once a kept list has been written). Null where no account words are here
  /// (so nothing to sync), or the relay isn't reachable.
  Future<Uint8List?> _curlKey() async {
    if (_hub == null) return null;
    if (_curlKeyCache != null) return _curlKeyCache;
    final reads = _curlKeyReads;
    final typed = await Sms.instance.secretRead('account_words');
    if (typed == null || reads != _curlKeyReads) return null;
    return _curlKeyCache ??= core.accountDeviceKey(phrase: typed, mine: false, checked: true);
  }

  /// The account blob's key for the account words [words] (tidied and valid): the one [_curlKey] keeps, on its own for
  /// a test of what is sealed with it (test/plugins/plugin_sync_test.dart).
  static Uint8List curlKeyOf(List<String> words) => core.accountDeviceKey(phrase: words.join(' '), mine: false, checked: false)!;

  /// Whether this device has the account's blob key and the relay to keep it on: an Uplink account is signed in to here.
  /// Plugin sync (lib/plugins/plugin_sync.dart) does nothing without it.
  Future<bool> curlReady() async => await _curlKey() != null;

  /// The key this account's devices seal the copies of their conversations to each other with (GMFB-21): from the
  /// account's words, as the blob's is, so every device signed in to the account has it and
  /// nobody else does. Null where no account is signed in to here. A page in a browser keeps no words, only this key,
  /// made from them as it signed in ([mineSecret], lib/account/account.dart); and so does a computer that is its
  /// phone's identity, handed the key by the phone (lib/friends/handover.dart).
  Future<Uint8List?> mineKey() async {
    final reads = _curlKeyReads;
    try {
      final typed = await Sms.instance.secretRead('account_words');
      if (typed == null || typed.trim().isEmpty) {
        final kept = await Sms.instance.secretRead(mineSecret);
        return reads == _curlKeyReads ? core.accountMineCopy(kept) : null;
      }
      return reads == _curlKeyReads ? core.accountDeviceKey(phrase: typed, mine: true, checked: true) : null;
    } catch (_) {
      return null;
    }
  }

  /// [mineKey] for the account words [words].
  static Uint8List mineKeyOf(List<String> words) => core.accountDeviceKey(phrase: words.join(' '), mine: true, checked: false)!;

  /// Where a page in a browser keeps [mineKey] in the words' place. It can't be turned back into the words, and opens
  /// none of the account's other keys; but it opens the copies the account's devices pass each other of what is said
  /// with friends by username, both ways, for as long as the account lasts, since it never changes. Whoever takes it
  /// from a browser can read those copies as they pass through the relay.
  static const mineSecret = 'account_mine';

  /// Forgets the cached cURL key (on sign-out, when the account's words change).
  void forgetCurlKey() {
    _profile?.engine.profileAfresh().ignore();
    _curlKeyReads++;
    _curlKeyCache = null;
  }

  // --- the account's blob: the sign-ins to other networks, which plugins are on and the profile's words

  /// The time by which the core goes in a test, which has one of its own for each of these.
  @visibleForTesting
  DateTime Function() curlNow = DateTime.now;

  /// The relay in use answers that nothing is kept for the account, where this device has seen a numbered copy: no
  /// writer writes ([curlKept]), so nothing of this device's syncs. Said in Settings › Plugins (plugin_sync_row.dart),
  /// since the writers themselves fail quietly. False again once a copy is read there.
  final curlLost = ValueNotifier<bool>(false);

  /// Keeps [what] on the relay as the account's blob. With [fromRead] it is what was read last, changed, and is not written
  /// over anything else: `conflict` then.
  Future<void> curlKeep(Map<String, Object?> what, {bool fromRead = false}) => _writeKept(1, what, fromRead: fromRead);

  /// The account's blob, opened; null where there is none or it can't be used.
  ///
  /// [strict] throws (a MeError) where there is one that can't be used, rather than answering null: a reader that writes it
  /// back must not take it for an empty one and write over what it couldn't read.
  Future<Map<String, Object?>?> curlKept({bool strict = false}) => _readKept(1, strict: strict);

  // --- a username

  /// This install's username on the relay server, as the person typed it; null where none is claimed.
  /// Whether this install's own record is loaded ([start]): nothing is known of its username before.
  bool get started => _app != null;

  static final _defaults = core.profileDefaults();
  core.ProfileNow get _view => _profile?.profile ?? _defaults.now;
  core.ProfilePhotos get _photos => _profile?.pictures ?? _defaults.photos;

  /// What is kept here answers: the core keeps each change before it tells of it, and has nothing to tell until it has read
  /// the profile. An account is so never taken for a new one as the app starts.
  String? get username => (_app?.choice('me_username', '') ?? '').ifEmptyNull;

  /// A public choice returned by the authenticated directory. Keep username
  /// separate for sign-in, account storage, publishing and recovery.
  String? get displayAs => _view.displayAs;
  List<String> get linkedNames => _view.linkedNames;
  String? get publicUsername => displayAs ?? freeUsername ?? username;

  Future<bool> displayUsername({String? name, bool select = false}) async {
    final mine = _profile;
    final account = _app?.choice('acct_address', '');
    if (mine == null || account == null || account.isEmpty) return false;
    try {
      final reply = await mine.send((n) => mine.engine.profileDisplayAs(number: n, name: name, select: select));
      return reply == 'ok' && mine == _profile && account == _app?.choice('acct_address', '');
    } on MeError {
      return false;
    }
  }

  /// An account can be created after this profile started with only a username.
  Future<void> refreshCallsignOwner() async {
    final mine = _profile;
    if (mine == null) return;
    await mine.engine.changed(mine._part, 'acct_address', _app!.choice('acct_address', ''));
    if (mine == _profile) await mine.engine.profileRefreshOwner();
  }

  /// The introduction is per local account, independent of renaming or
  /// regenerating a callsign. Merely building a profile tile does not count.
  bool hasSeenCallsign(String owner) => core.profileIntroSeen(owner: owner, current: callsignOwner, seen: _view.seen);
  Future<void> markCallsignSeen(String owner) => _mine.engine.profileNotesSeen(owner);
  String get callsignOwner => _view.owner;
  String callsignKey(String owner) => core.profileCallsign(
    owner: owner,
    current: callsignOwner,
    notes: _view.notes,
    saved: _app?.choice('me_callsign_$owner', '') ?? '',
  );
  Future<void> setCallsignKey(String owner, String key) async {
    final mine = _mine;
    await mine.engine.changed(mine._part, 'acct_address', _app!.choice('acct_address', ''));
    await mine.engine.profileSetNotes(owner, key);
  }

  String get displayName => _view.name;
  String get shownName => _view.shown;
  String get bio => _view.bio;
  String get picture => _photos.small;
  String get pictureSharp => _photos.sharp;
  String get pictureOwn => _photos.large;
  String get banner => _photos.banner;
  List<String> get picturesPast => _photos.past;
  static final pastMost = _defaults.pastMost;
  static final statusMost = _defaults.statusMost;
  String get status => _view.status;
  bool get shareLinks => _view.shares;
  List<OwnLink> get ownLinks => OwnLink.listOf(jsonDecode(_view.own)) ?? const [];
  String get presenceMode => _view.mode;
  static final presenceModes = List<String>.unmodifiable(_defaults.modes);
  Cosmetics get cosmetics => Cosmetics.fromJson(jsonDecode(_view.worn)) ?? Cosmetics.none;

  core.WornChoice? _piece(Cosmetic piece) => _profile?.choices[piece.kind.wire]?.where((it) => it.id == piece.id).firstOrNull;
  List<String> choicesFor(Cosmetic piece) => _piece(piece)?.picked ?? const [];
  String wornIdOf(Cosmetic piece) => _piece(piece)?.worn ?? piece.id;

  Future<void> setPicture(ProfilePicture? p) => _mine.engine.profilePicture(sharp: p?.sharp ?? '', small: p?.small ?? '', large: p?.full ?? '');
  Future<void> forgetPast(String picture) => _mine.engine.profileForgetPast(picture);
  Future<void> setBanner(String? picture) => _mine.engine.profileBanner(picture ?? '');
  Future<void> setProfile({String? displayName, String? bio, String? picture, String? status}) =>
      _mine.engine.profileWords(name: displayName, bio: bio, picture: picture, status: status);
  Future<void> setShareLinks(bool on) => _mine.engine.profileShareLinks(on);
  Future<void> setOwnLinks(List<OwnLink> links) => _mine.engine.profileSetLinks(jsonEncode(links));
  Future<void> setPresenceMode(String mode) => _mine.engine.profilePresence(mode);
  Future<void> setChoicesFor(Cosmetic piece, List<String> picked) => _mine.engine.profilePick(kind: piece.kind.wire, id: piece.id, picked: picked);
  Future<void> setCosmetics(Cosmetics c) => _mine.engine.profileSetWorn(jsonEncode(c.toJson()));

  static final _choiceIds = core.profileChoiceIds();
  String get choicesText => core.profileChoiceText([for (final id in _choiceIds) _app?.choice('me_choice_$id', '') ?? '']);
  core.ShopLevel? shopLevel(Cosmetic piece, {String? key, String? value}) => core.shopLevel((
    item: piece.shopId,
    held: held,
    worn: jsonEncode(cosmetics.toJson()),
    choices: choicesText,
    store: StoreBuild.on,
    spends: StardustHere.spends,
    key: key,
    value: value,
  ));

  // --- this person's profile kept the same on each of the account's devices ------------------------------------------

  // The
  // profile was put in place on a device once, as it signed in (Account.apply), and each kept its own after: friends
  // were told a change, the account's other devices never. Now each change made here is stamped by its part and told
  // to them, and a newer part one of them tells is taken in ([takeOwn]).

  /// A callsign changed on one device and a bio edited on another both survive.
  static const ownParts = ['words', 'picture', 'banner', 'callsign'];
  static const sealedParts = ['words', 'callsign'];

  int ownAt(String part) => _view.parts.where((it) => it.part == part).firstOrNull?.at ?? 0;

  /// The parts changed here, as they change: what the account's other devices are to be told.
  Stream<String> get ownChanged => _ownChanged.stream;
  final _ownChanged = StreamController<String>.broadcast();

  Future<List<Map<String, Object>>> ownPieces(String part) async => [for (final text in await _mine.engine.profilePart(part)) (jsonDecode(text) as Map).cast<String, Object>()];
  Future<bool> takeOwn(String part, int at, Map said) => _mine.engine.profileTake(part: part, at: at, said: jsonEncode(said));

  /// The core reads and merges this part into the sealed account record.
  Future<void> syncOwnWords() async {
    final mine = _mine;
    await mine.send(mine.engine.profileSync, op: 'sync');
  }

  /// Three to twenty letters, numbers, dots or underscores (the server's `Handles.goodName`).
  static bool goodUsername(String name) => core.usernameFits(name);

  /// Claims [name] for this install. Throws [MeError] where it is taken or the server cannot be reached.
  Future<void> claimUsername(String name) async {
    try {
      await _mine.request('claim', handle: name);
      Analytics.instance.capture(UsageEvent.usernameClaimed);
    } on MeError catch (e) {
      Analytics.instance.capture(UsageEvent.usernameRefused, {'reason': e.code ?? 'unreachable'});
      if (e.code == 'taken') throw MeError('@${tidyHandle(name)} is taken.', code: 'taken');
      rethrow;
    }
  }

  Future<void> releaseUsername() async {
    try {
      await _mine.request('release');
    } on MeError catch (e) {
      if (e.code == 'refused') throw MeError("@$username is on Monad, and couldn't be given up there. Try again in a moment.");
      rethrow;
    }
  }

  /// Which of [ids] and [usernames] verified a phone number by a texted code, as the relay knows it: the badge beside
  /// people in spaces and circles (lib/me/verified_numbers.dart). Yes or no only, never the number.
  Future<({Set<String> ids, Set<String> names})> badges(List<String> ids, List<String> usernames) async {
    final result = core.handleBadgeReply(await _mine.request('badges', ids: ids, names: usernames));
    Map<String, List<String>> all(List<core.BadgeList> rows) => {for (final row in rows) row.key: row.badges};
    Map<String, String> shown(List<core.BadgeShown> rows) => {for (final row in rows) row.key: row.value};
    onSpecial?.call(ids, usernames, all(result.special), all(result.byName), shown(result.shown), shown(result.shownByName));
    return (ids: result.ids.toSet(), names: result.names.toSet());
  }

  // A numbered handle is display and discovery data only. Never write it
  // into me_username, which legacy sign-in and publisher checks still read.
  String? _freeUsername;
  String? get freeUsername {
    final current = _view.username;
    return _freeUsername ?? (current.contains('#') ? current : null);
  }

  Future<core.TaggedReply?> _tagged(String typed, String op) async {
    final frame = core.directoryRequest(typed, op);
    if (frame == null || !started) return null;
    final seat = _profile, hub = _hub, account = _app?.choice('acct_address', '');
    final reply = await _ask(frame, reply: 'tagged');
    if (seat != _profile || hub != _hub || account != _app?.choice('acct_address', '')) return null;
    return core.directoryReply(typed: typed, op: op, reply: reply);
  }

  Future<String?> freeName({String? claim}) async {
    final reply = await _tagged(claim ?? '', claim == null ? 'mine' : 'claim');
    if (reply != null && _freeUsername != reply.name) {
      _freeUsername = reply.name;
      notifyListeners();
    }
    return reply?.name;
  }

  // Rust routes exact four-digit lookups to the authenticated directory.
  Future<({String id, String key})?> whois(String name) => _mine.whois(tidyHandle(name));
  String? get ownChain => _view.chain;
  Future<String?> heldName() async => (await _mine.request('name')).ifEmptyNull;
  static const relayName = 'me_relay', namesName = 'me_names', takenName = 'me_name_taken', givenUpName = 'me_names_none';
  ({String name, String relay})? get nameTaken {
    final now = _view;
    return now.taken == null ? null : (name: now.taken!, relay: now.takenAt!);
  }

  static bool oneDirectory(String a, String b) => core.usernameDirectory(a, b);
  @visibleForTesting
  NetSigner? nameSigner;
  @visibleForTesting
  Duration chainLook = const Duration(seconds: 30);
  @visibleForTesting
  int chainLooks = 20;
  @visibleForTesting
  Future<void> relayGreeted(String url) => _mine.engine.profileGreeted(url, false);

  static String nameKeyOf(String name) => core.usernameHash(name);

  /// The address to open in a browser to sign in on [network] and prove the account. The link itself arrives
  /// later, when the sign-in is done ([links] changes).
  Future<String> signInAddress(String network) async => (await _mine.ask('link', network: network))['url'] as String;
  Future<({String handle, Map<String, String> about})?> signInWith(String network, Future<bool> Function(String url) open, {Duration wait = const Duration(minutes: 10)}) async {
    final answer = await _mine.send(
      (n) => _mine.engine.handleSignIn(number: n, network: network, within: wait.inMilliseconds),
      op: 'signin',
      open: open,
    );
    if (answer.isEmpty) return null;
    final got = jsonDecode(answer) as Map;
    return (handle: got['handle'] as String, about: (got['about'] as Map).cast<String, String>());
  }

  Future<String> proofCode(String network, String handle) async => (await _mine.ask('proof', network: network, handle: handle))['code'] as String;
  Future<void> check(String network, String handle) => _mine.request('check', network: network, handle: handle);
  Future<String> textCode(String number) async => (await _mine.ask('text', handle: number))['handle'] as String;
  Future<void> tryCode(String number, String code) => _mine.request('code', handle: number, code: code);
  Future<void> unlink(String network) => _mine.request('unlink', network: network);
  Future<void> setListed(bool on) => _mine.engine.handleListed(on, false);
  Future<void> takeListed(bool on) => _mine.engine.handleListed(on, true);
  bool get listedChosen => _profile?.chosen ?? false;
  static List<String> split(String text) => core.handleSplit(text);
  static final maxWatch = core.handleLimit();
  Future<int> addWatch(String network, Iterable<String> handles) => _mine.engine.handleWatch(network, handles.toList());
  Future<void> removeWatch(Watched w) => _mine.engine.handleRemove((network: w.network, handle: w.handle));
  Future<int> importFollows(String network) async => int.parse(await _mine.request('follows', network: network));
  Future<void> markSeen() => _mine.engine.handleSeen();

  // --- souls

  static const _keys = ['me_souls', 'me_special', 'me_showcase', 'me_owned', 'me_locked', 'me_chain', 'me_packs'];
  AppCore? _shop;
  core.CorePart? _shopPart;
  StreamSubscription<core.ShopBalance>? _shopStream;
  core.ShopBalance? _balance;
  core.ShopBalance get balance => _balance ??= core.shopSaved(jsonEncode({for (final k in _keys) k: _app?.choice(k, '') ?? ''}));
  /// The relay's usable amount for purchases and transfers.
  int get souls => balance.count;

  /// Display the linked wallet total, including any outgoing transfer still
  /// pending. The core filters out snapshots for a different token or network.
  int get walletStardust => switch (chain) {
    final c? when c.wallet != null => c.balance,
    _ => souls,
  };
  List<String> get special => _profile?.held?.special ?? balance.special;
  List<String> get packs => _profile?.held?.packs ?? balance.packs;
  List<String> get owned => _profile?.held?.owned ?? balance.owned;
  List<String> get held => _profile?.held?.held ?? balance.held;
  ChainStardust? get chain => balance.chain;

  /// Invalidate pending display reads even if a transfer and its return
  /// brought the same wallet back to its previous amount.
  int _stardustRevision = 0;
  int get stardustRevision => _stardustRevision;

  LockedSouls? get locked => LockedSouls.read(balance.locked);

  String get shopHub => _hub?.url ?? Net.instance.hubUrl;

  /// The shop belongs to this account's running core, including its receipts and sends awaiting an answer.
  void _startShop(MeStore app) {
    unawaited(_shopStream?.cancel());
    if (_shopPart case final previous?) _shop?.running.remove(previous);
    _stardustRevision++;
    _balance = null;
    _shop = null;
    if (app is! AppMeStore) return;
    final seat = this.seat..directory = this;
    _shop = seat;
    seat.core.add(
      _shopPart = core.CorePart(
        kept: {
          for (final key in [..._keys, 'souls_receipts', 'souls_pending', 'stardust_orders']) key: app.choice(key, ''),
        },
        keep: app.keep,
        begin: (it) => unawaited(it.shopBegin(store: StoreBuild.on, spends: StardustHere.spends, hub: shopHub)),
      ),
    );
    _shopStream = seat.running.shopBalance().listen(_takeShop);
  }

  void _takeShop(core.ShopBalance next) {
    final old = balance;
    if (old.chain?.wallet != next.chain?.wallet || old.chain?.balance != next.chain?.balance) {
      _stardustRevision++;
    }
    _balance = next;
    final newer = core.shopNewLevels(worn: jsonEncode(cosmetics.toJson()), choices: choicesText, before: old.held, held: next.held);
    if (newer != null) {
      final look = Cosmetics.fromJson(jsonDecode(newer));
      if (look != null) {
        unawaited(setCosmetics(look).then((_) => Voice.instance.sayMeEverywhere()));
      }
    }
    if (next.gifts.isNotEmpty || gifts.value.isNotEmpty) {
      gifts.value = [for (final it in next.gifts) SoulsGift(it.count, it.why, badge: it.badge, id: it.id, away: it.away)];
    }
    notifyListeners();
  }

  void _shopFrame(Map<String, dynamic> frame) {
    final it = _shop?.core;
    if (it == null) {
      _takeShop(core.shopUpdated(balance, jsonEncode(frame)));
      return;
    }
    final owner = Net.instance.id;
    if (owner != null) unawaited(it.shopAccount(owner));
    unawaited(it.shopHeard(shopHub, jsonEncode(frame)));
  }

  Future<String> moneyDirectory(String frame, String reply) => _ask(frame, reply: reply);
  void moneySay(String frame) => _hub?.sayHandles(jsonDecode(frame) as Map<String, dynamic>);

  /// A test running with only an in-memory directory.
  @visibleForTesting
  Future<void> buy(String item) async {
    final got = jsonDecode(await _ask(jsonEncode({'dir': 'shop-buy', 'item': item}))) as Map<String, dynamic>;
    _shopFrame(got);
    if (got['ok'] != true) throw MeError(stardustSpendWords('${got['err']}'), code: got['err'] as String?);
    await _mine.engine.profileHoldings(jsonEncode(got));
  }

  @visibleForTesting
  Future<void> forgetOwned() async {
    await _profile?.engine.profileHoldings('{"owned":[]}');
  }

  @visibleForTesting
  Future<void> forgetPacks() async {
    final profile = _profile;
    if (profile == null) return;
    _app?.set('me_packs', '');
    await profile.engine.changed(profile._part, 'me_packs', '');
    await profile.engine.profileHoldings('{}');
  }

  /// Told the special badges that came with a verified-number answer: who was asked of, and who has which by id and by
  /// username (set by lib/ui/people/special_badges.dart's store, which this file can't name).
  static void Function(
    List<String> ids,
    List<String> names,
    Map<String, List<String>> byId,
    Map<String, List<String>> byName,
    Map<String, String> showById,
    Map<String, String> showByName,
  )?
  onSpecial;

  /// The badge this person shows beside their name, as the relay last said; null for none (their highest is shown).
  String? get showcase => _profile == null ? balance.showcase.ifEmptyNull : _profile?.held?.showcase;

  Future<void> setShowcase(String badge) async {
    final seat = _shop;
    if (seat == null) {
      await _mine.request('showcase', handle: badge);
      return;
    }
    try {
      await seat.money<String>((it, n) => it.shopShowcase(n, badge));
    } on MoneyFault catch (error) {
      throw MeError(stardustSpendWords(error.said), code: error.said);
    }
  }

  final gifts = ValueNotifier<List<SoulsGift>>(const []);
  List<SoulsGift> takeGifts() {
    final all = gifts.value;
    gifts.value = const [];
    unawaited(_shop?.running.shopTakeGifts());
    return all;
  }

  @visibleForTesting
  void seedLocked(Map<String, Object?>? j) =>
      _takeShop(core.shopUpdated(balance, jsonEncode({'locked': j, 'chain': chain == null ? null : jsonDecode(core.stardustKept(chain!))})));
  @visibleForTesting
  void seedChain(Map<String, Object?>? j) => _takeShop(core.shopUpdated(balance, jsonEncode({'chain': j, 'locked': locked?.toJson()})));

  /// Spends and sends by signature as the relay says they ended (`{"dir":"stardust-spent", "ask", "state", …}`).
  final stardustSpent = StreamController<Map<String, dynamic>>.broadcast();

  /// Referring a friend (services/relay/lib/referrals.dart): this person's code, the friends it brought and what they brought.
  // A drawer can open over Friends. Both need the same reply and the
  // directory has just one 'referral:' slot for it.
  Future<Map<String, dynamic>> referral() => _mine.ask('referral?');
  Future<Map<String, dynamic>> claimReferral(String code) => _mine.ask('referral-claim', code: code);

  /// A VPN that runs on its own reports the balance here. The shared core updates the shop directly.
  void soulsNow(int n) {
    if (core.profileBalanceChange(souls, n) case final frame?) _takeShop(core.shopUpdated(balance, frame));
  }

  void askSouls() => unawaited(_shop?.core.shopRefresh(shopHub));
  bool get soulsElsewhere => soulsKeptElsewhere(shopHub);

  @visibleForTesting
  Future<Map<String, dynamic>> Function()? soulsAsk;
  Future<void> soulsFromBox({bool now = false}) async {
    final ask = soulsAsk;
    if (ask != null) {
      _takeShop(core.shopUpdated(balance, jsonEncode(await ask())));
    } else {
      await _shop?.core.shopRefresh(shopHub);
    }
  }

  /// For a test: what the relay says of this person's souls.
  @visibleForTesting
  Future<void> seedSouls(int n, [List<String> special = const []]) async {
    _takeShop(core.shopUpdated(balance, jsonEncode({'dir': 'hello', 'n': n, 'special': special})));
    if (_profile != null || special.isNotEmpty) await _mine.engine.profileHoldings(jsonEncode({'special': special}));
  }

  /// The admin sign-in (lib/ui/market/admin_sign_in.dart): [what] said to the relay, its answer. Only Matt's account
  /// with the admin password is answered (services/relay/lib/handles.dart); the Marketplace's review then takes it.
  Future<Map<String, dynamic>> admin(Map<String, Object?> what) async => jsonDecode(await _ask(jsonEncode(what), reply: 'admin')) as Map<String, dynamic>;

  /// For a test: [m] heard from the relay server.
  @visibleForTesting
  Future<void> hear(Map<String, dynamic> m) async {
    // In-memory shop fixtures work without a running app or a carrier.
    if (_shop == null && !started && const {'souls', 'souls-gifts', 'hello'}.contains(m['dir'])) {
      _shopFrame(m);
      return;
    }
    final frame = jsonEncode(m);
    await _mine.engine.profileMessage(frame);
    if (m.containsKey('owned') || m.containsKey('packs') || m.containsKey('special')) await _mine.engine.profileHoldings(frame);
  }

  /// For a test or a picture of the pages (test/screens_test.dart): what they show, set by hand with no server.
  @visibleForTesting
  void seed({Map<String, String>? links, bool? listed, List<Watched>? watch, List<Joined>? joined, Map<String, String>? ways, bool? ready}) {
    this.links = links ?? this.links;
    this.listed = listed ?? this.listed;
    this.watch = watch ?? this.watch;
    this.joined = joined ?? this.joined;
    _unseen = this.joined.where((j) => !j.seen).length;
    this.ways = ways ?? this.ways;
    this.ready = ready ?? this.ready;
    if (_standIn) _seedPhone();
    notifyListeners();
  }

  /// Takes everything about this install off the server, and off the phone.
  Future<void> forgetEverything() => _mine.request('forget');
}

/// Souls given (or taken, below 0) with why, or a special badge given.
@immutable
class SoulsGift {
  const SoulsGift(this.souls, this.why, {this.badge, this.id, this.away = false});
  final int souls;
  final String why;
  final String? badge;

  /// The relay's id for it, to say it was shown; null from a relay before 2026-11-21.
  final String? id;

  /// Given while the app was away, and said as it connected.
  final bool away;
}

extension on String {
  String? get ifEmptyNull => isEmpty ? null : this;
}
