import 'dart:async';
import '../l10n/words.dart';
import '../platform_info.dart';
export '../friends/names.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'cosmetics.dart';
import 'own_links.dart';
import 'picture_make.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show stardustKept, stardustOnChain;
import 'package:uplink_crypto/account_crypto.dart' show AccountCrypto;
import '../app_core.dart';
import '../app_state.dart';
import '../invites/invite_seal.dart' show WaitingInvite;
import '../invites/text_invites.dart';
import '../inbox/curl_sync.dart';
import '../inbox/telegram_approval.dart';
import '../chat/kept_lists.dart';
import 'package:uplink_routes/carrier.dart';

import 'package:uplink_crypto/crypto.dart';
import 'name_chain.dart';
import '../wallet/rpc.dart' show ChainRpc;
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
  const Network(this.id, this.name, this.hue, this.mark, {required this.signIn, this.example = 'username', this.where = '', this.soon = false, bool? follows})
    : _follows = follows;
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
  bool get follows => _follows ?? (!signIn && !soon);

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
List<Network> get openNetworks => [
  for (final n in networks)
    if (!n.soon) n,
];

/// The network with [id]; the first of [networks] where there is none, so a caller always has one to draw.
Network networkOf(String id) => networks.firstWhere((n) => n.id == id, orElse: () => networks.first);

/// A handle as it is compared: no "@" in front, no spaces around, lower case (the server's `Handles.tidy`).
String tidyHandle(String handle) => core.handleTidy(handle);
bool handleFits(String network, String handle) => core.handleFits(network, handle);
String tidyNumber(String typed) => core.handleNumber(typed).number;
bool numberFits(String number) {
  final n = core.handleNumber(number);
  return n.number == number && n.whole;
}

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

  final _waiting = <String, Completer<Map<String, dynamic>>>{};

  _ProfileCore? _profile;
  _ProfileCore get _mine {
    // Some pages can run on their own before the app signs in.
    if (_profile == null) unawaited(start(MemoryMeStore(), ValueNotifier(0), () => null));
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
    _routes?.removeListener(_attach);
    _profile?.end();
    _app = app;
    _seat = core ?? hub()?.core;
    if (core == null && _seat != null) _seat!.keepAccount(app, of: this);
    _hubNow = hub;
    _needHub = needHub;
    _routes = routes..addListener(_attach);
    final current = _profile = _ProfileCore(this, seat.running);
    _attach();
    await current.begin(app);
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
    _mine.engine.profileHub(hub?.link).ignore();
    if (hub == null) return;
    _sub = hub.handles.listen(_heard);
    void changed() {
      if (hub.state.value != CarrierState.up) _resetRequests();
    }

    _stateListener = changed;
    hub.state.addListener(changed);
    changed();
  }

  void wake() {
    _woken = true;
    _profile?.engine.profileWake().ignore();
  }

  /// Whether the relay server is connected now.
  bool get reachable => _hub != null && _hub!.state.value == CarrierState.up;

  /// What the relay says, by its `dir`: an answer goes to whoever waits for it ([_waiting]); the rest change what is
  /// kept here.
  bool syncV2 = false;

  /// Counted up as the relay is connected anew or no more, or the account's words change.
  int _generation = 0;
  final _hints = <int>{};
  Timer? _refresh;
  void Function()? onPortableSync;

  /// Told when the record that lib/account/shared_choices.dart keeps may have changed, and as the relay is reached.
  void Function()? onSharedChoices;

  /// Reads that record now: whether this device's choices are the account's as it stands, or there is no account to ask.
  Future<bool> Function()? readShared;

  void _resetRequests() {
    _generation++;
    _seat?.running.accountAfresh().ignore();
    _refresh?.cancel();
    _refresh = null;
    _hints.clear();
    syncV2 = false;
    for (final c in _waiting.values.toList()) {
      if (!c.isCompleted) c.completeError(MeError.unheard('The relay connection changed.'));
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

        _takeSouls(m);
        final syncing =
            Future.wait<void>([
              KeptLists.instance.syncLinks(),
              KeptLists.instance.pull().then<void>((_) {}),
              CurlSync.instance.pull(),
              PluginSync.instance.sync().then((_) => TelegramApproval.instance?.read()),
            ]).then<void>(
              (_) {},
              onError: (Object error) {
                debugPrint('Account sync will retry on reconnect: $error');
              },
            );
        if (!_firstSync.isCompleted) _firstSync.complete(syncing);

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

      case 'admin':
        _waiting.remove('${m['dir']}:')?.complete(m);

      case 'keep':
      case 'kept':
      // The account's synced blob (the extension's cURL entries and the plugin list: lib/inbox/curl_sync.dart,
      // lib/plugins/plugin_sync.dart). Without these the relay's answer reached nobody, so [curlKept] and [curlKeep]
      // timed out every time and no device ever read or wrote what the extension synced.
      case 'curl-keep':
      case 'curl-kept':
        _waiting.remove('${m['dir']}:${network ?? ''}')?.complete(m);
      case 'err':
        final about = m['about'] as String?;
        // An error about a name asked of another relay is lib/net/homes.dart's.
        if (about == 'whois' && m['at'] != null) break;
        final error = MeError((m['err'] as String?) ?? 'That did not work.', code: m['code'] as String?);
        for (final key in ['$about:${network ?? ''}']) {
          final c = _waiting.remove(key);
          if (c != null && !c.isCompleted) c.completeError(error);
        }
    }
    notifyListeners();
  }

  /// Who is asked in place of the relay server: the phone, on a paired computer ([followPhone]); or a stand-in where a
  /// page is drawn with no server (test/me/number_screen_test.dart). Its answer, or its [MeError].
  Future<Map<String, dynamic>> Function(Map<String, Object?> what)? _asking;
  Future<Map<String, dynamic>> Function(Map<String, Object?> what)? get asking => _asking;

  @visibleForTesting
  set asking(Future<Map<String, dynamic>> Function(Map<String, Object?> what)? stand) {
    _asking = stand;
    if (stand != null && _hub == null) {
      _standIn = true;
      unawaited(_mine.request('state'));
    }
  }

  bool _standIn = false;

  /// Why the phone could not be asked, on a computer ([followPhone]); null once it answered.
  String? phoneSaid;

  /// On a paired computer: makes [phone] who is asked ([asking]; Sms.me) and reads how things stand there, so
  /// Settings › Me is as the phone has it and the number is verified through the phone. The computer has no
  /// conversation with the relay server of its own; the phone's install is the one a number belongs to, so the code
  /// is texted to it and checked as its.
  Future<void> followPhone(Future<Map<String, dynamic>> Function(Map<String, Object?> what) phone) async {
    _standIn = false;
    _asking = (what) async {
      try {
        return await phone(what);
      } on MeError {
        rethrow;
      } catch (e) {
        throw MeError(_words(e));
      }
    };
    if (_profile == null) {
      await start(MemoryMeStore(), ValueNotifier(0), () => null);
    }
    await _mine.request('state');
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
        await setListed(what['on'] == true);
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
        return {
          'left': await TextInvites().leave([
            for (final n in who)
              if (n is String) TextInvitee('', n),
          ], invite),
        };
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
    if (hub == null || !hub.sayHandles(what)) return Future.error(MeError.unheard('The relay server is unavailable.'));
    _app?.setFlag('me_used', true);
    final done = _waiting[key] = Completer<Map<String, dynamic>>();
    return done.future.timeout(
      wait,
      onTimeout: () {
        if (identical(_waiting[key], done)) _waiting.remove(key);
        throw MeError.unheard('The relay server did not answer.');
      },
    );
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
      lent: Sms.paired && app.choice('acct_address', '').isEmpty,
      relay: _hub?.roomsAt ?? _hub?.url ?? '',
      numbers: syncV2,
    );
  }

  Future<core.RelayWords> _askKept(String ask, Duration within) async {
    final what = (jsonDecode(ask) as Map).cast<String, Object?>(), rid = what['rid'];
    try {
      return (said: jsonEncode(await _ask(what, what['dir'] as String, key: rid == null ? null : 'sync:#$rid', wait: within)), code: '');
    } on MeError catch (e) {
      return (said: null, code: e.unheard || e.code == 'busy' ? '' : e.code ?? 'refused');
    }
  }

  /// Reads the lists (0) or the blob (1); none where nothing is kept, and without [strict] where it can't be used.
  Future<Map<String, Object?>?> _readKept(int index, {required bool strict}) async {
    try {
      final said = await seat.forAccount((core, work) => core.keptRead(work, index));
      return said == null ? null : (jsonDecode(said) as Map).cast<String, Object?>();
    } on KeptFault catch (e) {
      const quiet = {core.KeptNot.unreadable, core.KeptNot.old, core.KeptNot.lost, core.KeptNot.noAccount};
      if (!strict && quiet.contains(e.not)) return null;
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
  String get goodListsKey => _goodListsKey.isNotEmpty && _goodListsKey == _app?.choice('kept_key', '') ? _goodListsKey : '';
  String _goodListsKey = '';

  /// Keeps the lists' key, which the core made or took: each install makes one of its own (the private key is in Android's
  /// keystore, which never hands it out).
  void _listsKey(String own, String before, {required bool good, required bool taken}) {
    final app = _app, was = goodListsKey;
    if (app == null) return;
    if (app.choice(listsKeyBefore, '') != before) app.keep(listsKeyBefore, before);
    if (app.choice('kept_key', '') != own) app.set('kept_key', own);
    _goodListsKey = good ? own : '';
    if (goodListsKey != was) onListsKey?.call();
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
  Future<Map<String, Object?>?> kept({bool strict = false}) async {
    if (_hub != null) return _readKept(0, strict: strict);
    if (strict) throw MeError('List sync is unavailable.');
    return null;
  }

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
    if (typed == null || typed.trim().isEmpty) return null;
    final words = AccountCrypto.tidyWords(typed);
    if (!AccountCrypto.validWords(words)) return null;
    // Forgotten while the words were being read ([forgetCurlKey]): they are of before, and nothing is made of them.
    if (reads != _curlKeyReads) return null;
    // Made meanwhile by another who asked: one is kept, and every asker given it.
    return _curlKeyCache ??= curlKeyOf(words);
  }

  /// The account blob's key for the account words [words] (tidied and valid): the one [_curlKey] keeps, on its own for
  /// a test of what is sealed with it (test/plugins/plugin_sync_test.dart).
  static Uint8List curlKeyOf(List<String> words) => AccountCrypto.hkdf(AccountCrypto.seedOf(words), 'ghost-account v1', 'ghost curl v1');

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
        return reads == _curlKeyReads && kept != null && kept.length == 64 ? NetCrypto.unhex(kept) : null;
      }
      final words = AccountCrypto.tidyWords(typed);
      if (!AccountCrypto.validWords(words)) return null;
      if (reads != _curlKeyReads) return null;
      return mineKeyOf(words);
    } catch (_) {
      return null;
    }
  }

  /// [mineKey] for the account words [words].
  static Uint8List mineKeyOf(List<String> words) => AccountCrypto.hkdf(AccountCrypto.seedOf(words), 'ghost-account v1', 'ghost mine v1');

  /// Where a page in a browser keeps [mineKey] in the words' place. It can't be turned back into the words, and opens
  /// none of the account's other keys; but it opens the copies the account's devices pass each other of what is said
  /// with friends by username, both ways, for as long as the account lasts, since it never changes. Whoever takes it
  /// from a browser can read those copies as they pass through the relay.
  static const mineSecret = 'account_mine';

  /// Forgets the cached cURL key (on sign-out, when the account's words change).
  void forgetCurlKey() {
    _resetRequests();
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
  Future<Map<String, Object?>?> curlKept({bool strict = false}) async {
    if (_hub != null) return _readKept(1, strict: strict);
    if (strict) throw MeError('No Uplink account on this device.');
    return null;
  }

  // --- a username

  /// This install's username on the relay server, as the person typed it; null where none is claimed.
  /// Whether this install's own record is loaded ([start]): nothing is known of its username before.
  bool get started => _app != null;

  String? get username => _profile?.profile?.username.ifEmptyNull;

  /// The introduction is per local account, independent of renaming or
  /// regenerating a callsign. Merely building a profile tile does not count.
  bool hasSeenCallsign(String owner) => owner == callsignOwner && (_profile?.profile?.seen ?? false);
  Future<void> markCallsignSeen(String owner) => _mine.engine.profileNotesSeen(owner);
  String get callsignOwner => _profile?.profile?.owner ?? '';
  String callsignKey(String owner) => owner == callsignOwner ? _profile?.profile?.notes ?? owner : owner;
  Future<void> setCallsignKey(String owner, String key) => _mine.engine.profileSetNotes(owner, key);

  String get displayName => _profile?.profile?.name ?? '';
  String get shownName => _profile?.profile?.shown ?? '';
  String get bio => _profile?.profile?.bio ?? '';
  String get picture => _profile?.pictures?.small ?? '';
  String get pictureSharp => _profile?.pictures?.sharp ?? '';
  String get pictureOwn => _profile?.pictures?.large ?? '';
  String get banner => _profile?.pictures?.banner ?? '';
  List<String> get picturesPast => _profile?.pictures?.past ?? const [];
  static const pastMost = 6;
  static const statusMost = 80;
  String get status => _profile?.profile?.status ?? '';
  bool get shareLinks => _profile?.profile?.shares ?? false;
  List<OwnLink> get ownLinks => OwnLink.listOf(jsonDecode(_profile?.profile?.own ?? '[]')) ?? const [];
  String get presenceMode => _profile?.profile?.mode ?? 'online';
  static const presenceModes = ['online', 'away', 'busy', 'invisible'];
  Cosmetics get cosmetics => Cosmetics.fromJson(jsonDecode(_profile?.profile?.worn ?? '{}')) ?? Cosmetics.none;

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

  // --- this person's profile kept the same on each of the account's devices ------------------------------------------

  // The
  // profile was put in place on a device once, as it signed in (Account.apply), and each kept its own after: friends
  // were told a change, the account's other devices never. Now each change made here is stamped by its part and told
  // to them, and a newer part one of them tells is taken in ([takeOwn]).

  /// A callsign changed on one device and a bio edited on another both survive.
  static const ownParts = ['words', 'picture', 'banner', 'callsign'];
  static const sealedParts = ['words', 'callsign'];

  int ownAt(String part) => _profile?.profile?.parts.where((it) => it.part == part).firstOrNull?.at ?? 0;

  /// The parts changed here, as they change: what the account's other devices are to be told.
  Stream<String> get ownChanged => _ownChanged.stream;
  final _ownChanged = StreamController<String>.broadcast();

  Future<List<Map<String, Object>>> ownPieces(String part) async => [
    for (final text in await _mine.engine.profilePart(part)) (jsonDecode(text) as Map).cast<String, Object>(),
  ];
  Future<bool> takeOwn(String part, int at, Map said) => _mine.engine.profileTake(part: part, at: at, said: jsonEncode(said));

  /// The sealed account record. Conflicts are read again before another write.

  Future<void> syncOwnWords() async {
    final generation = _generation;
    for (var attempt = 0; attempt < 3 && generation == _generation; attempt++) {
      try {
        final kept = await curlKept(strict: true);
        if (generation != _generation || (kept != null && kept['v'] != 1)) return;
        final next = await _mine.engine.profileRecord(kept == null ? null : jsonEncode(kept));
        if (next == null || generation != _generation) return;
        await curlKeep((jsonDecode(next) as Map).cast<String, Object?>(), fromRead: true);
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
    final got = await _mine.ask('badges', ids: ids, names: usernames);
    // The special badges come with it (lib/ui/people/special_badges.dart).
    Map<String, List<String>> lists(Object? m) => {
      if (m is Map)
        for (final e in m.entries)
          if (e.value is List)
            '${e.key}'.toLowerCase(): [
              for (final b in e.value as List)
                if (b is String) b,
            ],
    };
    Map<String, String> ones(Object? m) => {
      if (m is Map)
        for (final e in m.entries)
          if (e.value is String) '${e.key}'.toLowerCase(): e.value as String,
    };
    onSpecial?.call(ids, usernames, lists(got['special']), lists(got['specialNames']), ones(got['show']), ones(got['showNames']));
    return (
      ids: {
        for (final x in (got['ids'] as List? ?? const []))
          if (x is String) x,
      },
      names: {
        for (final x in (got['names'] as List? ?? const []))
          if (x is String) x.toLowerCase(),
      },
    );
  }

  Future<({String id, String key})?> whois(String name) => _mine.whois(tidyHandle(name));
  NameOnChain? chainSaid(String name) => _profile?.verdicts[tidyHandle(name)];
  String? get ownChain => _profile?.profile?.chain;
  Future<String?> heldName() async => (await _mine.request('name')).ifEmptyNull;
  static const relayName = 'me_relay', namesName = 'me_names', takenName = 'me_name_taken', givenUpName = 'me_names_none';
  ({String name, String relay})? get nameTaken {
    final now = _profile?.profile;
    return now?.taken == null ? null : (name: now!.taken!, relay: now.takenAt!);
  }

  static bool oneDirectory(String a, String b) => core.usernameDirectory(a, b);
  @visibleForTesting
  NetSigner? nameSigner;
  @visibleForTesting
  Duration chainLook = const Duration(seconds: 30);
  @visibleForTesting
  int chainLooks = 20;
  @visibleForTesting
  Future<void> toChain() => _mine.engine.profileChain();
  @visibleForTesting
  Future<void> relayGreeted(String url) => _mine.engine.profileGreeted(url);

  static String nameKeyOf(String name) => core.usernameHash(name);

  /// The address to open in a browser to sign in on [network] and prove the account. The link itself arrives
  /// later, when the sign-in is done ([links] changes).
  Future<String> signInAddress(String network) async => (await _mine.ask('link', network: network))['url'] as String;
  Future<({String handle, Map<String, String> about})?> signInWith(
    String network,
    Future<bool> Function(String url) open, {
    Duration wait = const Duration(minutes: 10),
  }) async {
    try {
      final got = await _mine.ask('signin', network: network, open: open);
      return (
        handle: got['handle'] as String,
        about: {
          if (got['about'] case final Map about)
            for (final e in about.entries)
              if (e.value is String) '${e.key}': e.value as String,
        },
      );
    } on MeError catch (e) {
      if (e.code == 'browser') return null;
      rethrow;
    }
  }

  Future<String> proofCode(String network, String handle) async => (await _mine.ask('proof', network: network, handle: handle))['code'] as String;
  Future<void> check(String network, String handle) => _mine.request('check', network: network, handle: handle);
  Future<String> textCode(String number) async => (await _mine.ask('text', handle: number))['handle'] as String;
  Future<void> tryCode(String number, String code) => _mine.request('code', handle: number, code: code);
  Future<void> unlink(String network) => _mine.request('unlink', network: network);
  Future<void> setListed(bool on) => _mine.engine.handleListed(on, false);
  Future<void> takeListed(bool on) => _mine.engine.handleListed(on, true);
  bool get listedChosen => _app?.flag('me_listed_chosen', fallback: false) ?? false;
  static List<String> split(String text) => core.handleSplit(text);
  static const maxWatch = 5000;
  Future<int> addWatch(String network, Iterable<String> handles) => _mine.engine.handleWatch(network, handles.toList());
  Future<void> removeWatch(Watched w) => _mine.engine.handleRemove((network: w.network, handle: w.handle));
  Future<int> importFollows(String network) async => int.parse(await _mine.request('follows', network: network));
  Future<void> markSeen() => _mine.engine.handleSeen();

  // --- souls

  /// This person's souls, and the special badges given them, as the relay last said (kept, so they show at once).
  int get souls => _soulsHeard ?? int.tryParse(_app?.choice('me_souls', '0') ?? '0') ?? 0;
  List<String> get special => _profile?.held?.special ?? const [];
  List<String> get packs => _profile?.held?.packs ?? const [];
  List<String> get owned => _profile?.held?.owned ?? const [];
  List<String> get held => _profile?.held?.held ?? const [];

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
    _takeSouls(got);
    await _mine.engine.profileHoldings(jsonEncode(got));
  }

  /// Forgets what was bought, for a test.
  @visibleForTesting
  Future<void> forgetOwned() async {
    await _profile?.engine.profileHoldings('{"owned":[]}');
  }

  /// Forgets the packs the relay gave, for a test.
  @visibleForTesting
  Future<void> forgetPacks() async {
    final profile = _profile;
    if (profile == null) return;
    _app?.set('me_packs', '');
    await profile.engine.changed(profile._part, 'me_packs', '');
    await profile.engine.profileHoldings('{}');
  }

  int? _soulsHeard;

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
  String? get showcase => _profile?.held?.showcase;

  /// Shows [badge] beside this person's name everywhere (one of [special]; '' for their highest), told to the relay.
  Future<void> setShowcase(String badge) async {
    await _mine.request('showcase', handle: badge);
  }

  /// Souls or badges given and not yet shown, oldest first, for the app to say so (lib/ui/people/souls.dart), which takes them
  /// ([takeGifts]) and so tells the relay they were shown.
  final gifts = ValueNotifier<List<SoulsGift>>(const []);

  /// Adds [more] to [gifts], passing over one that is there already by its id.
  void _gave(List<SoulsGift> more) {
    final have = {for (final g in gifts.value) ?g.id};
    final fresh = [
      for (final g in more)
        if (g.id == null || !have.contains(g.id)) g,
    ];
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

  /// The balance is shown here. The profile feed delivers changes of badges and packs.
  void _takeSouls(Map<String, dynamic> m) {
    final n = m['n'] ?? m['souls'];
    if (n is int && n != souls) {
      _soulsHeard = n;
      _app?.set('me_souls', '$n');
      notifyListeners();
    }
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
  ChainStardust? get chain {
    final kept = _chainHeard ?? _app?.choice('me_chain', '') ?? '';
    return kept == _chainOf ? _chain : _chain = stardustOnChain(_chainOf = kept);
  }

  /// What was heard of it since the app began, as it is kept, and what was last read.
  String? _chainHeard, _chainOf;
  ChainStardust? _chain;

  /// The relay's word on Stardust on chain: none said is v2 off.
  void _takeChain(Object? j) {
    final was = chain, next = j == null ? null : stardustOnChain(jsonEncode(j));
    final kept = _chainHeard = next == null ? '' : stardustKept(next);
    if (kept == (was == null ? '' : stardustKept(was))) return;
    _app?.set('me_chain', kept);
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
  Future<Map<String, dynamic>> referral() => _mine.ask('referral?');
  Future<Map<String, dynamic>> claimReferral(String code) => _mine.ask('referral-claim', code: code);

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
        final m = await (soulsAsk ?? StardustV2.instance.account)();
        _takeLocked(m['locked']);
        _takeChain(m['chain']);
        _takeSouls(m);
        await _mine.engine.profileHoldings(jsonEncode(m));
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
  Future<void> seedSouls(int n, [List<String> special = const []]) async {
    _takeSouls({'n': n});
    if (_profile != null || special.isNotEmpty) await _mine.engine.profileHoldings(jsonEncode({'special': special}));
  }

  /// The admin sign-in (lib/ui/market/admin_sign_in.dart): [what] said to the relay, its answer. Only Matt's account
  /// with the admin password is answered (services/relay/lib/handles.dart); the Marketplace's review then takes it.
  Future<Map<String, dynamic>> admin(Map<String, Object?> what) => _ask(what, 'admin', wait: const Duration(seconds: 20));

  /// For a test: [m] heard from the relay server.
  @visibleForTesting
  Future<void> hear(Map<String, dynamic> m) async {
    _heard(m);
    if (m.containsKey('owned') || m.containsKey('packs') || m.containsKey('special')) await _mine.engine.profileHoldings(jsonEncode(m));
  }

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
