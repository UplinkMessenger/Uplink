import '../automod/automod.dart' show automodCheckName;
import 'dart:async';
import '../l10n/words.dart';
import '../platform_info.dart';
import '../friends/names.dart';
export '../friends/names.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'cosmetics.dart';
import 'own_links.dart';
import 'picture_make.dart';
import 'pictures.dart';

import 'package:uplink_crypto/account_crypto.dart' show AccountCrypto;
import '../account/apple_seed.dart';
import '../app_state.dart';
import 'package:uplink_crypto/aside.dart';
import '../invites/invite_seal.dart' show WaitingInvite;
import '../invites/text_invites.dart';
import '../inbox/curl_sync.dart';
import '../inbox/telegram_approval.dart';
import '../chat/kept_lists.dart';
import 'package:uplink_routes/carrier.dart';
import '../net/moves.dart';
import 'package:uplink_crypto/crypto.dart';
import '../wallet/rpc.dart' show ChainRpc;
import 'name_chain.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../net/official_relays.dart';
import '../plugins/codes.dart' show signInCode;
import '../plugins/plugin_sync.dart';
import '../sms.dart' show Sms;
import '../analytics/analytics.dart';
import '../stardust/stardust_bridge_api.dart';
import 'chain_stardust.dart';
import 'locked_souls.dart';

/// A network an account can be linked on. Discord, Telegram and X are proved by signing in there; Bluesky, Mastodon
/// and GitHub by a code put in the account's public profile, and those three say who an account follows, which the
/// others do not let an app read.
class Network {
  const Network(this.id, this.name, this.hue, this.mark, {required this.signIn, this.example = 'username', this.where = '', this.soon = false});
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
  bool get follows => !signIn && !soon;

  /// The page of [handle]'s account, or null where a username alone does not make an address (Discord).
  String? profile(String handle) => switch (id) {
        'telegram' => 'https://t.me/$handle',
        'x' => 'https://x.com/$handle',
        'bluesky' => 'https://bsky.app/profile/$handle',
        'github' => 'https://github.com/$handle',
        'mastodon' => handle.contains('@') ? 'https://${handle.split('@')[1]}/@${handle.split('@')[0]}' : null,
        _ => null,
      };
}

/// Every network the app knows, in the order they are listed.
const networks = [
  Network('discord', 'Discord', 'indigo', 'D', signIn: true),
  Network('telegram', 'Telegram', 'cyan', 'T', signIn: true),
  Network('x', 'X', 'graphite', 'X', signIn: true),
  Network('bluesky', 'Bluesky', 'blue', 'B', signIn: false, example: 'you.bsky.social', where: 'your Bluesky bio (Edit profile › Description)', soon: true),
  Network('mastodon', 'Mastodon', 'purple', 'M', signIn: false, example: 'you@mastodon.social', where: 'your Mastodon bio, or one of its profile fields (Edit profile)', soon: true),
  Network('github', 'GitHub', 'slate', 'G', signIn: false, where: 'your GitHub bio (Edit profile › Bio)', soon: true),
];

/// The networks that can be linked and watched for now.
List<Network> get openNetworks => [for (final n in networks) if (!n.soon) n];

/// The network with [id]; the first of [networks] where there is none, so a caller always has one to draw.
Network networkOf(String id) => networks.firstWhere((n) => n.id == id, orElse: () => networks.first);


/// A handle as it is compared: no "@" in front, no spaces around, lower case (the server's `Handles.tidy`).
String tidyHandle(String handle) {
  var h = handle.trim().toLowerCase();
  while (h.startsWith('@')) {
    h = h.substring(1);
  }
  return h;
}

// A plain username; and a domain name, which a Bluesky handle and a Mastodon handle's server are.
final _plain = RegExp(r'^[a-z0-9._-]{1,64}$');
final _host = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*\.[a-z]{2,24}$');

/// Whether [handle] (tidied) could be one on [network].
bool handleFits(String network, String handle) {
  switch (network) {
    case 'mastodon':
      final at = handle.indexOf('@');
      return at > 0 && _plain.hasMatch(handle.substring(0, at)) && _host.hasMatch(handle.substring(at + 1));
    case 'bluesky':
      return _host.hasMatch(handle);
    default:
      return _plain.hasMatch(handle);
  }
}

/// A phone number as it is compared and texted: "+", the country's code, the digits. Ten digits, or eleven that
/// start with 1, are read as a North American number. Empty where what was typed holds anything a number does not
/// (the server's `Handles.tidyNumber`; test/me/me_test.dart holds the two to the same answer).
String tidyNumber(String typed) {
  final t = typed.trim();
  if (!RegExp(r'^\+?[0-9 ().\-]+$').hasMatch(t)) return '';
  final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
  if (t.startsWith('+')) return '+$digits';
  if (digits.length == 10) return '+1$digits';
  if (digits.length == 11 && digits.startsWith('1')) return '+$digits';
  return digits;
}

// "+" and 8 to 15 digits; a North American one is "+1" and ten digits, the first of them 2 to 9.
final _number = RegExp(r'^\+[1-9][0-9]{7,14}$');
final _northAmerican = RegExp(r'^\+1[2-9][0-9]{9}$');

/// Whether [number] (tidied) is a whole phone number.
bool numberFits(String number) => _number.hasMatch(number) && (!number.startsWith('+1') || _northAmerican.hasMatch(number));

/// A tidied number as it is read: "+1 (555) 010-0199" for a North American one, as it is for any other.
String showNumber(String number) =>
    _northAmerican.hasMatch(number) ? '+1 (${number.substring(2, 5)}) ${number.substring(5, 8)}-${number.substring(8)}' : number;

/// The code in a text, where the text is the one asked for with [Me.textCode]: a sign-in code in a text that names
/// the app. Another company's code that arrives meanwhile is not read as ours, so it never leaves the phone.
///
/// The text is the texting service's, which names the app as its own settings there say (services/relay/lib/texts.dart): Uplink
/// once that is changed, Ghost Messaging until then and from a relay someone else runs. Either is ours.
String? ownCodeIn(String text) {
  final words = text.toLowerCase();
  return words.contains('uplink') || words.contains('ghost') ? signInCode(text) : null;
}

/// What a handle is kept and watched by on the server: a hash, so its lists name nobody (the server's
/// `Handles.keyOf`; services/relay/test/handles_test.dart holds the two to the same answer).
String handleKey(String network, String handle) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('ghost-handle v1|$network|${tidyHandle(handle)}')));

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
  MeError(this.message, {this.code});
  final String message;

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

  /// A fresh one, for a test.
  @visibleForTesting
  factory Me.forTest() => Me._();

  // What [start] was given: where things are kept, which relay the app is on now, and how to ask for it to be kept
  // connected.
  MeStore? _app;
  HubCarrier? Function()? _hubNow;
  void Function(bool yes)? _needHub;

  /// Settings › Me has been opened since the app started: the server is said hello to as soon as it can be.
  bool _woken = false;

  // The relay being spoken to, and what listens to it ([_attach]).
  HubCarrier? _hub;
  StreamSubscription<Map<String, dynamic>>? _sub;
  VoidCallback? _stateListener;

  /// network -> handle, for the accounts proved; and "phone" -> this phone's number, once a code texted to it
  /// came back ([textCode], [tryCode]).
  Map<String, String> links = {};

  /// This phone's number, where it has been shown to be: nobody is told it, listed or not.
  String? get number => links['phone'];

  /// The accounts linked: every link but the number.
  Map<String, String> get accounts => {
        for (final e in links.entries)
          if (e.key != 'phone') e.key: e.value,
      };

  /// Whether the server we are connected to can text a number its code.
  bool get texts => ways['phone'] == 'text';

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
  int get unseen => joined.where((j) => !j.seen).length;

  /// Whether anything has ever been said to the server about this install: only then is it spoken to as the app opens.
  bool get _inUse => links.isNotEmpty || watch.isNotEmpty || listed || (_app?.flag('me_used', fallback: false) ?? false);

  /// Answers being waited for ([_ask]), by the answer's `dir` and its network: "linked:discord", "claim:".
  final Map<String, Completer<Map<String, dynamic>>> _waiting = {};

  /// Networks unlinked while the server could not be told.
  Set<String> get _dropped => (_app?.choice('me_dropped', '') ?? '').split(',').where((p) => p.isNotEmpty).toSet();

  // --- kept on the phone --------------------------------------------------------------------------------------------

  /// Reads what is kept on the phone. Where something can't be read, what was read before it stands.
  void _read() {
    final app = _app;
    if (app == null) return;
    try {
      links = (jsonDecode(app.choice('me_links', '{}')) as Map).cast<String, String>();
      // A number verified before the phone was told it (the separate "Your number" setting is gone).
      _tellPhoneItsNumber();
      watch = [for (final w in jsonDecode(app.choice('me_watch', '[]')) as List) Watched((w as String).substring(0, w.indexOf(':')), w.substring(w.indexOf(':') + 1))];
      joined = [for (final j in jsonDecode(app.choice('me_joined', '[]')) as List) Joined((j as Map)['p'] as String, j['h'] as String, DateTime.fromMillisecondsSinceEpoch(j['at'] as int), seen: j['seen'] == true)];
      listed = app.flag('me_listed', fallback: false);
    } catch (_) {}
  }

  /// Keeps the links, the watch list, who joined and the switch on the phone, and tells listeners.
  void _write() {
    final app = _app;
    if (app == null) return;
    app.set('me_links', jsonEncode(links));
    app.set('me_watch', jsonEncode([for (final w in watch) w.id]));
    app.set('me_joined', jsonEncode([for (final j in joined) {'p': j.network, 'h': j.handle, 'at': j.at.millisecondsSinceEpoch, 'seen': j.seen}]));
    app.setFlag('me_listed', listed);
    _tellPhoneItsNumber();
    notifyListeners();
  }

  /// The verified number is this phone's own: told to Android's side, which leaves it out of a group picture
  /// message's people where Android itself doesn't know the phone's number. Only on the phone; once for each number.
  String? _toldNumber;
  void _tellPhoneItsNumber() {
    final n = number;
    if (n == null || n == _toldNumber || kIsWeb || !PlatformInfo.isAndroid || Sms.remote) return;
    _toldNumber = n;
    unawaited(Sms.instance.setOwnNumber(n).catchError((_) {}));
  }

  // --- the server ----------------------------------------------------------------------------------------------------

  /// Follows the app's routes: whichever relay server the app is connected to is the one spoken to. [routes] says
  /// when that may have changed, and [hub] which it is now (the app: its routes, lib/net/net.dart, and their hub).
  /// [needHub] is told whether the relay server must be kept connected for this (the app: Net.want): from the
  /// start where anything has ever been said to it, and from the moment Settings › Me is opened.
  Future<void> start(MeStore app, Listenable routes, HubCarrier? Function() hub, {void Function(bool yes)? needHub}) async {
    _app = app;
    // How this person chose to be shown, from the first hello on (GMFB-34).
    Net.instance.setMode(presenceMode);
    _hubNow = hub;
    _needHub = needHub;
    _read();
    // Woken before it started (the first page, lib/standalone/welcome.dart, drawn as a new install starts).
    if (_inUse || _woken) _needHub?.call(true);
    routes.addListener(_attach);
    _attach();
    notifyListeners();
  }

  /// Moves to the relay the app is on now: listens to what it says of handles, says hello each time it comes up
  /// (where this install speaks to the server at all), and is not [ready] while it is down.
  void _attach() {
    final hub = _hubNow?.call();
    if (identical(hub, _hub)) return;
    _sub?.cancel();
    if (_stateListener != null) _hub?.state.removeListener(_stateListener!);
    _resetRequests();
    _hub = hub;
    ready = false;
    if (hub == null) return;
    _sub = hub.handles.listen(_heard);
    void changed() {
      if (hub.state.value == CarrierState.up) {
        if (_inUse || _woken) _hello();
      } else {
        _resetRequests();
        if (!ready) return;
        ready = false;
        notifyListeners();
      }
    }

    _stateListener = changed;
    hub.state.addListener(changed);
    changed();
  }

  /// Says hello, with this install's own username, so the relay can name it (services/relay/lib/handles.dart `_shown`: taken
  /// only where it is the one this install holds).
  void _hello() => _hub?.sayHandles({'dir': 'hello', 'sync': 2, if (username != null) 'name': username});

  /// Speaks to the server for the first time, where nothing has been before (the Me page as it opens).
  void wake() {
    _woken = true;
    // The relay server is dialled from now on, where it was not (nothing else here needed it).
    _needHub?.call(true);
    if (ready || _hub == null) return;
    _hello();
  }

  /// Whether the relay server is connected now.
  bool get reachable => _hub != null && _hub!.state.value == CarrierState.up;

  /// What the relay says, by its `dir`: an answer goes to whoever waits for it ([_waiting]); the rest change what is
  /// kept here.
  bool syncV2 = false;
  int _rid = 0, _generation = 0;
  int get syncGeneration => _generation;
  final _wireCache = <String, Map<String, dynamic>>{};
  final _hints = <int>{};
  Timer? _refresh;
  void Function()? onPortableSync;

  /// Told when the record that lib/account/shared_choices.dart keeps may have changed, and as the relay is reached.
  void Function()? onSharedChoices;

  /// Reads that record now: whether this device's choices are the account's as it stands, or there is no account to ask.
  Future<bool> Function()? readShared;

  void _resetRequests() {
    _generation++;
    _refresh?.cancel();
    _refresh = null;
    _hints.clear();
    _wireCache.clear();
    _curlReading = null;
    _readingReferral = null;
    syncV2 = false;
    for (final c in _waiting.values.toList()) {
      if (!c.isCompleted) c.completeError(MeError('The relay connection changed.'));
    }
    _waiting.clear();
  }

  void _heard(Map<String, dynamic> m) {
    if (m['rid'] is int) {
      final reply = _waiting.remove('sync:#${m['rid']}');
      if (reply == null) return;
      if (m['dir'] == 'err') {
        reply.completeError(MeError(m['err'] as String? ?? 'Sync failed.', code: m['code'] as String?));
      } else {
        reply.complete(m);
      }
      return;
    }
    if (m['dir'] == 'sync-changed') {
      final index = m['index'];
      if (index is! int || index < 0 || index > 7) return;
      _hints.add(index);
      _refresh ??= Timer(const Duration(milliseconds: 300), () {
        _refresh = null;
        final updates = {..._hints};
        _hints.clear();
        if (updates.contains(0)) unawaited(KeptLists.instance.pull().catchError((Object _) => false));
        if (updates.contains(1)) {
          unawaited(KeptLists.instance.syncLinks());
          // Telegram may have come to be wanted on this phone by what was switched on.
          unawaited(PluginSync.instance.sync().then((_) => TelegramApproval.instance?.read()));
          unawaited(CurlSync.instance.pull());
          unawaited(syncOwnWords());
        }
        if (updates.any((i) => i >= 2)) {
          onPortableSync?.call();
          onSharedChoices?.call();
        }
      });
      return;
    }
    final network = m['p'] as String?;
    switch (m['dir']) {
      case 'hello':
        syncV2 = m['sync'] == 2;
        if (syncV2) {
          onPortableSync?.call();
          onSharedChoices?.call();
        }
        ways = (m['ways'] as Map? ?? const {}).cast<String, String>();
        ready = true;
        _takeSouls(m);
        final syncing = Future.wait<void>([
          KeptLists.instance.syncLinks(),
          KeptLists.instance.pull().then<void>((_) {}),
          CurlSync.instance.pull(),
          PluginSync.instance.sync().then((_) => TelegramApproval.instance?.read()),
        ]).then<void>((_) {}, onError: (Object error) {
          debugPrint('Account sync will retry on reconnect: $error');
        });
        if (!_firstSync.isCompleted) _firstSync.complete(syncing);
        // The server is the word on what is linked there; the phone is the word on which handle each is.
        final there = {for (final l in (m['links'] as List? ?? const [])) (l as Map)['p'] as String: l['k'] as String?};
        links.removeWhere((p, h) => there[p] != handleKey(p, h));
        // Upgrade a hash-only link only after the relay confirmed this
        // identity's exact phone hash, and never for a pending unlink.
        final verified = links['phone'];
        if (m['needPhoneRoute'] == true && verified != null && !_dropped.contains('phone')) {
          _hub?.sayHandles({'dir': 'phone-route', 'number': verified});
        }
        for (final p in _dropped) {
          _hub?.sayHandles({'dir': 'unlink', 'p': p});
        }
        if (_dropped.isNotEmpty) _app?.set('me_dropped', '');
        if ((m['listed'] == true) != listed) unawaited(_agreeListed(m['listed'] == true));
        // The whole list again, in case the server was started afresh: said twice, a handle is watched once.
        final keys = [for (final w in watch) w.key];
        for (var i = 0; i < keys.length; i += 400) {
          _hub?.sayHandles({'dir': 'watch', 'add': keys.sublist(i, i + 400 > keys.length ? keys.length : i + 400)});
        }
        _write();
        // Greeted by another relay than the last (Settings › Routes › Relay server): this install's username there.
        unawaited(_relayGreeted(_hub?.url ?? ''));
        // A username held a week goes on Monad, signed by this install's key (lib/me/name_chain.dart).
        unawaited(_toChain().catchError((_) {}));
        // On another of Uplink's relays: the account's Stardust is the box's, asked of it.
        if (soulsElsewhere) unawaited(soulsFromBox());
      case 'souls' when soulsElsewhere:
        // This relay's own count, not the account's: the box's is asked for instead (soulsFromBox).
        _waiting.remove('souls:')?.complete(m);
        unawaited(soulsFromBox());
      case 'souls-gifts' when soulsElsewhere:
        break;
      case 'souls':
        _takeLocked(m['locked']);
        _takeChain(m['chain']);
        _takeSouls(m);
        final got = m['got'];
        final id = m['gift'] is String ? m['gift'] as String : null;
        if (got is int && got != 0) _gave([SoulsGift(got, '${m['why'] ?? ''}'.trim(), id: id)]);
        final badge = m['badge'];
        if (badge is String && badge.isNotEmpty) _gave([SoulsGift(0, '', badge: badge, id: id)]);
        _waiting.remove('souls:')?.complete(m);
      case 'souls-gifts':
        // Given while this app was away (or shown nowhere yet): said at every hello until shown (services/relay/lib/handles.dart).
        _takeSouls(m);
        _gave([
          for (final g in (m['list'] as List? ?? const []))
            if (g is Map && g['g'] is String && (g['souls'] is int && g['souls'] != 0 || g['badge'] is String))
              SoulsGift(g['souls'] is int ? g['souls'] as int : 0, '${g['why'] ?? ''}'.trim(), badge: g['badge'] as String?, id: g['g'] as String, away: true),
        ]);
      case 'shop-buy':
        _waiting.remove('shop-buy:')?.complete(m);
      case 'stardust-spent':
        // A spend or a send by signature, final or failed on the chain (lib/stardust/stardust_v2.dart follows it).
        stardustSpent.add(m);
      case 'referral':
        _waiting.remove('referral:')?.complete(m);
      case 'admin':
        _waiting.remove('${m['dir']}:')?.complete(m);
      case 'whois':
        // To the lookup of the name it names, and nobody else's ([whois]); never one asked of another relay (`at`:
        // lib/net/homes.dart's; found in the review of relays that talk, 2026-11-23).
        final name = m['name'];
        if (name is String && m['at'] == null) _waiting.remove(_lookingFor(name))?.complete(m);
      case 'link':
      case 'proof':
      case 'text':
      case 'follows':
      case 'unlinked':
      case 'forgotten':
      case 'claim':
      case 'badges':
      case 'released':
      case 'keep':
      case 'kept':
      // The account's synced blob (the extension's cURL entries and the plugin list: lib/inbox/curl_sync.dart,
      // lib/plugins/plugin_sync.dart). Without these the relay's answer reached nobody, so [curlKept] and [curlKeep]
      // timed out every time and no device ever read or wrote what the extension synced.
      case 'curl-keep':
      case 'curl-kept':
      case 'name':
        _waiting.remove('${m['dir']}:${network ?? ''}')?.complete(m);
      case 'release':
        // The relay refusing to let a name go (one on Monad, without its holder's release signature): answers whoever
        // waits for "released".
        _waiting.remove('released:')?.complete(m);
      case 'name-chain':
        // The answer to putting the name on Monad (`ok`), or how it went since (`state`).
        if (m.containsKey('ok')) {
          _waiting.remove('name-chain:')?.complete(m);
        } else {
          final state = m['state'];
          if (state == 'done' && m['op'] != 'release') _setChain('on');
          if (state == 'done' && m['op'] == 'release') _setChain('');
          if (state == 'failed') _setChain('failed');
        }
      case 'linked':
        if (network != null && m['handle'] is String) {
          final fresh = links[network] == null;
          links[network] = m['handle'] as String;
          _app?.setFlag('me_used', true);
          _write();
          // An account linked or the number verified turns "Tell friends I'm here" on, unless the
          // person has switched it off themselves, which stands.
          if (fresh && !listed && !(_app?.flag('me_listed_chosen', fallback: false) ?? false)) _list(true);
        }
        _waiting.remove('linked:${network ?? ''}')?.complete(m);
      case 'listed':
        listed = m['on'] == true;
        _write();
      case 'joined':
        final keys = (m['list'] as List? ?? const []).cast<String>().toSet();
        var changed = false;
        for (final w in watch) {
          if (!keys.contains(w.key) || joined.any((j) => j.network == w.network && j.handle == w.handle)) continue;
          joined.insert(0, Joined(w.network, w.handle, DateTime.now()));
          changed = true;
        }
        if (changed) _write();
      case 'err':
        final about = m['about'] as String?;
        // An error about a name asked of another relay is lib/net/homes.dart's.
        if (about == 'whois' && m['at'] != null) break;
        final error = MeError((m['err'] as String?) ?? 'That did not work.', code: m['code'] as String?);
        // A check that fails, or a code that is not the one sent, answers whoever waits for "linked". A lookup's refusal
        // names no name: it is the one lookup in flight's, lookups going one at a time ([whois]).
        for (final key in [
          '$about:${network ?? ''}',
          if (about == 'check' || about == 'code') 'linked:${network ?? ''}',
          if (about == 'whois') ...[for (final k in _waiting.keys) if (k.startsWith(_lookingFor(''))) k],
        ]) {
          final c = _waiting.remove(key);
          if (c != null && !c.isCompleted) c.completeError(error);
        }
    }
    notifyListeners();
  }

  /// Who is asked in place of the relay server: the phone, on a paired computer ([followPhone]); or a stand-in where a
  /// page is drawn with no server (test/me/number_screen_test.dart). Its answer, or its [MeError].
  Future<Map<String, dynamic>> Function(Map<String, Object?> what)? asking;

  /// Why the phone could not be asked, on a computer ([followPhone]); null once it answered.
  String? phoneSaid;

  /// On a paired computer: makes [phone] who is asked ([asking]; Sms.me) and reads how things stand there, so
  /// Settings › Me is as the phone has it and the number is verified through the phone. The computer has no
  /// conversation with the relay server of its own; the phone's install is the one a number belongs to, so the code
  /// is texted to it and checked as its.
  Future<void> followPhone(Future<Map<String, dynamic>> Function(Map<String, Object?> what) phone) async {
    asking = (what) async {
      try {
        return await phone(what);
      } on MeError {
        rethrow;
      } catch (e) {
        throw MeError(_words(e));
      }
    };
    try {
      final s = await phone({'dir': 'state'});
      ways = (s['ways'] as Map? ?? const {}).cast<String, String>();
      links = (s['links'] as Map? ?? const {}).cast<String, String>();
      if (s['listed'] is bool) listed = s['listed'] as bool;
      ready = s['ready'] == true;
      phoneSaid = ready ? null : 'Your phone can\'t reach the relay server right now.';
    } catch (e) {
      ready = false;
      phoneSaid = e is MeError ? e.message : _words(e);
    }
    notifyListeners();
  }

  /// An error's words as a person reads them: a phone's refusal comes as "PlatformException(failed, words, …)".
  static String _words(Object e) {
    final m = RegExp(r'^PlatformException\([^,]*, (.*?), .*\)$', dotAll: true).firstMatch('$e');
    return m?.group(1) ?? '$e';
  }

  /// On the phone: what a paired computer asks of Settings › Me ([followPhone] there). How things stand, and the
  /// number's verification, and "Tell friends I'm here"; nothing else (a computer does not link accounts or change
  /// the watch list).
  Future<Object?> forComputer(Map<String, Object?> args) async {
    final what = (args['what'] as Map?)?.cast<String, Object?>() ?? args;
    switch (what['dir']) {
      case 'state':
        if (!ready) {
          wake();
          for (var i = 0; i < 50 && !ready && reachable; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        return {'ready': ready, 'ways': ways, 'links': links, 'listed': listed};
      case 'listed':
        setListed(what['on'] == true);
        return {'dir': 'listed', 'on': listed};
      case 'text':
        return {'dir': 'text', 'p': 'phone', 'handle': await textCode('${what['handle']}')};
      case 'code':
        await tryCode('${what['handle']}', '${what['code']}');
        return {'dir': 'linked', 'p': 'phone', 'handle': tidyNumber('${what['handle']}')};
      case 'unlink' when what['p'] == 'phone':
        await unlink('phone');
        return {'dir': 'unlinked', 'p': 'phone'};
      case 'invite-leave':
        // The copies of a computer's text invites, left by the phone that sent the texts: signed with the phone's key
        // and over its connection, which the relay knows by its verified number (lib/invites/text_invites.dart).
        final invite = WaitingInvite.fromJson(what['invite']);
        final who = what['who'];
        if (invite == null || who is! List || who.length > 200) throw MeError('That is not an invite.');
        return {'left': await TextInvites().leave([for (final n in who) if (n is String) TextInvitee('', n)], invite)};
    }
    throw MeError('The phone does not do that for a computer.');
  }

  /// Asks the relay server [what] and waits for its answer of kind [answer], in the waiting slot [key] (by default the
  /// answer's kind and the network it is about).
  Future<Map<String, dynamic>> _ask(Map<String, Object?> what, String answer, {Duration wait = const Duration(seconds: 25), String? key}) {
    final stand = asking;
    if (stand != null) return stand(what);
    final hub = _hub;
    key ??= '$answer:${what['p'] ?? ''}';
    if (_waiting.containsKey(key)) return Future.error(MeError('A request of this kind is already pending.', code: 'busy'));
    if (hub == null || !hub.sayHandles(what)) return Future.error(MeError('The relay server is unavailable.'));
    _app?.setFlag('me_used', true);
    final done = _waiting[key] = Completer<Map<String, dynamic>>();
    return done.future.timeout(wait, onTimeout: () {
      if (identical(_waiting[key], done)) _waiting.remove(key);
      throw MeError('The relay server did not answer.');
    });
  }

  Future<Map<String, dynamic>> _record(String dir, {int? slot, String? blob, String? base}) async {
    final generation = _generation;
    final cacheKey = slot != null ? 'slot$slot' : dir.startsWith('curl') ? 'curl' : 'lists';
    final cached = _wireCache[cacheKey];
    final rid = syncV2 ? ++_rid : null;
    final m = await _ask({
      'dir': dir, 'v': 2, 'slot': ?slot, 'rid': ?rid,
      'blob': ?blob, 'base': ?base, if (blob != null) 'epoch': ?cached?['epoch'], if (blob == null && cached?['written'] != true) 'known': ?cached?['rev'],
    }, dir, key: rid == null ? null : 'sync:#$rid');
    if (generation != _generation || dir != m['dir']) throw MeError('Sync context changed.');
    if (m['unchanged'] == true) {
      if (cached == null || cached['rev'] != m['rev'] || cached['epoch'] != m['epoch']) {
        _wireCache.remove(cacheKey);
        throw MeError('Sync revision unavailable.');
      }
      return cached;
    }
    if (blob == null) {
      _wireCache[cacheKey] = m;
    } else {
      if (m['ok'] != true) throw MeError('Sync write failed.');
      _wireCache.remove(cacheKey);
    }
    return m;
  }

  /// Read a surviving satellite copy without disturbing the authoritative
  /// revision cache. Never return the satellite's provider sign-ins to a merger.
  Future<({String source, Map<String, Object?> value})?> edgeRead(int index) async {
    if (!syncV2) throw MeError('This relay needs a sync update.');
    final generation = _generation, rid = ++_rid;
    final m = await _ask({'dir': 'edge-read', 'index': index, 'rid': rid}, 'edge-read',
        key: 'sync:#$rid', wait: const Duration(seconds: 10));
    if (generation != _generation || m['dir'] != 'edge-read' || m['index'] != index) throw MeError('Sync context changed.');
    if (m['blob'] == null && m['rev'] == '0') return null;
    final key = index == 0 ? _keptKey : await _curlKey();
    if (key == null || generation != _generation) throw MeError('Account unavailable.');
    final clear = NetCrypto.open(index < 2 ? key : NetCrypto.derive(key, 'uplink sync slot v1 ${index - 2}'), base64Decode(m['blob'] as String));
    if (clear == null) throw MeError('The satellite record could not be opened.');
    final doc = (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
    if (doc['v'] != 1) throw MeError('Unsupported recovery record.');
    final value = index == 1 ? <String, Object?>{'v': 1, 'plugins': doc['plugins'], 'profile': doc['profile']} : doc;
    return (source: '${m['epoch'] as String}:${m['rev'] as String}', value: value);
  }

  /// Merge only versioned choices into a freshly opened home snapshot.
  /// The counter and all provider records belong to the authoritative store.
  Future<void> recoverChoices(Map<String, Object?> edge, {required bool plugins}) async {
    final generation = _generation;
    final home = await curlKept(strict: true);
    if (generation != _generation || (home != null && home['v'] != 1)) throw MeError('Sync context changed.');
    final next = <String, Object?>{'v': 1, 'entries': const <String, Object?>{}, ...?home};
    var changed = false;
    if (plugins && edge['plugins'] != null) {
      final section = home?['plugins'] as Map?;
      if (section != null && section['v'] != PluginSyncList.version) throw MeError('Unsupported plugin record.');
      final before = PluginSyncList.parse(section);
      final merged = PluginSyncList.merge(before, PluginSyncList.parse(edge['plugins']));
      if (!PluginSyncList.same(before, merged)) {
        next['plugins'] = {...?section, 'v': PluginSyncList.version,
          'list': {...?section?['list'] as Map?, ...PluginSyncList.encode(merged)['list'] as Map}};
        changed = true;
      }
    }
    final profile = home?['profile'] as Map?;
    final restored = <String, Object>{};
    for (final part in sealedParts) {
      final value = (edge['profile'] as Map?)?[part] as Map?;
      final at = value?['t'];
      if (part == 'callsign' && !_validVariation(value?['key'])) continue;
      if (value != null && at is int && at > ((profile?[part] as Map?)?['t'] as int? ?? 0) && at > ownAt(part)) {
        restored[part] = value;
      }
    }
    if (restored.isNotEmpty) {
      next['profile'] = {...?profile, ...restored};
      changed = true;
    }
    if (changed) await curlKeep(next, fromRead: true);
  }

  /// Separate sealed namespaces for portable choices. A legacy client cannot
  /// replace these values when updating an older whole-account document.
  Future<({String revision, String epoch, Map<String, Object?> value})> portableRead(int slot) async {
    if (!syncV2) throw MeError('This relay needs a sync update.');
    final generation = _generation;
    final key = await _curlKey();
    if (key == null || generation != _generation) throw MeError('Account unavailable.');
    final m = await _record('sync-read', slot: slot);
    if (m['durable'] != true) throw MeError('This relay only has temporary storage.', code: 'volatile');
    final rev = m['rev'] as String, epoch = m['epoch'] as String;
    if (m['blob'] == null && rev == '0') return (revision: rev, epoch: epoch, value: <String, Object?>{});
    final clear = NetCrypto.open(NetCrypto.derive(key, 'uplink sync slot v1 $slot'), base64Decode(m['blob'] as String));
    if (clear == null) throw MeError('This synced record could not be opened.');
    final data = (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
    if (data['v'] != 1) throw MeError('A newer app is required for these settings.');
    return (revision: rev, epoch: epoch, value: data);
  }

  Future<void> portableWrite(int slot, String revision, Map<String, Object?> value) async {
    if (!syncV2) throw MeError('This relay needs a sync update.');
    final generation = _generation;
    final key = await _curlKey();
    if (key == null || generation != _generation) throw MeError('Account unavailable.');
    final sealed = NetCrypto.seal(NetCrypto.derive(key, 'uplink sync slot v1 $slot'), utf8.encode(jsonEncode(value)));
    final result = await _record('sync-write', slot: slot, base: revision, blob: base64Encode(sealed));
    if (result['durable'] != true) throw MeError('This relay only has temporary storage.', code: 'volatile');
  }

  // --- what this install keeps on the relay for itself, sealed with a key made from its own private key, so the
  // relay holds what it can't
  // read

  /// The key the kept lists are sealed with: made once on this install and kept in its preferences (the install's
  /// own private key is in Android's keystore, which never hands it out). The relay knows the install by its key, so
  /// what it keeps is this install's, and is read back by it alone.
  Uint8List? get _keptKey {
    final app = _app;
    if (app == null || _hub == null) return null;
    var hex = app.choice('kept_key', '');
    if (hex.length != 64) {
      // Out of an account, and still under its name ([keptNotFor]): the lists kept at that name are the account's, and a
      // new key would put one its other devices can't open in their place.
      final me = Net.instance.id ?? _hub?.signer.id;
      if (me != null && app.choice(keptNotFor, '') == me) return null;
      // Nor on a computer that is its phone's identity and was handed no key: the lists at that name are the phone's.
      if (Sms.paired && app.choice('acct_address', '').isEmpty) return null;
      hex = NetCrypto.hex(NetCrypto.randomBytes(32));
      app.set('kept_key', hex);
    }
    return NetCrypto.derive(NetCrypto.unhex(hex), 'kept lists');
  }

  /// The key of the lists as this device has it, where it is known to open what the relay keeps; '' where it isn't.
  ///
  /// Each install made a key of its own, and the account's backup carries one only from whoever sealed it last. So two
  /// devices of an account could hold different ones, and the second could neither open the lists nor write them, and
  /// said nothing. The device whose key opens them now gives it to the others (lib/account/shared_parts.dart), as a
  /// phone does its computer (lib/friends/handover.dart).
  String get goodListsKey => _goodListsKey.isNotEmpty && _goodListsKey == _app?.choice('kept_key', '') ? _goodListsKey : '';
  String _goodListsKey = '';

  /// Whether what the relay keeps was found sealed with another key than this device's.
  bool get listsLocked => _listsLocked;
  bool _listsLocked = false;
  void _listsOpened(bool opened) {
    final was = goodListsKey;
    _listsLocked = !opened;
    _goodListsKey = opened ? _app?.choice('kept_key', '') ?? '' : '';
    if (goodListsKey != was) onListsKey?.call();
  }

  void Function()? onListsKey;

  /// Takes [hex], the key another device of the account opens the lists with. True where it is new here; one that is
  /// known to open them already is not given up for it.
  bool takeListsKey(String hex) {
    final app = _app;
    if (app == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) || goodListsKey.isNotEmpty || app.choice('kept_key', '') == hex) return false;
    app.keep(listsKeyBefore, app.choice('kept_key', ''));
    app.set('kept_key', hex);
    _listsLocked = false;
    return true;
  }

  /// The key the lists had here before another device's was taken ([takeListsKey]): given up for one that turns out to
  /// open nothing, it is this device's again ([kept]).
  static const listsKeyBefore = 'kept_key_before';

  /// Whose name this install spoke under as it left an account (Account._forgetHere): what the relay keeps at that name
  /// is the account's, and nothing is kept there from here until an account is signed in to, or the name is another.
  static const keptNotFor = 'kept_not_for';

  /// Keeps [what] on the relay for this install, sealed.
  Future<void> keep(Map<String, Object?> what) async {
    final key = _keptKey;
    if (key == null) throw MeError('The relay server can\'t be reached right now.');
    await _record('keep', base: _wireCache['lists']?['rev'] as String? ?? '0', blob: base64Encode(NetCrypto.seal(key, utf8.encode(jsonEncode(what)))));
    _listsOpened(true);
  }

  /// What this install kept on the relay, opened; null where nothing is kept or it can't be opened.
  Future<Map<String, Object?>?> kept({bool strict = false}) async {
    final key = _keptKey;
    if (key == null) {
      if (strict) throw MeError('List sync is unavailable.');
      return null;
    }
    final m = await _record('kept');
    final blob = m['blob'];
    if (blob is! String || blob.isEmpty) return null;
    var clear = NetCrypto.open(key, base64Decode(blob));
    final before = _app?.choice(listsKeyBefore, '') ?? '';
    if (clear == null && before.length == 64) {
      clear = NetCrypto.open(NetCrypto.derive(NetCrypto.unhex(before), 'kept lists'), base64Decode(blob));
      if (clear != null) _app?.set('kept_key', before);
    }
    _listsOpened(clear != null);
    if (strict && clear == null) throw MeError('The saved lists could not be opened.');
    return clear == null ? null : (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
  }

  Uint8List? _curlKeyCache;

  // Inbox sync and copies to our other devices often ask for the same
  // account at launch. Share only the in-flight work. Each caller still
  // reads the current credentials and derives its own purpose-specific key.
  ({List<String> words, Future<Uint8List> work})? _deriving;

  static Future<Uint8List> _readSeed(List<String> words) =>
      runAside(() => macAccountSeed(words) ?? AccountCrypto.seedOf(words));

  Future<Uint8List> _accountSeed(List<String> words) {
    final pending = _deriving;
    if (pending != null && listEquals(pending.words, words)) return pending.work;
    final work = _readSeed(words).whenComplete(() {
      if (identical(_deriving?.words, words)) _deriving = null;
    });
    _deriving = (words: words, work: work);
    return work;
  }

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
    if (typed == null || typed.trim().isEmpty) return null;
    final words = AccountCrypto.tidyWords(typed);
    if (!AccountCrypto.validWords(words)) return null;
    // Forgotten while the words were being read ([forgetCurlKey]): they are of before, and nothing is made of them.
    if (reads != _curlKeyReads) return null;
    final seed = await _accountSeed(words);
    // Or while they were stretched.
    if (reads != _curlKeyReads) return null;
    // Made meanwhile by another who asked: one is kept, and every asker given it.
    return _curlKeyCache ??= _curlFromSeed(seed);
  }

  /// The account blob's key for the account words [words] (tidied and valid): the one [_curlKey] keeps, on its own for
  /// a test of what is sealed with it (test/plugins/plugin_sync_test.dart).
  static Uint8List curlKeyOf(List<String> words) => _curlFromSeed(AccountCrypto.seedOf(words));
  static Uint8List _curlFromSeed(Uint8List seed) => AccountCrypto.hkdf(seed, 'ghost-account v1', 'ghost curl v1');

  /// Whether this device has the account's blob key and the relay to keep it on: an Uplink account is signed in to here.
  /// Plugin sync (lib/plugins/plugin_sync.dart) does nothing without it.
  Future<bool> curlReady() async => await _curlKey() != null;

  /// The key this account's devices seal the copies of their conversations to each other with (GMFB-21; Friends
  /// copyKind): from the account's words, as the blob's is, so every device signed in to the account has it and
  /// nobody else does. Null where no account is signed in to here. A page in a browser keeps no words, only this key,
  /// made from them as it signed in ([mineSecret], lib/account/account.dart); and so does a computer that is its
  /// phone's identity, handed the key by the phone (lib/friends/handover.dart).
  Future<Uint8List?> mineKey() async {
    final reads = _curlKeyReads;
    try {
      final typed = await Sms.instance.secretRead('account_words');
      if (typed == null || typed.trim().isEmpty) {
        final kept = await Sms.instance.secretRead(mineSecret);
        return reads == _curlKeyReads && kept != null && kept.length == 64 ? NetCrypto.unhex(kept) : null;
      }
      final words = AccountCrypto.tidyWords(typed);
      if (!AccountCrypto.validWords(words)) return null;
      if (reads != _curlKeyReads) return null;
      final seed = await _accountSeed(words);
      return reads == _curlKeyReads ? _mineFromSeed(seed) : null;
    } catch (_) {
      return null;
    }
  }

  /// [mineKey] for the account words [words], for a test.
  static Uint8List mineKeyOf(List<String> words) => _mineFromSeed(AccountCrypto.seedOf(words));
  static Uint8List _mineFromSeed(Uint8List seed) => AccountCrypto.hkdf(seed, 'ghost-account v1', 'ghost mine v1');

  /// Where a page in a browser keeps [mineKey] in the words' place. It can't be turned back into the words, and opens
  /// none of the account's other keys; but it opens the copies the account's devices pass each other of what is said
  /// with friends by username, both ways, for as long as the account lasts, since it never changes. Whoever takes it
  /// from a browser can read those copies as they pass through the relay.
  static const mineSecret = 'account_mine';

  /// Forgets the cached cURL key (on sign-out, when the account's words change).
  void forgetCurlKey() {
    _resetRequests();
    _curlKeyReads++;
    _deriving = null;
    _curlKeyCache = null;
  }

  // --- which copy of the account's blob is the newest (the extension's audit, 2026-12-11, finding L4) -------------
  //
  // The blob said nothing of which copy it was, so a relay could hand back an older one and nobody could tell: a
  // service the person stopped syncing came back, and their devices signed in to it again. Every copy written now
  // carries a whole number `n` in its JSON, one higher than the highest its writer has seen, and each device remembers
  // the highest it has seen for the account, in its own preferences: a copy under that is refused. The browser
  // extension does the same, with the same `n`.

  /// From when a blob without `n` is refused by a device that has seen one with it. Until then it is read as before:
  /// an Uplink before this one, or the extension before its own counter, makes a first blob without one.
  static final curlCounterNeededFrom = DateTime.utc(2027, 2, 1);

  /// The time, for [curlCounterNeededFrom]: a test's own.
  @visibleForTesting
  DateTime Function() curlNow = DateTime.now;

  /// Where this device keeps the highest `n` it has seen for the account whose blob key is [key]: by a name made from
  /// the key that says nothing of it, so another account signed in to here later starts from nothing.
  static String curlSeenName(List<int> key) => 'curl_n_${NetCrypto.hex(NetCrypto.derive(key, 'curl counter')).substring(0, 16)}';

  int _curlSeen(List<int> key) => int.tryParse(_app?.choice(curlSeenName(key), '') ?? '') ?? 0;

  /// Where this device keeps the relay it last saw a numbered copy at, for the same account: "nothing is kept" is
  /// refused only there ([curlKept]). The blob is a relay's own, so on a relay moved to (Settings › Routes › Relay
  /// server) nothing is kept yet, and that is true.
  static String curlSeenAtName(List<int> key) => '${curlSeenName(key)}_at';

  /// Kept without telling the whole app ([MeStoreKeep.keep]): the number goes up at every write of the account's record,
  /// this device's or another's, and only this file reads it (the sixth performance audit, lens-state4).
  void _curlSaw(List<int> key, int n) {
    if (n > _curlSeen(key)) _app?.keep(curlSeenName(key), '$n');
    final at = _hub?.roomsAt ?? _hub?.url ?? '';
    if (at.isNotEmpty && _app?.choice(curlSeenAtName(key), '') != at) _app?.keep(curlSeenAtName(key), at);
  }

  /// The relay in use answers that nothing is kept for the account, where this device has seen a numbered copy: no
  /// writer writes ([curlKept]), so nothing of this device's syncs. Said in Settings › Plugins (plugin_sync_row.dart),
  /// since the writers themselves fail quietly. False again once a copy is read there.
  final curlLost = ValueNotifier<bool>(false);

  /// Whether the relay in use is the one this device has seen a numbered copy at.
  bool _curlSeenHere(List<int> key) {
    final at = _hub?.roomsAt ?? _hub?.url ?? '';
    return at.isNotEmpty && _curlSeen(key) > 0 && _app?.choice(curlSeenAtName(key), '') == at;
  }

  /// The counter [whole] carries: a whole number above nothing; null where it carries none (or something else there).
  static int? curlCounterOf(Map<String, Object?> whole) {
    final n = whole['n'];
    return n is int && n > 0 ? n : null;
  }

  /// Keeps [what] (the synced cURL entries, the plugin list, the profile's words) on the relay for the account, sealed,
  /// with a counter one above the higher of [what]'s own and the highest this device has seen: whatever the caller
  /// read and wrote back, or made afresh, the copy it leaves is newer than any this device knows of.
  Future<void> curlKeep(Map<String, Object?> what, {bool fromRead = false}) async {
    final generation = _generation;
    final key = await _curlKey();
    if (generation != _generation) throw MeError('Sync context changed.');
    if (key == null) throw MeError('The relay server can\'t be reached right now.');
    final seen = _curlSeen(key), own = curlCounterOf(what) ?? 0;
    final n = (own > seen ? own : seen) + 1;
    if (!fromRead && own > 0 && _wireCache['curl'] == null) await curlKept(strict: true);
    if (generation != _generation) throw MeError('Sync context changed.');
    final cached = _wireCache['curl'];
    if (fromRead && (cached == null || cached['written'] == true || own != (cached['number'] ?? 0))) {
      throw MeError('The synced document changed.', code: 'conflict');
    }
    if (cached != null && cached['number'] != null && own != 0 && own < (cached['number'] as int)) {
      throw MeError('The synced document changed.', code: 'conflict');
    }
    final response = await _record('curl-keep', base: cached?['rev'] as String? ?? '0',
        blob: base64Encode(NetCrypto.seal(key, utf8.encode(jsonEncode({...what, 'n': n})))));
    if (generation != _generation) throw MeError('Sync context changed.');
    if (response['rev'] != null) _wireCache['curl'] = {'rev': response['rev'], 'epoch': response['epoch'], 'number': n, 'blob': null, 'written': true};
    // Only once the relay has answered: a write that never arrived must not make this device refuse the copy that
    // is still there.
    _curlSaw(key, n);
  }

  /// The reading of what the account keeps that is under way, shared by whoever asks meanwhile.
  Future<Map<String, dynamic>>? _curlReading;

  /// The synced cURL entries the account keeps on the relay, opened; null where none or it can't be opened.
  ///
  /// A copy older than one this device has seen (its `n` lower), or after [curlCounterNeededFrom] one with no `n` at
  /// all where this device has seen one, is one that can't be opened: nothing is taken from it.
  ///
  /// "Nothing is kept", from the relay this device has seen a numbered copy at, is not believed either (the
  /// extension's second audit, 2026-12-12, N7): taken for none, the next writer would replace the plugin list and the
  /// profile's words with nothing.
  ///
  /// [strict] throws (a MeError) where a blob is kept but can't be opened, rather than answering null: a reader that
  /// writes the blob back (plugin sync, which keeps its list beside the cURL entries) must not take an unreadable blob
  /// for an empty one and write over what it couldn't read.
  Future<Map<String, Object?>?> curlKept({bool strict = false}) async {
    final generation = _generation;
    final key = await _curlKey();
    if (generation != _generation) throw MeError('Sync context changed.');
    if (key == null) {
      if (strict) throw MeError('No Uplink account on this device.');
      return null;
    }
    // Two readers at one moment share one asking (GMFB-69): the sign-ins' sync and the plugins' sync both read this
    // at the relay's hello, on timers started a line apart and on coming back, and the second asking took the first's
    // place in the waiting slot, so the sign-ins' reading never had its answer and nothing synced was ever applied.
    final reading = _curlReading ??= _record('curl-kept');
    late final Map<String, dynamic> m;
    try {
      m = await reading;
      if (generation != _generation) throw MeError('Sync context changed.');
    } finally {
      if (identical(_curlReading, reading)) _curlReading = null;
    }
    final blob = m['blob'];
    if (blob is! String || blob.isEmpty) {
      curlLost.value = _curlSeenHere(key);
      if (strict && _curlSeenHere(key)) throw MeError('The relay says nothing is kept for the account, where this device has seen a copy.');
      return null;
    }
    curlLost.value = false;
    Map<String, Object?>? opened;
    try {
      final clear = NetCrypto.open(key, base64Decode(blob));
      if (clear != null) opened = (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
    } catch (_) {}
    if (opened != null) {
      final seen = _curlSeen(key), n = curlCounterOf(opened);
      m['number'] = n ?? 0;
      final old = n != null ? n < seen : seen > 0 && !curlNow().isBefore(curlCounterNeededFrom);
      if (old) {
        if (strict) throw MeError('What the account keeps is older than what this device has seen.');
        return null;
      }
      if (n != null) _curlSaw(key, n);
    }
    if (opened == null && strict) throw MeError('What the account keeps couldn\'t be opened.');
    return opened;
  }

  // --- a username

  /// This install's username on the relay server, as the person typed it; null where none is claimed.
  /// Whether this install's own record is loaded ([start]): nothing is known of its username before.
  bool get started => _app != null;

  String? get username {
    final u = _app?.choice('me_username', '') ?? '';
    return u.isEmpty ? null : u;
  }

  /// The introduction is per local account, independent of renaming or
  /// regenerating a callsign. Merely building a profile tile does not count.
  bool hasSeenCallsign(String owner) => _app?.flag('me_callsign_seen_$owner', fallback: false) ?? false;

  void markCallsignSeen(String owner) {
    if (owner.isNotEmpty && !hasSeenCallsign(owner)) _app?.keep('me_callsign_seen_$owner', 'on');
  }

  /// A signed-in account keeps its original melody across handle changes.
  String get callsignOwner {
    final account = _app?.choice('acct_address', '') ?? '';
    return account.isEmpty ? username ?? '' : account.toLowerCase();
  }

  static final _variation = RegExp(r'^orbit-[0-9]{1,10}$');
  static bool _validVariation(Object? key) => key is String && (key.isEmpty || _variation.hasMatch(key));

  String _savedSign(String owner) {
    final saved = _app?.choice('me_callsign_$owner', '') ?? '';
    return _validVariation(saved) ? saved : '';
  }

  String callsignKey(String owner) {
    final saved = _savedSign(owner);
    return saved.isEmpty ? owner : saved;
  }

  void setCallsignKey(String owner, String key) {
    if (owner.isEmpty || owner != callsignOwner || key.isEmpty || _app == null || callsignKey(owner) == key) return;
    final variation = key == owner ? '' : key;
    if (!_validVariation(variation)) return;
    _app!.keep('me_callsign_$owner', variation);
    _changedHere('callsign');
    notifyListeners();
  }

  /// What friends see: a name to show and a line about you, kept on the phone and sent to friends, never to the
  /// server.
  String get displayName => _app?.choice('me_display', '') ?? '';

  /// The name this person goes by to others: their display name, else their username, never with an "@" ([bareName]);
  /// '' where they have neither.
  String get shownName => displayName.isNotEmpty ? bareName(displayName) : bareName(username ?? '');

  /// The line about this person on their profile; '' for none.
  String get bio => _app?.choice('me_bio', '') ?? '';

  /// This person's picture: a square base64 PNG (lib/me/pictures.dart), sent to friends with the name and line, and
  /// to those in a space who look at their profile; '' for none.
  ///
  /// This is the small one (at most [ProfilePictures.oldMost]), which builds from before 0.10.4 are sent and a space's
  /// greeting names; [pictureSharp] is the one shown.
  String get picture => _app?.choice('me_picture', '') ?? '';

  /// The picture as it is shown, here and to those on 0.10.4 or later: [picture] where there is no sharper one.
  String get pictureSharp {
    final sharp = _app?.choice('me_picture_sharp', '') ?? '';
    return sharp.isNotEmpty && picture.isNotEmpty ? sharp : picture;
  }

  /// The picture as this person's own screens draw it: the larger one kept on this device alone where there is one
  /// ([ProfilePicture.full]; never sent), else [pictureSharp].
  String get pictureOwn {
    final full = _app?.choice('me_picture_full', '') ?? '';
    return full.isNotEmpty && picture.isNotEmpty ? full : pictureSharp;
  }

  /// Sets this person's picture (lib/me/picture_make.dart), or takes it away (null). The one it takes the place of is
  /// kept among [picturesPast], to go back to.
  void setPicture(ProfilePicture? p) {
    final was = pictureOwn;
    final sharp = p == null || p.sharp.length > ProfilePictures.most ? '' : p.sharp;
    final small = p == null ? '' : (p.small.isNotEmpty && p.small.length <= ProfilePictures.oldMost ? p.small : (sharp.length <= ProfilePictures.oldMost ? sharp : ''));
    _app?.set('me_picture', sharp.isEmpty ? '' : small);
    _app?.set('me_picture_sharp', small.isEmpty ? '' : sharp);
    _app?.set('me_picture_full', small.isEmpty || p == null || p.full.length > ProfilePictures.fullMost ? '' : p.full);
    final now = pictureOwn;
    _keepPast([if (was.isNotEmpty && was != now) was, ...picturesPast.where((x) => x != was && x != now)]);
    if (was != now) _changedHere('picture');
    notifyListeners();
  }

  /// The pictures this person had before, the newest first, [pastMost] at most: each as it was kept for their own
  /// screens, square base64. Kept on this device alone. One is gone back to by making it a picture again
  /// ([profilePictureOf]) and [setPicture].
  List<String> get picturesPast {
    final kept = _app?.choice('me_picture_past', '') ?? '';
    if (kept.isEmpty) return const [];
    try {
      return [for (final x in jsonDecode(kept) as List) if (x is String && x.isNotEmpty) x];
    } catch (_) {
      return const [];
    }
  }

  static const pastMost = 6;

  void _keepPast(List<String> past) => _app?.set('me_picture_past', past.isEmpty ? '' : jsonEncode(past.take(pastMost).toList()));

  /// Forgets one of [picturesPast].
  void forgetPast(String picture) {
    _keepPast([for (final x in picturesPast) if (x != picture) x]);
    notifyListeners();
  }

  /// A short line saying how they are now ("Out walking", "🎧 heads down"), shown under their name everywhere they are
  /// seen: to friends, in spaces and circles. At most [statusMost] characters; '' for none.
  String get status => _app?.choice('me_status', '') ?? '';
  static const statusMost = 80;

  /// Whether friends are told this person's number and the accounts they linked, with their profile. Off until
  /// switched on: nobody is told the number otherwise.
  bool get shareLinks => _app?.flag('me_share_links', fallback: false) ?? false;
  void setShareLinks(bool on) {
    if (on != shareLinks) _changedHere('words');
    _app?.setFlag('me_share_links', on);
    notifyListeners();
  }

  /// Links this person typed for their profile (GMFB-34; lib/me/own_links.dart): a name and an https address each,
  /// [OwnLink.most] at most. Sent to friends with the profile, whose cards say "says" beside each: nothing checks them.
  List<OwnLink> get ownLinks {
    final kept = _app?.choice('me_own_links', '') ?? '';
    if (kept.isEmpty) return const [];
    try {
      return OwnLink.listOf(jsonDecode(kept)) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// Keeps [links] as this person's own, those that can be one ([OwnLink.listOf]).
  void setOwnLinks(List<OwnLink> links) {
    final good = OwnLink.listOf([for (final l in links) l.toJson()]) ?? const <OwnLink>[];
    final was = _app?.choice('me_own_links', '') ?? '';
    _app?.set('me_own_links', good.isEmpty ? '' : jsonEncode([for (final l in good) l.toJson()]));
    if (was != (_app?.choice('me_own_links', '') ?? '')) _changedHere('words');
    notifyListeners();
  }

  /// This person's own picture as their profile's banner (GMFB-34; lib/me/picture_make.dart, bannerPictureOf): a wide
  /// base64 JPEG of at most [ProfilePictures.bannerMost] characters, sent to friends with the profile; '' for none.
  /// The banner chosen among the ready-made ones ([cosmetics]) stays beside it: what a build from before draws, and
  /// what a space is told.
  String get banner => _app?.choice('me_banner', '') ?? '';

  /// Sets the banner picture, or takes it away (null, or one too long to send).
  void setBanner(String? picture) {
    final was = banner;
    _app?.set('me_banner', picture == null || picture.length > ProfilePictures.bannerMost ? '' : picture);
    if (was != banner) _changedHere('banner');
    notifyListeners();
  }

  /// How this person chose to be shown to friends and contacts (GMFB-34): 'online', 'away', 'busy' or 'invisible'.
  /// Online shows them as they are (away when the app is put away); Away always away; Busy a red mark, for everyone
  /// watching; Invisible as gone, though they can still write and be written to. Told to the hub (Net.setMode).
  String get presenceMode {
    final m = _app?.choice('me_presence', 'online') ?? 'online';
    return presenceModes.contains(m) ? m : 'online';
  }

  static const presenceModes = ['online', 'away', 'busy', 'invisible'];

  /// The person chose how they are shown: kept with the app's choices and told to the routes. Nothing for a word
  /// that is not one of [presenceModes].
  void setPresenceMode(String mode) {
    if (!presenceModes.contains(mode)) return;
    _app?.set('me_presence', mode);
    Net.instance.setMode(mode);
    notifyListeners();
  }

  /// What this person's profile wears (lib/me/cosmetics.dart; GMFB-34): its decoration, border, banner, name effect
  /// and profile effect, sent to friends with the profile and to spaces with a greeting.
  Cosmetics get cosmetics {
    final kept = _app?.choice('me_cosmetics', '') ?? '';
    if (kept.isEmpty) return Cosmetics.none;
    try {
      return Cosmetics.fromJson(jsonDecode(kept)) ?? Cosmetics.none;
    } catch (_) {
      return Cosmetics.none;
    }
  }

  /// What this person chose about [piece] (the Galaxy nameplate's wings and frame): an option for each of its choices,
  /// kept as `me_choice_<id>` while it is worn or not; each choice's first where nothing it still offers was kept.
  List<String> choicesFor(Cosmetic piece) {
    final kept = (_app?.choice('me_choice_${piece.id}', '') ?? '').split(',');
    return [
      for (var i = 0; i < piece.choices.length; i++)
        i < kept.length && piece.choices[i].options.any((o) => o.$1 == kept[i]) ? kept[i] : piece.choices[i].options.first.$1,
    ];
  }

  /// Keeps [picked] as what this person chose about [piece] ([choicesFor]); the account's other devices are told, as
  /// what the profile wears is.
  void setChoicesFor(Cosmetic piece, List<String> picked) {
    final was = _app?.choice('me_choice_${piece.id}', '') ?? '';
    _app?.set('me_choice_${piece.id}', picked.join(','));
    if (was != picked.join(',')) _changedHere('words');
    notifyListeners();
  }

  /// What was chosen about each piece that has choices ([choicesFor]), as kept: `{id: "wings,frame"}`, none where
  /// nothing was chosen.
  Map<String, String> get _choicesKept => {
        for (final piece in CosmeticCatalog.all)
          if (piece.choices.isNotEmpty && (_app?.choice('me_choice_${piece.id}', '') ?? '').isNotEmpty) piece.id: _app!.choice('me_choice_${piece.id}', ''),
      };

  /// The id [piece] is worn as by this person: at the highest level of it they have, as they chose it ([choicesFor]);
  /// a piece with neither levels nor choices is worn as its own id.
  String wornIdOf(Cosmetic piece) {
    if (piece.levels.isEmpty && piece.choices.isEmpty) return piece.id;
    final level = piece.levelIn(held);
    return piece.wornId(level: level < 1 ? 1 : level, picked: choicesFor(piece));
  }

  /// Keeps what the profile wears (`me_cosmetics`; nothing kept for none).
  void setCosmetics(Cosmetics c) {
    final was = _app?.choice('me_cosmetics', '') ?? '';
    _app?.set('me_cosmetics', c.isEmpty ? '' : jsonEncode(c.toJson()));
    if (was != (_app?.choice('me_cosmetics', '') ?? '')) _changedHere('words');
    notifyListeners();
  }

  void setProfile({String? displayName, String? bio, String? picture, String? status}) {
    final words = [displayName, bio, status].any((x) => x != null) ? jsonEncode(_ownWords()) : null, pictureWas = pictureOwn;
    if (displayName != null) _app?.set('me_display', displayName.trim());
    if (bio != null) _app?.set('me_bio', bio.trim());
    if (picture != null) {
      _app?.set('me_picture', picture.length <= ProfilePictures.oldMost ? picture : '');
      _app?.set('me_picture_sharp', '');
      _app?.set('me_picture_full', '');
    }
    if (status != null) {
      final s = status.trim().replaceAll(RegExp(r'\s+'), ' ');
      _app?.set('me_status', String.fromCharCodes(s.runes.take(statusMost)));
    }
    if (words != null && words != jsonEncode(_ownWords())) _changedHere('words');
    if (picture != null && pictureWas != pictureOwn) _changedHere('picture');
    notifyListeners();
  }

  // --- this person's profile kept the same on each of the account's devices ------------------------------------------

  // The
  // profile was put in place on a device once, as it signed in (Account.apply), and each kept its own after: friends
  // were told a change, the account's other devices never. Now each change made here is stamped by its part and told
  // to them (Buddies.profileKind), and a newer part one of them tells is taken in ([takeOwn]).

  /// A callsign changed on one device and a bio edited on another both survive.
  static const ownParts = ['words', 'picture', 'banner', 'callsign'];
  static const sealedParts = ['words', 'callsign'];

  String _clockKey(String part) => part == 'callsign' ? 'me_at_callsign_$callsignOwner' : 'me_at_$part';

  /// When [part] was last changed on any of this account's devices, as far as this one knows (ms); 0 for never.
  ///
  /// The least there is for a part put here before changes were timed: with no time it was never offered, and a picture
  /// set back then stayed on the one device. Not for words that are only what the account's backup gave this device.
  int ownAt(String part) {
    final kept = int.tryParse(_app?.choice(_clockKey(part), '') ?? '') ?? 0;
    if (kept > 0) return kept;
    final had = switch (part) {
      'picture' => picture.isNotEmpty,
      'banner' => banner.isNotEmpty,
      'words' => status.isNotEmpty || ownLinks.isNotEmpty || !cosmetics.isEmpty,
      _ => false,
    };
    return had ? 1 : 0;
  }

  /// The parts changed here, as they change: what the account's other devices are to be told.
  Stream<String> get ownChanged => _ownChanged.stream;
  final _ownChanged = StreamController<String>.broadcast();

  void _changedHere(String part) {
    final now = DateTime.now().millisecondsSinceEpoch, at = ownAt(part);
    _app?.set(_clockKey(part), '${now > at ? now : at + 1}');
    _ownChanged.add(part);
  }

  Map<String, Object> _ownWords() => {
        'n': displayName,
        'b': bio,
        'st': status,
        'sl': shareLinks,
        'ol': [for (final l in ownLinks) l.toJson()],
        'cx': cosmetics.toJson(),
        'ch': _choicesKept,
      };

  /// [part] as it goes to the account's other devices, in pieces that each fit a packet: the picture's small and sharp
  /// ones go apart (together they are more than the relay takes at once).
  List<Map<String, Object>> ownPieces(String part) => switch (part) {
        'words' => [_ownWords()],
        // An explicit empty variation restores the original on every device.
        'callsign' => [{'key': _savedSign(callsignOwner)}],
        'picture' => picture.isEmpty ? [{'p': ''}] : [{'p': picture}, {'pp': _app?.choice('me_picture_sharp', '') ?? ''}],
        'banner' => [{'bp': banner}],
        _ => const [],
      };

  bool _winsTie(Object? key) => key is String && key.compareTo(_savedSign(callsignOwner)) > 0;

  /// [part] as another device of this account said it at [at]: taken where it is newer than the one here, and the
  /// time kept; true where it was. What can't be one is passed over, as a friend's profile's is.
  bool takeOwn(String part, int at, Map said) {
    if (!ownParts.contains(part) || at <= 0 || at < ownAt(part)) return false;
    // Resolve simultaneous regenerations the same way on both devices.
    if (at == ownAt(part) && (part != 'callsign' || !_winsTie(said['key']))) return false;
    final app = _app;
    if (app == null) return false;
    switch (part) {
      case 'callsign':
        final key = said['key'], owner = callsignOwner;
        if (owner.isEmpty || !_validVariation(key)) return false;
        app.keep('me_callsign_$owner', key as String);
      case 'words':
        final n = said['n'], b = said['b'], st = said['st'];
        if (n is String) app.set('me_display', n.trim());
        if (b is String) app.set('me_bio', b.trim());
        if (st is String) app.set('me_status', String.fromCharCodes(st.trim().replaceAll(RegExp(r'\s+'), ' ').runes.take(statusMost)));
        if (said['sl'] is bool) app.setFlag('me_share_links', said['sl'] as bool);
        if (said.containsKey('ol')) {
          final good = OwnLink.listOf(said['ol']) ?? const <OwnLink>[];
          app.set('me_own_links', good.isEmpty ? '' : jsonEncode([for (final l in good) l.toJson()]));
        }
        if (said.containsKey('cx')) {
          final c = Cosmetics.fromJson(said['cx']) ?? Cosmetics.none;
          app.set('me_cosmetics', c.isEmpty ? '' : jsonEncode(c.toJson()));
        }
        // What was chosen about a piece (the Galaxy nameplate's wings and frame), by a build that says so.
        final ch = said['ch'];
        if (ch is Map) {
          for (final piece in CosmeticCatalog.all) {
            final picked = ch[piece.id];
            if (piece.choices.isNotEmpty && picked is String && picked.length < 200) app.set('me_choice_${piece.id}', picked);
          }
        }
      case 'picture':
        final p = said['p'], pp = said['pp'];
        if (p is! String || p.length > ProfilePictures.oldMost) return false;
        final was = pictureOwn;
        final sharp = p.isNotEmpty && pp is String && pp.length <= ProfilePictures.most ? pp : '';
        app.set('me_picture', p);
        app.set('me_picture_sharp', sharp);
        // The larger one is this device's alone: one made here goes with the picture it was made for.
        app.set('me_picture_full', '');
        final now = pictureOwn;
        _keepPast([if (was.isNotEmpty && was != now) was, ...picturesPast.where((x) => x != was && x != now)]);
      case 'banner':
        final bp = said['bp'];
        if (bp is! String || (bp.isNotEmpty && !ProfilePictures.goodBanner(bp))) return false;
        app.set('me_banner', bp);
    }
    app.set(_clockKey(part), '$at');
    notifyListeners();
    return true;
  }

  /// The profile's words and callsign are kept on the relay
  /// too, in the account's sealed slot beside the synced sign-ins and plugins. The account's devices tell each other a
  /// change (Buddies.profileKind), but only one that is on at that moment hears it; this is what a device that was
  /// away, or signed in later, finds. Newer there is taken here ([takeOwn]); newer here is written there. Nothing where
  /// no account is signed in to here or the relay can't be reached; a slot that can't be opened is never written over.
  Future<void> syncOwnWords() async {
    final generation = _generation;
    for (var attempt = 0; attempt < 3 && generation == _generation; attempt++) {
      try {
        final kept = await curlKept(strict: true);
        if (generation != _generation || (kept != null && kept['v'] != 1)) return;
        final profile = kept?['profile'] as Map?;
        final updates = <String, Object>{};
        for (final part in sealedParts) {
          final there = profile?[part] as Map?;
          final thereAt = there?['t'] as int? ?? 0;
          final at = ownAt(part);
          if (thereAt > at) {
            takeOwn(part, thereAt, there!);
          } else if (at > thereAt) {
            updates[part] = {...?there, 't': at, ...ownPieces(part).single};
          } else if (part == 'callsign' && at > 0 && _validVariation(there?['key'])) {
            if (_winsTie(there!['key'])) {
              takeOwn(part, at, there);
            } else if (there['key'] != _savedSign(callsignOwner)) {
              updates[part] = {...there, ...ownPieces(part).single};
            }
          }
        }
        if (updates.isEmpty || generation != _generation) return;
        await curlKeep({
          ...?kept,
          'v': 1,
          'entries': kept?['entries'] ?? const <String, Object?>{},
          'profile': {...?profile, ...updates},
        }, fromRead: true);
        return;
      } on MeError catch (e) {
        if (e.code != 'conflict') return;
      } catch (_) {
        // Never replace a profile that could not be read.
        return;
      }
    }
  }

  /// Three to twenty letters, numbers, dots or underscores (the server's `Handles.goodName`).
  static bool goodUsername(String name) {
    final n = tidyHandle(name);
    return RegExp(r'^[a-z0-9][a-z0-9._]{2,19}$').hasMatch(n) && !n.contains('..');
  }

  /// Claims [name] for this install. Throws [MeError] where it is taken or the server cannot be reached.
  Future<void> claimUsername(String name) async {
    // One with a slur or hate in it isn't asked for: the relay refuses it as the automod reads names (`unfit`).
    if (!automodCheckName(tidyHandle(name)).ok) {
      Analytics.instance.capture(UsageEvent.usernameRefused, {'reason': 'unfit'});
      throw MeError('That username isn\'t allowed. Choose another.', code: 'unfit');
    }
    final Map<String, dynamic> got;
    try {
      final chain = await _chainRelease(next: name).catchError((Object _) => null);
      got = await _ask({'dir': 'claim', 'name': tidyHandle(name), 'chain': ?chain}, 'claim');
    } catch (_) {
      // Why a username was not had is said (never the name): taken, refused, or the server not reached.
      Analytics.instance.capture(UsageEvent.usernameRefused, {'reason': 'unreachable'});
      rethrow;
    }
    if (got['ok'] != true) {
      Analytics.instance.capture(UsageEvent.usernameRefused, {'reason': got['err'] == 'taken' || got['err'] == 'unfit' ? got['err'] : 'refused'});
      final err = got['err'];
      throw MeError(switch (err) {
        'taken' => '@${tidyHandle(name)} is taken.',
        'unfit' => 'That username isn\'t allowed. Choose another.',
        _ => 'That username can\'t be used.',
      }, code: err is String ? err : null);
    }
    _app?.set('me_username', tidyHandle(name));
    Analytics.instance.capture(UsageEvent.usernameClaimed);
    // It has a username on this relay now, whatever was said of one it couldn't have there, or of having given one up.
    if ((_app?.choice(takenName, '') ?? '').isNotEmpty) _app?.set(takenName, '');
    _noteGivenUp(false);
    notifyListeners();
  }

  /// Gives this install's username up on the relay server.
  Future<void> releaseUsername() async {
    final chain = await _chainRelease().catchError((Object _) => null);
    final got = await _ask({'dir': 'release', 'chain': ?chain}, 'released');
    if (got['ok'] == false) throw MeError('@$username is on Monad, and couldn\'t be given up there. Try again in a moment.');
    if (chain != null) _setChain('');
    _app?.set('me_username', '');
    // Given up on this relay, and so on every relay sharing its directory ([oneDirectory]): not claimed again by itself
    // the next time the app comes back to one ([_relayGreeted]).
    final app = _app, url = _hub?.url;
    if (app != null && url != null) {
      final names = _namesKept(app), had = names.length;
      names.removeWhere((at, _) => oneDirectory(at, url));
      if (names.length != had) app.set(namesName, jsonEncode(names));
    }
    _noteGivenUp(true);
    notifyListeners();
  }

  /// Which of [ids] and [usernames] verified a phone number by a texted code, as the relay knows it: the badge beside
  /// people in spaces and circles (lib/me/verified_numbers.dart). Yes or no only, never the number.
  Future<({Set<String> ids, Set<String> names})> badges(List<String> ids, List<String> usernames) async {
    final got = await _ask({'dir': 'badges', 'ids': ids, 'names': usernames}, 'badges');
    // The special badges come with it (lib/ui/people/special_badges.dart).
    Map<String, List<String>> lists(Object? m) => {
          if (m is Map)
            for (final e in m.entries)
              if (e.value is List) '${e.key}'.toLowerCase(): [for (final b in e.value as List) if (b is String) b],
        };
    Map<String, String> ones(Object? m) => {if (m is Map) for (final e in m.entries) if (e.value is String) '${e.key}'.toLowerCase(): e.value as String};
    onSpecial?.call(ids, usernames, lists(got['special']), lists(got['specialNames']), ones(got['show']), ones(got['showNames']));
    return (
      ids: {for (final x in (got['ids'] as List? ?? const [])) if (x is String) x},
      names: {for (final x in (got['names'] as List? ?? const [])) if (x is String) x.toLowerCase()},
    );
  }

  /// Who has the username [name]: their install and its public key, or null where nobody does. A [MeError] where the
  /// relay server can't be asked, or its answer isn't to the name asked.
  ///
  /// One lookup at a time, each answered by the name it asks for (found in review, 2026-11-23). There was one waiting
  /// slot for every lookup, filled by whichever answer came first: two at once (two friend requests checked as the relay
  /// handed them over together, an Add while a request was being checked) took each other's answers, so one timed out,
  /// the other was given the first name's install, a friend's request was dropped as someone else's, and a friend was
  /// asked under another's key. Now a lookup waits for the one before it, so the relay's refusal ("too many lookups"),
  /// which names no name, can only be the one in flight's; a lookup of a name already being looked up shares its answer;
  /// and each waits by its name ([_lookingFor]), taking only an answer that names it and is no lookup on another relay
  /// (`at`).
  Future<({String id, String key})?> whois(String name) {
    final want = tidyHandle(name);
    return _lookups[want] ??= () {
      final run = _lookupTurn.then((_) => _lookUp(want));
      _lookupTurn = run.then<void>((_) {}, onError: (Object _) {});
      // A body, not an arrow: what an arrow gives back (the lookup taken out of the list, which is this very future)
      // would be waited for by whenComplete, and the lookup would wait on itself for ever.
      return run.whenComplete(() {
        _lookups.remove(want);
      });
    }();
  }

  /// The lookups asked for and not yet answered, by name ([whois]), and the end of the line they wait in.
  final Map<String, Future<({String id, String key})?>> _lookups = {};
  Future<void> _lookupTurn = Future.value();

  /// The waiting slot a lookup of [name] answers.
  static String _lookingFor(String name) => 'whois:$name';

  Future<({String id, String key})?> _lookUp(String want) async {
    final got = await _ask({'dir': 'whois', 'name': want}, 'whois', key: _lookingFor(want));
    if (got['name'] != want || got.containsKey('at')) throw MeError('The relay server can\'t be asked about @$want right now.');
    // A name that came with a move to new keys, and one frozen while two new keys claim it (services/relay/lib/handles.dart,
    // stage 2 of docs/security/compromise-recovery.md): the moves are taken where they check (lib/net/moves.dart); a frozen name
    // finds nobody until one claimant gives it up.
    if (got['move'] != null) Moves.instance.take(got['move']);
    if (got['moves'] is List) {
      for (final m in got['moves'] as List) {
        Moves.instance.take(m);
      }
    }
    if (got['contested'] == true) {
      // Frozen while two new keys claim it: nobody, whatever the chain still names (the old keys, retired).
      return null;
    }
    final found = got['none'] == true || got['id'] is! String || got['key'] is! String ? null : (id: got['id'] as String, key: got['key'] as String);
    return _chainWins(want, found, got['move']);
  }

  // --- usernames on Monad (lib/me/name_chain.dart; docs/payments/onchain-usernames.md) ----------------------------------------

  /// What Monad said of names looked up lately, by name, kept [_chainLife]: the "On Monad" line and the warning where it
  /// and the relay disagree.
  final Map<String, ({NameOnChain said, DateTime at})> _namesSaid = {};
  static const _chainLife = Duration(minutes: 10);

  /// What Monad said of [name] when it was last looked up, or null.
  NameOnChain? chainSaid(String name) => _namesSaid[tidyHandle(name)]?.said;

  /// The relay's answer for [name] held to Monad's record, read straight from Monad. Where they disagree, the
  /// chain wins: its holder is the one written to, unless that holder is an identity known to have
  /// moved to new keys (it is no one now).
  Future<({String id, String key})?> _chainWins(String name, ({String id, String key})? found, Object? move) async {
    if (NameChain.contract == null) return found;
    final kept = _namesSaid[name];
    NameOnChain said;
    if (kept != null && DateTime.now().difference(kept.at) < _chainLife && (kept.said.verdict != NameChainVerdict.same || kept.said.chainId == found?.id)) {
      said = kept.said;
    } else {
      said = await NameChain.compare(nameKeyOf(name), relayId: found?.id ?? '', relayKey: found?.key ?? '', move: move, via: chainVia);
      _namesSaid[name] = (said: said, at: DateTime.now());
      notifyListeners();
    }
    final id = said.chainId, key = said.chainKey;
    if (said.verdict == NameChainVerdict.differs && id != null && key != null && !Moves.instance.retired(id)) return (id: id, key: key);
    return found;
  }

  /// How Monad is read for a lookup: straight from its server (null: [NameChain.direct]). A test sets its own.
  ChainRpc? chainVia;

  /// What signs this install's claims and releases on Monad: its identity key, the hub's signer. A test sets its own.
  NetSigner? nameSigner;
  NetSigner? get _nameSigner => nameSigner ?? _hub?.signer;

  /// [_toChain], for a test.
  @visibleForTesting
  Future<void> toChain() => _toChain();

  /// This install's own username on Monad: `on`, `waiting` (not held a week yet), `sending`, `failed`, or null (no
  /// name, or no contract).
  String? get ownChain {
    if (NameChain.contract == null || username == null) return null;
    final s = _app?.choice('me_name_chain', '') ?? '';
    return s.isEmpty ? null : s;
  }

  void _setChain(String state) {
    _watchChain(state == 'sending');
    if ((_app?.choice('me_name_chain', '') ?? '') == state) return;
    _app?.set('me_name_chain', state);
    notifyListeners();
  }

  /// While this install's name is on its way to Monad (`sending`), where it stands is read again every [chainLook],
  /// [chainLooks] times at most: the relay's word that it is done goes only to the newest connection of this identity,
  /// which may be another device of it (a phone sat on "Putting your username on Monad…" while the desktop was told).
  Duration chainLook = const Duration(seconds: 30);
  int chainLooks = 20;
  Timer? _chainLooking;
  int _chainLooked = 0;

  void _watchChain(bool on) {
    if (!on) {
      _chainLooking?.cancel();
      _chainLooking = null;
      return;
    }
    if (_chainLooking != null) return;
    _chainLooked = 0;
    _chainLooking = Timer.periodic(chainLook, (t) {
      if (++_chainLooked >= chainLooks) {
        t.cancel();
        _chainLooking = null;
      }
      unawaited(_toChain(send: false).catchError((_) {}));
    });
  }

  /// Puts this install's username on Monad where the relay says it may (held a week, not there, nothing on its way):
  /// signed with the install's own identity key, over the bytes UplinkNames checks, for this app's own contract and
  /// chain only, whatever the relay names.
  ///
  /// The name signed for is this install's own ([_ownKey]) and no other, since a claim lets go of the name the key held
  /// before. This install may have its username from a relay too ([relayGreeted]), so Monad itself is asked as well
  /// ([NameChain.holding]): nothing is signed while this key holds another name there, or while that can't be read (the
  /// next hello tries again), and the nonce signed is Monad's. An own name changed by hand was released there first
  /// ([claimUsername]), so nothing is in its way.
  Future<void> _toChain({bool send = true}) async {
    final c = NameChain.contract, hub = _nameSigner;
    if (c == null || hub == null) return;
    final got = await _askName();
    final chain = got['chain'], k = got['k'];
    if (chain is! Map || k is! String || k.length != 64) return;
    if (chain['contract'] != c.toLowerCase() || chain['chainId'] != NameChain.chain.id) return;
    // Another name than this install's own: nothing it says of that one is this one's.
    if (k != _ownKey) return _setChain('');
    if (chain['on'] == true) return _setChain('on');
    if (chain['pending'] == true) return _setChain('sending');
    if (chain['ready'] != true) return _setChain(chain['other'] == true ? 'failed' : 'waiting');
    // Read again while one is on its way ([_watchChain]): the relay no longer has it pending, nor on the chain.
    if (!send) return _setChain('failed');
    final ({String? name, int nonce}) there;
    try {
      there = await NameChain.holding(hub.id, via: chainVia).timeout(NameChain.wait);
    } catch (_) {
      return;
    }
    // Changed or given up while Monad was asked.
    if (k != _ownKey) return;
    if (there.name == k) return _setChain('on');
    if (there.name != null) return _setChain('failed');
    final deadline = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final bytes = NameChain.signedBytes(chainId: NameChain.chain.id, contract: c, op: NameChain.claimOp, nameKey: NetCrypto.unhex(k), key: hub.publicKey, nonce: there.nonce, deadline: deadline);
    final sig = await hub.sign(bytes);
    final said = await _ask({'dir': 'name-chain', 'op': 'claim', 'deadline': deadline, 'sig': base64Encode(sig)}, 'name-chain');
    _setChain(said['ok'] == true ? 'sending' : said['err'] == 'too-new' ? 'waiting' : 'failed');
  }

  /// The hash of this install's own username ([nameKeyOf]): the only name its key signs for on Monad. Null where it
  /// knows of none.
  String? get _ownKey => username == null ? null : nameKeyOf(username!);

  /// The holder's release signature for this install's own username on Monad, for a release or a new name ([next]) to
  /// carry (the relay lets a name on the chain go only with it). Null where it isn't there, where the relay names
  /// another than the install's own ([_ownKey]), and where [next] is the name it has: that one isn't being given up.
  Future<Map<String, Object?>?> _chainRelease({String? next}) async {
    final own = _ownKey;
    if (own == null || (next != null && nameKeyOf(next) == own)) return null;
    final c = NameChain.contract, hub = _nameSigner;
    if (c == null || hub == null) return null;
    final got = await _askName();
    final chain = got['chain'], k = got['k'];
    if (chain is! Map || chain['on'] != true || k != own || own != _ownKey || chain['nonce'] is! int) return null;
    // For this app's own contract and chain only, as a claim is.
    if (chain['contract'] != c.toLowerCase() || chain['chainId'] != NameChain.chain.id) return null;
    final deadline = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final bytes = NameChain.signedBytes(chainId: NameChain.chain.id, contract: c, op: NameChain.releaseOp, nameKey: NetCrypto.unhex(own), key: hub.publicKey, nonce: chain['nonce'] as int, deadline: deadline);
    return {'deadline': deadline, 'sig': base64Encode(await hub.sign(bytes))};
  }

  /// Which username this install's key holds on the relay, as the relay keeps it: the name's hash ([nameKeyOf]), or
  /// null for none. What the name watch holds its own username to (lib/net/name_watch.dart): a username given up or
  /// changed on another device, a new key, or another relay are this answering otherwise, not the relay lying.
  Future<String?> heldName() async => (await _held())?.k;

  /// The same, with the name's letters where the relay has them (one from before it said them has none). Asked once
  /// for all who ask at the same moment: an answer fills one waiting slot, and a second asking took the first's.
  Future<({String k, String? n})?> _held() async {
    final got = await _askName();
    final k = got['k'], n = got['n'];
    return k is String && k.isNotEmpty ? (k: k, n: n is String && goodUsername(n) && nameKeyOf(n) == k ? tidyHandle(n) : null) : null;
  }

  /// The relay's answer to `name`, asked once for all who ask at the same moment ([_held], and the chain's [_toChain]
  /// and [_chainRelease]): the answers share one waiting slot, and a second asking would take the first's.
  Future<Map<String, dynamic>> _askName() => _nameAsking ??= () async {
        try {
          return await _ask({'dir': 'name'}, 'name');
        } finally {
          _nameAsking = null;
        }
      }();
  Future<Map<String, dynamic>>? _nameAsking;

  // --- a username on each relay (GMFB-25: "The app works fully against a self-hosted hub") ---------------------------
  //
  // A username is a name on one relay: each relay is its own directory. The app kept one, wherever it was claimed, and
  // went on showing it after moving to another relay (Settings › Routes › Relay server), where nobody could find this
  // person by it, their account couldn't be signed in to by it, and it might be someone else's. Uplink's own relays
  // are one directory, kept by the box ([oneDirectory]).

  /// The relay this install was last greeted by, and the username it holds on each relay it has used, by address.
  /// And the relays where this person gave their username up ([releaseUsername]): none is claimed there by itself.
  static const relayName = 'me_relay', namesName = 'me_names', takenName = 'me_name_taken', givenUpName = 'me_names_none';

  /// Where this install's username could not follow it to the relay in use, because someone else holds it there: the
  /// name and the relay. Null where there is nothing to say. Gone once a username is claimed there, or the relay left.
  ({String name, String relay})? get nameTaken {
    try {
      final j = jsonDecode(_app?.choice(takenName, '') ?? '');
      if (j is Map && j['n'] is String && j['r'] is String) return (name: j['n'] as String, relay: j['r'] as String);
    } catch (_) {}
    return null;
  }

  Map<String, String> _namesKept(MeStore app) {
    try {
      final j = jsonDecode(app.choice(namesName, '{}'));
      if (j is Map) return {for (final e in j.entries) if (e.key is String && e.value is String && goodUsername(e.value as String)) e.key as String: e.value as String};
    } catch (_) {}
    return {};
  }

  Set<String> _givenUpAt(MeStore app) {
    try {
      final j = jsonDecode(app.choice(givenUpName, '[]'));
      if (j is List) return {for (final x in j) if (x is String) x};
    } catch (_) {}
    return {};
  }

  /// Whether usernames on the relays at [a] and [b] are one directory: the same relay, or two of Uplink's own, whose
  /// usernames are all kept by the box (services/relay/lib/federation.dart `passDir`). A relay of someone's own is its own.
  static bool oneDirectory(String a, String b) => a == b || (officialRelayAt(a) != null && officialRelayAt(b) != null);

  /// Whether this person gave their username up on the relay at [url], or on one sharing its directory: a note kept
  /// under one of Uplink's relays' addresses counts for all of them.
  bool _gaveUpAt(MeStore app, String url) => _givenUpAt(app).any((at) => oneDirectory(at, url));

  /// Keeps whether this person gave their username up on the relay in use ([gaveUp]), or has one there again: and so
  /// on every relay sharing its directory.
  void _noteGivenUp(bool gaveUp) {
    final app = _app, url = _hub?.url;
    if (app == null || url == null) return;
    final at = _givenUpAt(app), had = at.length;
    if (gaveUp) {
      at.add(url);
    } else {
      at.removeWhere((u) => oneDirectory(u, url));
    }
    if (at.length != had) app.set(givenUpName, jsonEncode(at.toList()));
  }

  bool _settlingName = false;

  /// The relay at [url] greeted this install. Where it is another relay than the last, the username is settled for it:
  /// the one the relay says this key holds there; else the one it had there before, or the one it goes by, claimed
  /// there now where it is free (never on a relay where the person gave their username up: [releaseUsername]). Where
  /// someone else holds it there, this install has no username on that relay, and [nameTaken] says so. The name it
  /// had on the relay it left is kept for when it goes back. Between two of Uplink's relays, which share one directory
  /// ([oneDirectory]), it is only ever the one the directory says: nothing is claimed by itself.
  ///
  /// The first greeting since this was kept settles nothing on Uplink's relay, where nothing has moved; on
  /// another, the username is taken to have been Uplink's. Whatever fails leaves everything as it was, to be
  /// settled at the next greeting.
  @visibleForTesting
  Future<void> relayGreeted(String url) => _relayGreeted(url);

  Future<void> _relayGreeted(String url) async {
    final app = _app;
    if (app == null || url.isEmpty || _settlingName) return;
    final last = app.choice(relayName, '');
    if (last == url) return;
    final from = last.isNotEmpty ? last : (url == Net.defaultHub ? '' : Net.defaultHub);
    if (from.isEmpty) return app.set(relayName, url);
    _settlingName = true;
    try {
      final names = _namesKept(app);
      final was = username ?? '';
      // What is kept for a relay is kept for its whole directory: one name for all of Uplink's relays.
      void keep(String at, String name) {
        names.removeWhere((u, _) => oneDirectory(u, at));
        if (name.isNotEmpty) names[at] = name;
      }

      if (was.isNotEmpty) keep(from, was);
      final known = names[url] ?? names.entries.where((e) => oneDirectory(e.key, url)).firstOrNull?.value;
      final held = await _held();
      var next = '';
      String? taken;
      if (held != null) {
        // This key holds a name here already: as the relay spells it; else the one known to be it.
        next = held.n ?? (known != null && nameKeyOf(known) == held.k ? known : (was.isNotEmpty && nameKeyOf(was) == held.k ? was : ''));
      } else if (!oneDirectory(from, url) && !_gaveUpAt(app, url)) {
        // It holds none here, came from another directory, and never gave one up here: the one it had here before, else
        // the one it goes by. From one of Uplink's relays to another it holds what the one directory says, and no more.
        final want = tidyHandle(known ?? was);
        if (want.isNotEmpty) {
          final got = await _ask({'dir': 'claim', 'name': want}, 'claim');
          if (got['ok'] == true) {
            next = want;
          } else {
            taken = want;
          }
        }
      }
      // Moved again meanwhile: that relay's greeting settles it.
      if (_hub?.url != url) return;
      keep(url, next);
      app.set(namesName, jsonEncode(names));
      app.set('me_username', next);
      app.set(takenName, taken == null ? '' : jsonEncode({'n': taken, 'r': url}));
      app.set(relayName, url);
      notifyListeners();
    } catch (_) {
    } finally {
      _settlingName = false;
    }
  }

  /// What a username is kept by on the relay: its hash, as the relay's `Handles.nameKey` makes it.
  static String nameKeyOf(String name) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('ghost-name v1|${tidyHandle(name)}')));

  /// The address to open in a browser to sign in on [network] and prove the account. The link itself arrives
  /// later, when the sign-in is done ([links] changes).
  Future<String> signInAddress(String network) async => (await _ask({'dir': 'link', 'p': network}, 'link'))['url'] as String;

  /// Signs in with [network] ("discord", "telegram", "x") in the browser [open] opens, and waits for it: what the relay
  /// heard of the account as it signed in (`handle`, and `about`: its `name` and `picture` address where the network
  /// said them), for a profile to be filled in from. The account is linked as it is from Settings › Me. Null where no
  /// browser could be opened.
  Future<({String handle, Map<String, String> about})?> signInWith(String network, Future<bool> Function(String url) open, {Duration wait = const Duration(minutes: 10)}) async {
    final url = await signInAddress(network);
    final key = 'linked:$network';
    _waiting.remove(key);
    final done = _waiting[key] = Completer<Map<String, dynamic>>();
    if (!await open(url)) {
      _waiting.remove(key);
      return null;
    }
    final m = await done.future.timeout(wait, onTimeout: () {
      _waiting.remove(key);
      throw MeError('The sign-in took too long. Try again.');
    });
    if (m['dir'] != 'linked') throw MeError('${m['err'] ?? 'That account could not be linked.'}');
    final about = m['about'] is Map ? {for (final e in (m['about'] as Map).entries) if (e.value is String) '${e.key}': e.value as String} : <String, String>{};
    return (handle: '${m['handle'] ?? ''}', about: about);
  }

  /// The code to put in [handle]'s public profile on [network].
  Future<String> proofCode(String network, String handle) async => (await _ask({'dir': 'proof', 'p': network, 'handle': tidyHandle(handle)}, 'proof'))['code'] as String;

  /// Has the server read the profile and look for the code: linked where it is there.
  Future<void> check(String network, String handle) => _ask({'dir': 'check', 'p': network, 'handle': tidyHandle(handle)}, 'linked', wait: const Duration(seconds: 40));

  /// Has a code texted to [number], to show it reaches this phone. The number as the server read it.
  Future<String> textCode(String number) async =>
      (await _ask({'dir': 'text', 'p': 'phone', 'handle': tidyNumber(number)}, 'text', wait: const Duration(seconds: 30)))['handle'] as String;

  /// Says the code that reached [number]: it is linked where that is the one sent.
  Future<void> tryCode(String number, String code) async {
    final got = await _ask({'dir': 'code', 'p': 'phone', 'handle': tidyNumber(number), 'code': code}, 'linked', wait: const Duration(seconds: 30));
    // Through the phone ([followPhone]) no "linked" is heard here: its answer says it.
    if (asking != null && got['dir'] == 'linked' && got['handle'] is String) {
      links = {...links, 'phone': got['handle'] as String};
      _write();
    }
  }

  /// Unlinks [network] here at once and tells the server; where it can't be told, it is told as it next answers.
  Future<void> unlink(String network) async {
    links.remove(network);
    _write();
    try {
      await _ask({'dir': 'unlink', 'p': network}, 'unlinked', wait: const Duration(seconds: 8));
    } catch (_) {
      // Not heard: written down, and said again as the server next answers.
      final waiting = {..._dropped, network};
      _app?.set('me_dropped', waiting.join(','));
    }
  }

  /// The person's own choice of "Tell friends I'm here": kept as theirs, so a link made later does not undo an off.
  ///
  /// On a paired computer ([followPhone]) it is the phone's to change: the switch moves at once and goes back if the
  /// phone says no or cannot be reached ([phoneSaid] says why).
  void setListed(bool on) {
    final phone = asking;
    if (phone != null) {
      final was = listed;
      listed = on;
      notifyListeners();
      phone({'dir': 'listed', 'on': on}).then((m) {
        listed = m['on'] is bool ? m['on'] as bool : on;
        phoneSaid = null;
        notifyListeners();
      }, onError: (Object e) {
        listed = was;
        phoneSaid = e is MeError ? e.message : _words(e);
        notifyListeners();
      });
      return;
    }
    _app?.setFlag('me_listed_chosen', true);
    _list(on);
  }

  /// The relay has this account's listing as [there], and this device has it otherwise. The relay keeps one for the
  /// whole account, and every device used to give it its own as it connected, so "Tell friends I'm here" switched off on
  /// the phone was on again as the computer woke, and a new computer, where nobody had chosen, switched it off. The
  /// account's word is read first; then this device's is given only where someone chose it.
  Future<void> _agreeListed(bool there) async {
    final hub = _hub;
    if (!(await readShared?.call() ?? true) || !identical(hub, _hub) || there == listed) return;
    if (there && !(_app?.flag('me_listed_chosen', fallback: false) ?? false)) {
      listed = true;
      _write();
      return;
    }
    _hub?.sayHandles({'dir': 'listed', 'on': listed});
  }

  /// Whether the person chose [listed], here or on another device of the account.
  bool get listedChosen => _app?.flag('me_listed_chosen', fallback: false) ?? false;

  /// [on] was chosen on another device of the account (lib/account/shared_parts.dart).
  void takeListed(bool on) {
    _app?.setFlag('me_listed_chosen', true);
    if (on != listed) _list(on);
  }

  /// Sets [listed], keeps it and tells the server.
  void _list(bool on) {
    listed = on;
    _app?.setFlag('me_used', true);
    _write();
    _hub?.sayHandles({'dir': 'listed', 'on': on});
  }

  /// Splits what was typed or pasted into handles: by spaces, commas, semicolons and new lines.
  static List<String> split(String text) => text.split(RegExp(r'[\s,;]+')).map(tidyHandle).where((h) => h.isNotEmpty).toSet().toList();

  /// The most handles watched for at once.
  static const maxWatch = 5000;

  /// Adds [handles] on [network] to the watch list; how many were new. Ones that could not be a handle there are
  /// left out.
  int addWatch(String network, Iterable<String> handles) {
    final mine = links[network];
    final fresh = <Watched>[];
    for (final h in handles.map(tidyHandle)) {
      if (!handleFits(network, h) || h == mine) continue;
      final w = Watched(network, h);
      if (watch.contains(w) || fresh.contains(w)) continue;
      if (watch.length + fresh.length >= maxWatch) break;
      fresh.add(w);
    }
    if (fresh.isEmpty) return 0;
    watch = [...fresh, ...watch];
    _app?.setFlag('me_used', true);
    _write();
    final keys = [for (final w in fresh) w.key];
    for (var i = 0; i < keys.length; i += 400) {
      _hub?.sayHandles({'dir': 'watch', 'add': keys.sublist(i, i + 400 > keys.length ? keys.length : i + 400)});
    }
    return fresh.length;
  }

  /// Stops watching for [w], here and on the server, and forgets that they joined.
  void removeWatch(Watched w) {
    watch = [for (final x in watch) if (x != w) x];
    joined = [for (final j in joined) if (!(j.network == w.network && j.handle == w.handle)) j];
    _write();
    _hub?.sayHandles({'dir': 'watch', 'remove': [w.key]});
  }

  /// Brings who the linked account on [network] follows into the watch list; how many were new.
  Future<int> importFollows(String network) async {
    final handle = links[network];
    if (handle == null) throw MeError('Link your ${networkOf(network).name} account first.');
    final got = await _ask({'dir': 'follows', 'p': network, 'handle': handle}, 'follows', wait: const Duration(seconds: 90));
    return addWatch(network, (got['handles'] as List? ?? const []).cast<String>());
  }

  /// Marks everyone in [joined] as looked at.
  void markSeen() {
    if (unseen == 0) return;
    joined = [for (final j in joined) Joined(j.network, j.handle, j.at, seen: true)];
    _write();
  }

  // --- souls

  /// This person's souls, and the special badges given them, as the relay last said (kept, so they show at once).
  int get souls => _soulsHeard ?? int.tryParse(_app?.choice('me_souls', '0') ?? '0') ?? 0;
  List<String> get special => _specialHeard ?? [for (final b in (_app?.choice('me_special', '') ?? '').split(',')) if (b.isNotEmpty) b];

  /// The cosmetic packs this person has (lib/me/cosmetics.dart, CosmeticPack): those their special badges give, and
  /// every pack the relay has ever said is theirs (given to everyone, or to them alone), kept for good
  /// once heard, so a pack the relay stops giving stays with whoever had it.
  List<String> get packs => {...special, ..._gifted}.toList();
  List<String> get _gifted => _giftedHeard ?? [for (final p in (_app?.choice('me_packs', '') ?? '').split(',')) if (p.isNotEmpty) p];
  List<String>? _giftedHeard;

  /// What this person has bought in the shop (lib/ui/shop/shop_page.dart): `<kind>:<id>` each, as the relay last said.
  List<String> get owned => _ownedHeard ?? [for (final p in (_app?.choice('me_owned', '') ?? '').split(',')) if (p.isNotEmpty) p];
  List<String>? _ownedHeard;

  /// Everything that unlocks a piece for this person: their packs and what they bought (CosmeticCatalog.offered).
  List<String> get held => {...packs, ...owned}.toList();

  /// Buys [item] (`<kind>:<id>`) with Stardust: the relay takes its own price and says what is now theirs. Throws a
  /// [MeError] saying why where it couldn't (not enough Stardust, not sold, the relay away).
  Future<void> buy(String item) async {
    final got = await _ask({'dir': 'shop-buy', 'item': item}, 'shop-buy', key: 'shop-buy:');
    if (got['ok'] != true) {
      _takeSouls({'n': got['n']});
      final err = got['err'];
      throw MeError(switch (err) {
        'not_enough' => 'You don\'t have enough Stardust for that yet.'.t,
        'item' => 'That isn\'t sold in the shop.'.t,
        'needs' => 'Level it up one level at a time.'.t,
        _ => 'The shop couldn\'t sell that just now.'.t,
      }, code: err is String ? err : null);
    }
    _takeSouls({'n': got['n'], 'owned': got['owned']});
  }

  /// Forgets what was bought, for a test.
  @visibleForTesting
  void forgetOwned() {
    _ownedHeard = null;
    _app?.set('me_owned', '');
  }

  /// Forgets the packs the relay gave, for a test.
  @visibleForTesting
  void forgetPacks() {
    _giftedHeard = null;
    _app?.set('me_packs', '');
  }
  int? _soulsHeard;
  List<String>? _specialHeard;

  /// Told the special badges that came with a verified-number answer: who was asked of, and who has which by id and by
  /// username (set by lib/ui/people/special_badges.dart's store, which this file can't name).
  static void Function(List<String> ids, List<String> names, Map<String, List<String>> byId, Map<String, List<String>> byName, Map<String, String> showById, Map<String, String> showByName)? onSpecial;

  /// The badge this person shows beside their name, as the relay last said; null for none (their highest is shown).
  String? get showcase => _showcaseHeard ?? (_app?.choice('me_showcase', '') ?? '').ifEmptyNull;
  String? _showcaseHeard;

  /// Shows [badge] beside this person's name everywhere (one of [special]; '' for their highest), told to the relay.
  Future<void> setShowcase(String badge) async {
    _showcaseHeard = badge;
    _app?.set('me_showcase', badge);
    notifyListeners();
    await _ask({'dir': 'showcase', 'badge': badge}, 'souls');
  }

  /// Souls or badges given and not yet shown, oldest first, for the app to say so (lib/ui/people/souls.dart), which takes them
  /// ([takeGifts]) and so tells the relay they were shown.
  final gifts = ValueNotifier<List<SoulsGift>>(const []);

  /// Adds [more] to [gifts], passing over one that is there already by its id.
  void _gave(List<SoulsGift> more) {
    final have = {for (final g in gifts.value) ?g.id};
    final fresh = [for (final g in more) if (g.id == null || !have.contains(g.id)) g];
    if (fresh.isEmpty) return;
    gifts.value = [...gifts.value, ...fresh];
  }

  /// The gifts not yet shown, taken to be shown: the relay keeps them no longer.
  List<SoulsGift> takeGifts() {
    final all = gifts.value;
    if (all.isEmpty) return const [];
    gifts.value = const [];
    final ids = [for (final g in all) ?g.id];
    if (ids.isNotEmpty) _hub?.sayHandles({'dir': 'souls-seen', 'ids': ids});
    return all;
  }

  /// Takes the souls, the special badges and the badge shown from what the relay said, keeping whatever changed.
  void _takeSouls(Map<String, dynamic> m) {
    final n = m['n'] ?? m['souls'];
    final list = m['special'];
    var changed = false;
    final show = m['show'] is String ? m['show'] as String : '';
    if (list is List && show != (showcase ?? '')) {
      _showcaseHeard = show;
      _app?.set('me_showcase', show);
      changed = true;
    }
    if (n is int && n != souls) {
      _soulsHeard = n;
      _app?.set('me_souls', '$n');
      changed = true;
    }
    // What they own from the shop: the relay's word, whole.
    final bought = m['owned'];
    if (bought is List) {
      final now = [for (final b in bought) if (b is String) b];
      if (now.join(',') != owned.join(',')) {
        _ownedHeard = now;
        _app?.set('me_owned', now.join(','));
        changed = true;
      }
    }
    // Packs the relay says are theirs: added to those kept, never taken away.
    final packs = m['packs'];
    if (packs is List) {
      final had = _gifted;
      final more = [for (final p in packs) if (p is String && RegExp(r'^[a-z0-9-]{1,32}$').hasMatch(p) && !had.contains(p)) p];
      if (more.isNotEmpty) {
        _giftedHeard = [...had, ...more];
        _app?.set('me_packs', _giftedHeard!.join(','));
        changed = true;
      }
    }
    if (list is List) {
      final now = [for (final b in list) if (b is String) b];
      if (now.join(',') != special.join(',')) {
        _specialHeard = now;
        _app?.set('me_special', now.join(','));
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// This person's souls as the relay just answered with, on sending some to a friend (lib/souls/souls_send.dart;
  /// GMFB-39): shown at once, before the relay's own word of it comes down the hub.
  void soulsNow(int n) => _takeSouls({'n': n});

  /// Stardust shown but not usable yet (lib/me/locked_souls.dart): the welcome gift until the account and its number
  /// are a month old, and what friends brought until they verify their number. Null where there is none.
  LockedSouls? get locked => _lockedSaid ? _lockedHeard : LockedSouls.from(_lockedKept());
  LockedSouls? _lockedHeard;
  bool _lockedSaid = false;

  Object? _lockedKept() {
    final s = _app?.choice('me_locked', '') ?? '';
    if (s.isEmpty) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// The relay's word on what is locked, with every count it says: none said is none.
  void _takeLocked(Object? j) {
    final next = LockedSouls.from(j);
    final was = locked;
    if (next == null && was == null) return;
    _lockedHeard = next;
    _lockedSaid = true;
    _app?.set('me_locked', next == null ? '' : jsonEncode(next.toJson()));
    notifyListeners();
  }

  /// For a test: what the relay says is locked.
  @visibleForTesting
  void seedLocked(Map<String, Object?>? j) => _takeLocked(j);

  /// Stardust on chain, where the chain is the only ledger (Stardust v2, lib/me/chain_stardust.dart): the wallet
  /// linked, what it holds, what is on its way and what is kept until a wallet links. Null where the relay says
  /// nothing of it: v2 is off there, and Stardust is the relay's to count as before.
  ChainStardust? get chain => _chainSaid ? _chainHeard : ChainStardust.from(_chainKept());
  ChainStardust? _chainHeard;
  bool _chainSaid = false;

  Object? _chainKept() {
    final s = _app?.choice('me_chain', '') ?? '';
    if (s.isEmpty) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// The relay's word on Stardust on chain: none said is v2 off.
  void _takeChain(Object? j) {
    final next = ChainStardust.from(j);
    final was = chain;
    _chainSaid = true;
    if (next == was) return;
    _chainHeard = next;
    _app?.set('me_chain', next == null ? '' : jsonEncode(next.toJson()));
    notifyListeners();
  }

  /// For a test: what the relay says of Stardust on chain.
  @visibleForTesting
  void seedChain(Map<String, Object?>? j) => _takeChain(j);

  /// Spends and sends by signature as the relay says they ended (`{"dir":"stardust-spent", "ask", "state", …}`).
  final stardustSpent = StreamController<Map<String, dynamic>>.broadcast();

  /// Referring a friend (services/relay/lib/referrals.dart): this person's code, the friends it brought and what they brought.
  // A drawer can open over Friends. Both need the same reply and the
  // directory has just one 'referral:' slot for it.
  Future<Map<String, dynamic>>? _readingReferral;
  Future<Map<String, dynamic>> referral() => _readingReferral ??= () async {
    final generation = _generation;
    try {
      // Verification can change while the first read is in flight. Its
      // listeners share this future, so refresh the answer before any of
      // them cache a pass for the previous verification state.
      while (generation == _generation) {
        final verified = number != null;
        final answer = await _ask({'dir': 'referral?'}, 'referral', key: 'referral:');
        if (generation == _generation && verified == (number != null)) return answer;
      }
      throw MeError('The relay connection changed.');
    } finally {
      if (generation == _generation) _readingReferral = null;
    }
  }();

  /// Enters the code of the friend who referred this person: the relay's answer, `claimed` and `err` in it.
  Future<Map<String, dynamic>> claimReferral(String code) => _ask({'dir': 'referral-claim', 'code': code}, 'referral', key: 'referral:');

  /// Asks the relay how many souls this person has now: a friend's card says some came.
  void askSouls() {
    if (soulsElsewhere) {
      unawaited(soulsFromBox(now: true));
      return;
    }
    _hub?.sayHandles({'dir': 'souls?'});
  }

  /// Whether the app is on one of Uplink's relays other than the box (the nearest, since 0.13.26), where its Stardust,
  /// badges and what it owns are the box's to say, not this relay's (lib/net/official_relays.dart soulsKeptElsewhere).
  bool get soulsElsewhere {
    final hub = _hub;
    return hub != null && soulsKeptElsewhere(hub.url);
  }

  /// How the box is asked for this account's souls message (`POST /stardust/souls`); a test's own otherwise.
  @visibleForTesting
  Future<Map<String, dynamic>> Function()? soulsAsk;

  DateTime? _soulsAskedAt;
  Future<void>? _soulsAsking;

  /// Takes what the box says of this account's Stardust, badges and what it owns, as its souls message would: asked at
  /// each hello, when the relay the app is on says its own count changed, and when [askSouls] is called ([now]: not
  /// held back by the minute between askings otherwise).
  Future<void> soulsFromBox({bool now = false}) {
    final busy = _soulsAsking;
    if (busy != null) return busy;
    final at = DateTime.now(), last = _soulsAskedAt;
    if (!now && last != null && at.difference(last) < const Duration(minutes: 1)) return Future.value();
    _soulsAskedAt = at;
    Future<void> ask() async {
      try {
        final m = await (soulsAsk ?? () => StardustBridgeApi.live().souls())();
        _takeLocked(m['locked']);
        _takeChain(m['chain']);
        _takeSouls(m);
      } catch (_) {
        // Unreachable now: what was kept shows until the next asking.
      } finally {
        _soulsAsking = null;
      }
    }

    return _soulsAsking = ask();
  }

  /// For a test: what the relay says of this person's souls.
  @visibleForTesting
  void seedSouls(int n, [List<String> special = const []]) => _takeSouls({'n': n, 'special': special});

  /// The admin sign-in (lib/ui/market/admin_sign_in.dart): [what] said to the relay, its answer. Only Matt's account
  /// with the admin password is answered (services/relay/lib/handles.dart); the Marketplace's review then takes it.
  Future<Map<String, dynamic>> admin(Map<String, Object?> what) => _ask(what, 'admin', wait: const Duration(seconds: 20));

  /// For a test: [m] heard from the relay server.
  @visibleForTesting
  void hear(Map<String, dynamic> m) => _heard(m);

  /// For a test or a picture of the pages (test/screens_test.dart): what they show, set by hand with no server.
  @visibleForTesting
  void seed({Map<String, String>? links, bool? listed, List<Watched>? watch, List<Joined>? joined, Map<String, String>? ways, bool? ready}) {
    this.links = links ?? this.links;
    this.listed = listed ?? this.listed;
    this.watch = watch ?? this.watch;
    this.joined = joined ?? this.joined;
    this.ways = ways ?? this.ways;
    this.ready = ready ?? this.ready;
    notifyListeners();
  }

  /// Takes everything about this install off the server, and off the phone.
  Future<void> forgetEverything() async {
    try {
      await _ask({'dir': 'forget'}, 'forgotten', wait: const Duration(seconds: 8));
    } finally {
      links = {};
      watch = [];
      joined = [];
      listed = false;
      _app?.setFlag('me_used', false);
      _write();
    }
  }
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
