import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show mapEquals, visibleForTesting;

import '../account/account.dart';
import '../app_state.dart';
import '../chat/kept_lists.dart';
import '../me/me.dart';
import '../platform_info.dart';
import '../plugins/plugin_sync.dart';
import '../sms.dart';
import '../store_build.dart';
import 'account_helper.dart';
import 'inbox.dart';
import 'synced_sign_in.dart';
import 'telegram_approval.dart';

/// The sign-ins to other services ("cURL entries"), synced through the Uplink account so a service signed in to once is
/// signed in to everywhere.
///
/// They come from a sign-in made in the app ([share]) and from the browser extension (apps/extension), which captures
/// those of a signed-in browser. Either is sealed with a key made from the account's recovery words (Me.curlKeep) and
/// kept on the relay, which can't read it. Every device reads them back as it reaches the relay ([pull]) and signs in,
/// with each, to the service it is not signed in to yet ([_apply]).
///
/// **On a phone** nothing has to be done by hand: a network the person switched on on another device
/// (PluginSync.saidOn), and that has a sign-in here, is switched on, what it runs on is fetched, and it is signed in
/// to. One the person switched off is left off, until they sign in to it somewhere again: the last thing they did
/// stands. X is made ready and asks for its passcode, which is never kept. A
/// computer signs in by itself only to what is switched on there, and to Discord.
///
/// One blob per account (keyed by the shared Uplink identity), last writer wins, so whoever writes it reads it first and
/// writes back the rest as it was.
class CurlSync {
  CurlSync._() : phone = PlatformInfo.isAndroid {
    AccountHelper.onShare = (id, cookies) => unawaited(share(id, cookies));
    AccountHelper.onUnshare = (id) => unawaited(unshare(id));
  }
  static final CurlSync instance = CurlSync._();

  /// One of its own, with its own networks and Me (a test).
  @visibleForTesting
  CurlSync.forTest({
    required Iterable<InboxNetwork> Function() networks,
    required Me Function() me,
    bool Function(String pluginId)? saidOff,
    bool Function(String pluginId, Object? kept)? saidOn,
    int Function(String pluginId, Object? kept)? saidOnAt,
    this.phone = false,
  })  : _networks = networks,
        _me = me,
        _saidOff = saidOff ?? ((_) => false),
        _saidOnAt = saidOnAt ?? ((id, kept) => saidOn?.call(id, kept) ?? false ? PluginSyncList.seedOn : 0),
        _syncsPlugins = (() => true);

  /// A phone, which is signed in to what the account's other devices are without being asked.
  final bool phone;

  Iterable<InboxNetwork> Function() _networks = _allNetworks;

  /// Whether the person switched a plugin off, as the plugins' own sync knows it (lib/plugins/plugin_sync.dart).
  bool Function(String pluginId) _saidOff = PluginSync.instance.saidOff;

  /// When they switched it on, here or on another device, by what the account keeps of its plugins too; 0 where the last
  /// they did was not that.
  int Function(String pluginId, Object? kept) _saidOnAt = PluginSync.instance.saidOnAt;

  /// Whether this device takes its plugins from the others at all (Settings › Plugins).
  bool Function() _syncsPlugins = () => PluginSync.instance.enabled;
  Me Function() _me = _theMe;
  static Iterable<InboxNetwork> _allNetworks() => Inbox.instance.networks;
  static Me _theMe() => Me.instance;

  /// The app's choices, set as the app starts: nothing is read or shared before then.
  AppState? _app;
  AppState? get app => _app;
  set app(AppState? a) {
    _app = a;
    // Read again every few minutes while the app runs, not only as the relay says hello or the app comes to the front:
    // a computer's window stays open for days.
    _every?.cancel();
    var ticks = 0;
    if (a != null) {
      _every = Timer.periodic(const Duration(minutes: 2), (_) {
        if (!_me().syncV2 || ++ticks % 5 == 0) {
          unawaited(pull());
          if (identical(KeptLists.instance.app, a)) unawaited(KeptLists.instance.syncLinks());
        }
      });
    }
  }

  Timer? _every;

  /// A [pull] is running. What came meanwhile is seen to once it is done ([_next]): another [pull] asked for, as the
  /// person signs in to one network after the other on a computer while this phone still fetches what the first runs
  /// on, and what a paired computer said ([_ofComputer]).
  bool _busy = false, _missed = false;
  Map<String, SyncedSignIn>? _theirs;

  void _next() {
    _busy = false;
    final theirs = _theirs, app = this.app;
    _theirs = null;
    if (theirs != null && app != null) return unawaited(_ofComputer(app, theirs));
    if (!_missed) return;
    _missed = false;
    unawaited(pull());
  }

  /// What the account keeps: `{v:1, entries:{<serviceId>:{cookies:{name:value}, at:ms, from:'<label>', …}}}`, an entry
  /// as [SyncedSignIn.toJson] writes it. A service signed out of leaves `{gone:ms}` in its entry's place ([unshare]):
  /// when that was, and nothing of the sign-in.
  static const _version = 1;

  /// Brings this device and the account's others into step, as the app starts (the relay's hello) and every few
  /// minutes after:
  ///
  /// - every service kept for the account that this device isn't signed in to is signed in here ([_apply]);
  /// - every service this device is signed in to that the account doesn't keep yet is kept for it ([_push]): a sign-in
  ///   made before sign-ins were shared, made while the relay was away, or whose sharing failed, goes out now, where
  ///   before it was shared only at the moment it was made and never again;
  /// - a paired computer without the account's words (it took the phone's identity but never signed in to the account
  ///   itself, so it cannot open what the account keeps) asks its phone across the link instead, and tells it of its own
  ///   in the same breath ([forComputer]).
  ///
  /// Safe to call on every reconnect: one runs at a time, and once more after it where it was asked for meanwhile.
  Future<void> pull() async {
    final app = this.app;
    // Never in the App Store build, which has none of the networks these sign-ins are for (lib/store_build.dart): what
    // the account keeps is neither read nor written from there, and is left as it is for the account's other devices.
    if (app == null || StoreBuild.on) return;
    if (_busy) {
      _missed = true;
      return;
    }
    _busy = true;
    try {
      // Signed out of here while the relay was away: first, so that nothing of it is read back below.
      await _removeGone(app);
      Map<String, Object?>? kept;
      try {
        kept = await _me().curlKept();
      } catch (_) {
        // The relay away, or a blob this build can't open: nothing to apply from it this time.
      }
      final entries = kept != null && kept['v'] == _version ? (kept['entries'] as Map? ?? const {}).cast<String, Object?>() : const <String, Object?>{};
      final found = <String, SyncedSignIn>{
        for (final e in entries.entries)
          e.key: ?SyncedSignIn.read(e.value),
      };
      // The phone's, on a paired computer: what it holds and what it can read of the account's, newer winning.
      if (Sms.remote) {
        for (final e in (await _ofPhone(await _held(app))).entries) {
          final had = found[e.key];
          if (had == null || e.value.at > had.at) found[e.key] = e.value;
        }
      }
      for (final e in found.entries) {
        final on = _saidOnAt('net${e.key}', kept?['plugins']);
        await _apply(app, e.key, e.value, asked: on > 0, on: on);
      }
      // Nothing kept yet reads as null, as no account key does: the strict reading before writing tells them apart.
      if (kept == null || kept['v'] == _version) await _push(app, kept ?? const {'v': _version});
      TelegramApproval.instance?.read();
    } catch (_) {
      // Whatever went wrong is tried again at the next pull.
    } finally {
      _next();
    }
  }

  /// When an entry was signed out of ([unshare]), in milliseconds; 0 for one that was not.
  static int _goneAt(Object? entry) => entry is Map ? (entry['gone'] as num?)?.toInt() ?? 0 : 0;

  /// The services signed out of here that the account may still keep, and when each was: `<service>:<ms>`, comma
  /// between, until the relay has taken the removal.
  static const _goneKey = 'curl_gone';
  static Map<String, int> _goneOf(AppState app) => {
        for (final e in app.choice(_goneKey, '').split(','))
          if (e.split(':') case [final id, final at] when id.isNotEmpty && int.tryParse(at) != null) id: int.parse(at),
      };
  static void _setGone(AppState app, Map<String, int> gone) => app.set(_goneKey, [for (final e in gone.entries) '${e.key}:${e.value}'].join(','));

  /// Signed out of [serviceId] on this device: its sign-in is removed from what the account keeps. The account's other devices stay signed
  /// in, and do not put it back; a sign-in made after this one is kept as any. Where the relay is away it is done at a
  /// later [pull].
  Future<void> unshare(String serviceId) async {
    final app = this.app;
    if (app == null || StoreBuild.on) return;
    _setGone(app, {..._goneOf(app), serviceId: _now()});
    await _removeGone(app);
  }

  Future<void> _removeGone(AppState app) async {
    final gone = _goneOf(app);
    if (gone.isEmpty) return;
    try {
      final kept = await _me().curlKept(strict: true);
      if (kept != null && kept['v'] != _version) return;
      final entries = Map<String, Object?>.from((kept?['entries'] as Map?)?.cast<String, Object?>() ?? const {});
      var changed = false;
      for (final e in gone.entries) {
        final there = SyncedSignIn.read(entries[e.key]);
        // Nothing kept, or a sign-in made since: left as it is.
        if (there == null || there.at > e.value) continue;
        entries[e.key] = {'gone': e.value};
        changed = true;
      }
      if (changed) await _me().curlKeep({...kept!, 'entries': entries}, fromRead: true);
      // Only what was done: another may have been signed out of meanwhile.
      _setGone(app, {for (final e in _goneOf(app).entries) if (gone[e.key] != e.value) e.key: e.value});
    } catch (_) {
      // No account here, the relay away, or the blob unreadable: again at the next pull.
    }
  }

  /// The sign-ins this device holds now, by service, with when each was made here where this device knows
  /// (`curl_mine_<service>`, set as it shares one; 0 for one made before that was kept).
  Future<Map<String, SyncedSignIn>> _held(AppState app) async {
    final out = <String, SyncedSignIn>{};
    for (final n in _networks()) {
      if (n is! AccountHelper) continue;
      final held = await n.heldSignIn();
      if (held == null) continue;
      // A sign-in made here before sign-ins were shared has no time: it is given the moment it is first met, still
      // working. Kept as it is from then on, so two devices settle rather than take turns writing over each other.
      final key = 'curl_mine_${n.service.id}', seen = 'curl_seen_${n.service.id}';
      var at = int.tryParse(app.choice(key, '0')) ?? 0;
      final hash = _hash(held.cookies);
      if (at == 0 || app.choice(seen, '') != hash) {
        if (at == 0) at = DateTime.now().millisecondsSinceEpoch;
        app.set(key, '$at');
        app.set(seen, hash);
      }
      out[n.service.id] = held.made(at);
    }
    return out;
  }

  /// Keeps for the account every sign-in this device holds that the account doesn't, and replaces one it keeps where
  /// this device's was made later; written once, and only where something changed ([kept] as just read).
  Future<void> _push(AppState app, Map<String, Object?> kept) async {
    final held = await _held(app);
    if (held.isEmpty) return;
    final entries = Map<String, Object?>.from((kept['entries'] as Map?)?.cast<String, Object?>() ?? const {});
    final from = Account.instance.profiles.deviceName;
    final changed = <String>[];
    for (final e in held.entries) {
      final there = SyncedSignIn.read(entries[e.key]);
      if (there != null && there.same(e.value)) continue;
      if (there != null) {
        // The session the account keeps, whole here: kept by a build that wrote its cookies alone (up to 0.16.3), so the
        // phone would go on with it under another browser's name and without the other workspaces. What is missing is
        // added, and it stays made when it was. By its cookies, or by when it was made where they have changed since;
        // then only by the device that made it ([took]).
        final cookies = mapEquals(there.cookies, e.value.cookies);
        final made = e.value.at == there.at && app.choice('curl_took_${e.key}', '') != '${there.at}';
        if ((cookies || made) && e.value.completes(there)) {
          entries[e.key] = e.value.made(there.at).toJson(from: from);
          changed.add(e.key);
          continue;
        }
        // Less of it is known here: not taken away from what is kept, unless it was changed here and that never got out
        // (a workspace signed out of while the relay was away: [share]).
        if (cookies && app.choice('curl_due_${e.key}', '') != '${e.value.at}') continue;
      }
      // Kept already from another device, and this one's is not known to be newer: theirs stands (this device is
      // signed in anyway, and a sign-in made earlier may be the one the service has since turned away).
      if (there != null && e.value.at <= there.at) continue;
      // Signed out of on another device since this one signed in: not kept for the account again by it.
      if (e.value.at <= _goneAt(entries[e.key])) continue;
      entries[e.key] = e.value.toJson(from: from);
      changed.add(e.key);
    }
    if (changed.isEmpty) return;
    // Read again just before writing, as [share] does: what another device kept meanwhile is kept with it.
    final fresh = await _me().curlKept(strict: true) ?? kept;
    if (fresh['v'] != _version) return;
    final merged = Map<String, Object?>.from((fresh['entries'] as Map?)?.cast<String, Object?>() ?? const {});
    for (final id in changed) {
      final there = SyncedSignIn.read(merged[id]), was = SyncedSignIn.read((kept['entries'] as Map?)?[id]);
      // Another device kept this service between the two readings: theirs is the newer.
      if (there != null && (was == null || there.at > was.at)) continue;
      // Or signed out of it.
      if ((held[id]?.at ?? 0) <= _goneAt(merged[id])) continue;
      merged[id] = entries[id];
    }
    await _me().curlKeep({...fresh, 'entries': merged}, fromRead: true);
  }

  /// A short fingerprint of a sign-in's cookies, to know them again without keeping them: SHA-256's first 16 hex digits.
  static String _hash(Map<String, String> cookies) {
    final keys = cookies.keys.toList()..sort();
    return sha256.convert(utf8.encode(jsonEncode([for (final k in keys) [k, cookies[k]]]))).toString().substring(0, 16);
  }

  @visibleForTesting
  static String hashForTest(Map<String, String> cookies) => _hash(cookies);

  /// On the phone, for a paired computer that asks ('signins' across the link): the sign-ins this phone holds, and
  /// those the account keeps where this phone can read them, by service, newer winning. Only a computer paired with
  /// this phone can ask, and the link is sealed end to end (docs/app/desktop.md). The computer says which it holds itself as
  /// it asks (`held`), and this phone signs in with those.
  Future<Map<String, Object?>> forComputer(Map<String, Object?> args) async {
    final app = this.app;
    if (app == null) return const {'entries': <String, Object?>{}};
    final found = <String, SyncedSignIn>{};
    final held = await _held(app);
    // Not waited for: what a network runs on may have to be fetched, and the computer waits for an answer.
    if (_signInsIn((args['what'] is Map ? args['what'] as Map : args)['held']) case final theirs when theirs.isNotEmpty) unawaited(_ofComputer(app, theirs));
    try {
      // Bounded well inside the link's own wait: a slow relay costs the account's entries, never this phone's own.
      final kept = await _me().curlKept().timeout(const Duration(seconds: 6));
      if (kept != null && kept['v'] == _version) {
        for (final e in ((kept['entries'] as Map?) ?? const {}).entries) {
          if (SyncedSignIn.read(e.value) case final entry?) found['${e.key}'] = entry;
        }
      }
    } catch (_) {}
    // What this phone is signed in with now, where the account keeps nothing for it or keeps something older: it works.
    for (final e in held.entries) {
      final had = found[e.key];
      if (had == null || (!had.same(e.value) && e.value.at >= had.at)) found[e.key] = e.value;
    }
    // X's cookies are no use without its passcode, which the computer asks for itself: not sent.
    found.removeWhere((id, _) => _networks().any((n) => n is AccountHelper && n.service.id == id && n.service.passcode));
    return {
      'entries': {for (final e in found.entries) e.key: e.value.toJson()},
    };
  }

  /// On the phone: signs in with what its paired computer holds; once a [pull] that is at it is done.
  Future<void> _ofComputer(AppState app, Map<String, SyncedSignIn> theirs) async {
    if (StoreBuild.on) return;
    if (_busy) {
      _theirs = {...?_theirs, ...theirs};
      return;
    }
    _busy = true;
    try {
      for (final e in theirs.entries) {
        await _apply(app, e.key, e.value, asked: _syncsPlugins(), on: _saidOnAt('net${e.key}', null));
      }
    } catch (_) {
      // Again as the computer next asks.
    } finally {
      _next();
    }
  }

  /// On a paired computer: what its phone answers ([forComputer]), told of what this computer holds ([held]); nothing
  /// where the phone is away or too old to say.
  Future<Map<String, SyncedSignIn>> _ofPhone(Map<String, SyncedSignIn> held) async {
    try {
      return _signInsIn((await Sms.instance.signInsOfPhone(held: {for (final e in held.entries) e.key: e.value.toJson()}))['entries']);
    } catch (_) {
      return const {};
    }
  }

  /// The sign-ins of a link's answer or question, by service.
  static Map<String, SyncedSignIn> _signInsIn(Object? entries) => {
        if (entries is Map)
          for (final e in entries.entries) '${e.key}': ?SyncedSignIn.read(e.value),
      };

  /// Keeps the sign-in to [serviceId] just made on this device for the account's other devices: read, joined and written
  /// back whole (the plugin list and the other entries kept as they are). It is what the network now holds, or [cookies]
  /// where that can't be read. Marked applied here, so this device doesn't sign in with it again.
  Future<void> share(String serviceId, Map<String, String> cookies) async {
    final app = this.app;
    if (app == null || StoreBuild.on) return;
    final n = _networks().where((n) => n.id == serviceId).firstOrNull;
    final held = (n is AccountHelper ? await n.heldSignIn() : null) ?? SyncedSignIn(cookies);
    if (held.cookies.isEmpty) return;
    // When it was made, before the relay is tried: where the relay is away, the next [pull] knows this sign-in from
    // the one the account still keeps, and keeps this one in its place ([_push]). A removal still waiting (signed out,
    // then in again) takes only what was made before it, so it waits until this one is kept.
    final at = _now();
    final hash = _hash(held.cookies);
    app.set('curl_mine_$serviceId', '$at');
    app.set('curl_seen_$serviceId', hash);
    app.set('curl_done_$serviceId', hash);
    app.set('curl_due_$serviceId', '$at');
    // The phone this computer is paired with, at once: it may be the only way there ([pull]).
    if (Sms.remote) unawaited(_ofPhone({serviceId: held.made(at)}));
    try {
      // Another writer may come between the reading and the writing (the switch that goes with this sign-in, another
      // device): read again and written again then, not left for the next [pull], minutes away.
      for (var again = 0;; again++) {
        final kept = await _me().curlKept(strict: true) ?? {'v': _version};
        if (kept['v'] != _version) return;
        final entries = Map<String, Object?>.from((kept['entries'] as Map?)?.cast<String, Object?>() ?? const {});
        // Another sign-in was made here meanwhile, which is kept by its own turn.
        if (again > 0 && app.choice('curl_mine_$serviceId', '') != '$at') return;
        entries[serviceId] = held.made(at).toJson(from: Account.instance.profiles.deviceName);
        try {
          await _me().curlKeep({...kept, 'entries': entries}, fromRead: true);
          break;
        } on MeError catch (e) {
          if (e.code != 'conflict' || again == 3) rethrow;
        }
      }
      // Kept in the old one's place: nothing of it is left to remove. Not a sign-out made since.
      _setGone(app, {for (final e in _goneOf(app).entries) if (e.key != serviceId || e.value > at) e.key: e.value});
      app.set('curl_applied_$serviceId', '$at');
      if (app.choice('curl_due_$serviceId', '') == '$at') app.set('curl_due_$serviceId', '');
    } catch (_) {
      // The relay away, or the blob unreadable: not written over; the next [pull] keeps it.
    }
  }

  /// The sign-in to [serviceId] the account keeps, for the person to sign in with; null where there is none. Google
  /// Messages' ('gmessages', GMFB-10) are read here rather than applied: pairing makes Google ask for an emoji on the
  /// phone, so it is started by the person, from Google Messages' setup (lib/gm/google_signin_flow.dart).
  Future<SyncedSignIn?> entryOf(String serviceId) async {
    try {
      final kept = await _me().curlKept();
      if (kept == null || kept['v'] != _version) return null;
      return SyncedSignIn.read((kept['entries'] as Map? ?? const {})[serviceId]);
    } catch (_) {
      return null;
    }
  }

  /// Signs this device in to [serviceId] with [one], a sign-in the account keeps, unless it is signed in already or this
  /// one was tried before (`curl_applied_<service>` holds the time of the last one applied). [asked]: the person has the
  /// network on on another device, so a phone switches it on for this. [on]: when they switched it on ([_saidOnAt]).
  Future<void> _apply(AppState app, String serviceId, SyncedSignIn one, {required bool asked, required int on}) async {
    final n = _networks().where((n) => n.id == serviceId).firstOrNull;
    if (n is! AccountHelper) return; // only cookie-login helpers can take cURL entries
    final cookies = one.cookies, at = one.at;
    final appliedKey = 'curl_applied_$serviceId', triedKey = 'curl_tried_$serviceId', doneKey = 'curl_done_$serviceId', failedKey = 'curl_failed_$serviceId';
    final already = int.tryParse(app.choice(appliedKey, '0')) ?? 0;
    final hash = _hash(cookies);

    // Already signed in on this device: note we've seen this entry and leave the live session alone. Signed out of it
    // later, these same cookies are not signed in again.
    if (n.state == InboxState.signingIn) return; // under way by another way: looked at again at the next fetch
    if (n.state == InboxState.ready) {
      if (at > already) app.set(appliedKey, '$at');
      app.set(triedKey, hash);
      app.set(doneKey, hash);
      return _addOthers(app, n, one);
    }
    // Switched off by the person, here or on another of their devices: left off. Not a switch that is off only because
    // the app settled it so: every network a device finds no session of at its first start is settled off
    // (Inbox._startOne), and that was taken for the person's choice, so a computer never signed in with what the phone
    // had (GMFB-69). On a phone, not one they switched on again since, by signing in to it on another device: the switch
    // here cannot follow by itself (PluginSync leaves off what has to be fetched), and stayed off for good.
    final again = phone && on > PluginSyncList.seedOn;
    if (!again && app.choice('inbox_on_$serviceId', '') == 'off' && (app.choice(Inbox.offByHandKey(serviceId), '') == 'hand' || _saidOff('net$serviceId'))) return;
    // These very cookies signed in with here before, and since signed out of: not again, whatever time they carry. Only
    // another sign-in, made somewhere since, is tried. (`curl_tried` alone, from a build that kept nothing else, was
    // set before the sign-in was asked for and stayed whether it worked or not: it is a sign-in that worked only where
    // the entry was also marked applied, which a failure never was.)
    if (app.choice(doneKey, '') == hash) return;
    if (app.choice(triedKey, '') == hash && at <= already) return;
    // Tried and not signed in (below): again later, a few times, further apart each time.
    final failed = _Failed.read(app.choice(failedKey, ''));
    if (failed.hash == hash && !failed.due(_now())) return;
    // Nothing newer than what we last signed in with, and not currently signed in: the cookies likely expired the
    // same way here; try again only when the extension has captured fresher ones.
    if (at <= already && already > 0) return;

    // Not started yet (a plugin switched off, or never started): switch it on so its helper runs, then sign in.
    // What it runs on is fetched first where it isn't here, and waited for; a fetch that fails goes on at the next pull.
    final byItself = phone && asked && n.canConnect;
    if (n.service.passcode ? !byItself : !(n.enabled || byItself || n.id == 'discord')) return;
    if (n.state == InboxState.unavailable) await Inbox.instance.enable(n);
    // X also needs its passcode, which only the person can give: it is ready for it, and its sign-in screen offers this.
    if (n.service.passcode) {
      n.waitsForPasscode = true;
      return;
    }
    // A helper just started takes a moment to say it is up: wait for it, rather than give up on this entry until the
    // next pull (the reason a synced Discord never signed in on a phone, 2026-11-21).
    for (var i = 0; i < 40 && n.state == InboxState.unavailable; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (n.state != InboxState.signedOut) return; // helper not in this build

    if (await n.signInSynced(one)) {
      took(serviceId, one);
      return _addOthers(app, n, one, justIn: true);
    }
    // Not signed in: the service turned the cookies away, or nothing was wrong with them at all (the helper not up
    // yet, no connection that moment, the service slow to answer). The two can't be told apart from here, and one try
    // used to be the only one these cookies ever got on this device, so a computer that was offline for it stayed at
    // "Sign in" for good.
    app.set(failedKey, _Failed(hash, failed.hash == hash ? failed.times + 1 : 1, _now()).words);
  }

  /// This device was signed in to [serviceId] with [one], by itself or by the person. It counts as made when it was made,
  /// not now, so that this device's copy never takes the place of the one it came from ([_push]).
  void took(String serviceId, SyncedSignIn one) {
    final app = this.app, hash = _hash(one.cookies);
    if (app == null) return;
    app.set('curl_tried_$serviceId', hash);
    app.set('curl_done_$serviceId', hash);
    app.set('curl_applied_$serviceId', '${one.at}');
    app.set('curl_failed_$serviceId', '');
    if (one.at <= 0) return;
    app.set('curl_mine_$serviceId', '${one.at}');
    app.set('curl_seen_$serviceId', hash);
    app.set('curl_took_$serviceId', '${one.at}');
  }

  /// On a phone signed in to [n]: adds the workspaces of [one] that aren't here (Slack's, each with a token of its own).
  /// Each is added once, so one signed out of here stays away; one that was turned away is tried again as a sign-in is
  /// ([_Failed]). `curl_others_<service>` has the fingerprints of those dealt with. [justIn]: [one] itself was signed in
  /// with this moment, and only its [SyncedSignIn.others] are left.
  Future<void> _addOthers(AppState app, AccountHelper n, SyncedSignIn one, {bool justIn = false}) async {
    if (!phone || one.others.isEmpty) return;
    final key = 'curl_others_${n.id}';
    final done = {...app.choice(key, '').split(',')}..remove('');
    String mark(SyncedSignIn s) => _hash({'token': s.cookies['token'] ?? ''});
    final here = await n.heldSignIn();
    done.addAll([if (justIn) mark(one), if (here != null) for (final s in here.each) mark(s)]);
    for (final s in one.each) {
      final hash = mark(s), failedKey = '${key}_$hash';
      final failed = _Failed.read(app.choice(failedKey, ''));
      if (n.state != InboxState.ready || done.contains(hash) || (failed.times > 0 && !failed.due(_now()))) continue;
      if (await n.signInSynced(s)) {
        done.add(hash);
        app.set(failedKey, '');
      } else {
        app.set(failedKey, _Failed(hash, failed.times + 1, _now()).words);
      }
    }
    if (app.choice(key, '') != done.join(',')) app.set(key, done.join(','));
  }

  /// The time now, in milliseconds; a test's own.
  @visibleForTesting
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;
  int _now() => now();
}

/// A synced sign-in that was tried on this device and did not sign in: which cookies (their fingerprint), how many
/// times, and when last. Kept as `hash:times:at`.
class _Failed {
  const _Failed(this.hash, this.times, this.at);
  final String hash;
  final int times, at;

  static _Failed read(String words) {
    final p = words.split(':');
    if (p.length != 3) return const _Failed('', 0, 0);
    return _Failed(p[0], int.tryParse(p[1]) ?? 0, int.tryParse(p[2]) ?? 0);
  }

  String get words => '$hash:$times:$at';

  /// How long after each failure the next try waits: five tries in all, over about a day.
  static const waits = [Duration(minutes: 5), Duration(minutes: 30), Duration(hours: 3), Duration(hours: 20)];

  /// Whether it is time to try again: never once every wait has been used.
  bool due(int now) => times > 0 && times <= waits.length && now - at >= waits[times - 1].inMilliseconds;
}
