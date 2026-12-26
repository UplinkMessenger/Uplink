import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' show chatLinksJoined;

import '../app_state.dart';
import '../inbox/chat_links.dart';
import '../me/me.dart';
import '../sms.dart';

/// Uplink's own lists of what was archived or deleted where the network itself could not do it, kept on the person's
/// Uplink account too: a network's chats archived, deleted, pinned or with messages
/// deleted in Uplink alone (lib/inbox/inbox.dart's lists), and the conversations and texts deleted beside Google
/// Messages that Android would not let go of (android Store.kt's hidden_threads and hidden_msgs).
///
/// Kept on the relay sealed with a key only this install has (Me.keep), so the relay holds what it can't read. Read
/// back as Uplink reaches the relay and joined with what is here: an item deleted on either side stays deleted.
class KeptLists {
  KeptLists._();
  static final KeptLists instance = KeptLists._();

  /// One of its own, reading and writing the account's copy with [read] and [write] (a test).
  @visibleForTesting
  KeptLists.forTest({required Future<Map<String, Object?>?> Function() read, required Future<void> Function(Map<String, Object?>) write})
      : _read = read,
        _write = write;

  /// The account's copy, read and written: Me's.
  Future<Map<String, Object?>?> Function() _read = () => Me.instance.kept(strict: true);
  Future<void> Function(Map<String, Object?>) _write = (what) => Me.instance.keep(what);

  // The legacy lists key is generated per installation and may not yet
  // have been backed up when another device signs in. Mirror only chat
  // links in the account-encrypted document shared by signed-in devices.
  Timer? _linksRetry;
  Future<void>? _linkRun;
  bool _again = false;
  int _linkFailures = 0;

  void linksChanged() {
    if (_account.isEmpty) return;
    _linksRetry?.cancel();
    _linksRetry = Timer(const Duration(milliseconds: 350), () => unawaited(syncLinks()));
  }

  Future<void> syncLinks() {
    if (_account.isEmpty) return Future.value();
    if (_linkRun != null) {
      _again = true;
      return _linkRun!;
    }
    return _linkRun = _syncLinks().whenComplete(() {
      _linkRun = null;
      if (_again) {
        _again = false;
        linksChanged();
      }
    });
  }

  Future<void> _syncLinks() async {
    final account = _account;
    final state = app!;
    final joined = state.choice('acct_joined', '');
    bool valid() => identical(state, app) && account == _account && joined == state.choice('acct_joined', '');
    _linksRetry?.cancel();
    try {
      if (!await Me.instance.curlReady() || !valid()) return;
      await exchangeLinks(state, valid, () => Me.instance.curlKept(strict: true),
          (next) => Me.instance.curlKeep(next, fromRead: true));
      _linkFailures = 0;
    } catch (_) {
      if (valid()) {
        final delay = 2 << min(7, _linkFailures++);
        _linksRetry = Timer(Duration(seconds: delay), () => unawaited(syncLinks()));
      }
    }
  }

  @visibleForTesting
  static Future<void> exchangeLinks(AppState state, bool Function() valid,
      Future<Map<String, Object?>?> Function() read,
      Future<void> Function(Map<String, Object?>) write) async {
    for (var attempt = 0; attempt < 3 && valid(); attempt++) {
      final doc = await read();
      if (!valid() || (doc != null && doc['v'] != 1)) return;
      final remote = doc?['chatLinks'] ?? '';
      if (remote is! String) return;
      final local = state.choice(ChatLinks.key, '');
      final merged = chatLinksJoined(local, remote);
      if (merged != local) {
        state.set(ChatLinks.key, merged);
        ChatLinks.instance.heard();
      }
      if (!valid() || merged == remote) return;
      try {
        await write({'v': 1, 'entries': const <String, Object?>{}, ...?doc, 'chatLinks': merged});
        return;
      } on MeError catch (e) {
        if (e.code != 'conflict' || attempt == 2) rethrow;
      }
    }
  }

  /// The app's choices, which hold the networks' lists; set as the app starts (lib/main.dart), null in a test.
  AppState? app;
  Timer? _push;
  String? _scheduledFor;
  int _failures = 0;

  Future<void> _tail = Future.value();
  String get _account => app?.choice('acct_address', '') ?? '';
  int _edits = 0;

  Future<T> _serial<T>(Future<T> Function() action) {
    final account = _account;
    final run = _tail.then((_) {
      if (account != _account) throw MeError('Account changed.');
      return action();
    });
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// What parts the items of a list kept as one choice: the unit separator, which no id has in it.
  static const _sep = '\u001f';

  /// Which of the `inbox_` lists this device keeps on the account and reads back: all of them, but on a computer that
  /// is in no account of its own only one person's linked chats ([ChatLinks.key]; GMFB-176, Matt, 2026-12-15). Every
  /// computer kept its others to itself: a chat pinned, archived or blocked on the phone was none of it on the computer.
  bool Function(String key) shares = (_) => true;

  static final _list = RegExp(r'^inbox_[a-z0-9]+_(archived|deleted|blocked|pinned|muted|notspam|deleted_msg_.+)$');
  bool _shared(String key) => shares(key) && (key == ChatLinks.key || _list.hasMatch(key));
  Set<String> _items(Object? raw) => raw is String ? raw.split(_sep).where((e) => e.isNotEmpty).toSet() : <String>{};

  /// Import missing set members without resurrecting observed removals.
  /// A newer explicit home addition beats a stale satellite deletion.
  Future<void> recover(Map<String, Object?> edge) => _serial(() async {
    final account = _account;
    final home = await _read();
    if (account != _account || edge['v'] != 1 || (home != null && home['v'] != 1)) {
      throw MeError('List recovery context changed.');
    }
    final inbox = Map<String, Object?>.from(home?['inbox'] as Map? ?? const {});
    final removed = Map<String, Object?>.from(home?['removed'] as Map? ?? const {});
    final old = Map<String, Object?>.from(edge['inbox'] as Map? ?? const {});
    final gone = Map<String, Object?>.from(edge['removed'] as Map? ?? const {});
    var changed = false;
    for (final k in {...old.keys, ...gone.keys}.where(_shared)) {
      final live = _items(inbox[k]);
      final dead = _items(removed[k])..addAll(_items(gone[k]).difference(live));
      live.addAll(_items(old[k]).difference(dead));
      if ((inbox[k] ?? '') != live.join(_sep) || (removed[k] ?? '') != dead.join(_sep)) {
        inbox[k] = live.join(_sep);
        removed[k] = dead.join(_sep);
        changed = true;
      }
    }
    if (changed) await _write({...?home, 'v': 1, 'inbox': inbox, 'removed': removed});
  });

  static String _heldKey(String account) => 'kept_held_$account';

  /// Another account's lists are here as [account] is signed in to: what they have now stays on this device, as its
  /// networks do, and is not given to [account], nor what was taken from them meanwhile taken from it.
  void holdBack(String account) {
    final state = app;
    if (state == null) return;
    state.keep('kept_base_$account', '{}');
    state.keep(_heldKey(account), jsonEncode({for (final e in state.withPrefix('inbox_').entries) if (e.key != ChatLinks.key && _list.hasMatch(e.key) && e.value.isNotEmpty) e.key: e.value}));
  }

  // Three-way merge against the last observed server state. Local removals
  // subtract only the items this device saw. A stale device cannot undo a
  // remote unpin by echoing its entire list. Links have their own timestamps.
  Future<bool> _exchange({required bool writing}) async {
    final account = _account;
    final state = app;
    if (state == null) return false;
    final edits = _edits;
    final saved = 'kept_base_$account';
    final base = (jsonDecode(state.choice(saved, '{}')) as Map).cast<String, Object?>();
    final remote = await _read();
    if (account != _account || !identical(state, app)) return false;
    if (remote == null && base.isNotEmpty) throw MeError('The relay has lost the saved lists.');
    if (remote != null && remote['v'] != 1) throw MeError('Unsupported list version.');
    final inbox = Map<String, Object?>.from(remote?['inbox'] as Map? ?? const {});
    final removals = Map<String, Object?>.from(remote?['removed'] as Map? ?? const {});
    final before = <String, Object?>{for (final k in inbox.keys) if (_shared(k)) k: inbox[k]};
    final local = state.withPrefix('inbox_');
    final changes = <String, String>{};
    final held = (jsonDecode(state.choice(_heldKey(account), '{}')) as Map).cast<String, Object?>(), holding = <String, String>{};
    for (final k in {...before.keys, ...local.keys, ...base.keys}) {
      if (!_shared(k)) continue;
      final there = _items(inbox[k]), all = _items(local[k]);
      // Another account's from before ([holdBack]), until this one has it too or it is taken off the list here.
      final kept = _items(held[k]).intersection(all).difference(there);
      if (kept.isNotEmpty) holding[k] = kept.join(_sep);
      final old = _items(base[k]), here = all.difference(kept);
      final removed = _items((remote?['removed'] as Map?)?[k]);
      final added = here.difference(old);
      final merged = k == ChatLinks.key
          ? {...here, ...there}
          : (there.union(added)..removeAll(old.difference(here)));
      if (k != ChatLinks.key) {
        if (!base.containsKey(k)) merged.removeAll(removed);
        removed.addAll(old.difference(here));
        removed.removeAll(merged);
      }
      final raw = k == ChatLinks.key ? chatLinksJoined(local[k] ?? '', inbox[k] as String? ?? '') : merged.join(_sep);
      final mine = kept.isEmpty ? raw : {...merged, ...kept}.join(_sep);
      if (mine != (local[k] ?? '')) changes[k] = mine;
      inbox[k] = raw;
      if (removed.isNotEmpty || removals.containsKey(k)) removals[k] = removed.join(_sep);
    }
    if (writing) {
      final hidden = await Sms.instance.hiddenLists();
      if (account != _account || !identical(state, app)) return false;
      final phones = Map<String, Object?>.from(remote?['phones'] as Map? ?? const {}), phone = hidden['phone'];
      if (phone is String && phone.isNotEmpty) {
        final had = phones[phone] as Map?;
        phones[phone] = {
          'threads': {...?had?['threads'] as Map?, ...?hidden['threads'] as Map?},
          'msgs': {...?had?['msgs'] as List?, ...?hidden['msgs'] as List?}.toList(),
        };
      }
      await _write({...?remote, 'v': 1, 'inbox': inbox, 'removed': removals, if (phones.isNotEmpty) 'phones': phones});
    }
    if (account != _account || !identical(state, app)) return false;
    if (held.isNotEmpty) state.keep(_heldKey(account), jsonEncode(holding));
    state.keep(saved, jsonEncode(writing ? {for (final k in inbox.keys) if (_shared(k)) k: inbox[k]} : before));
    var changed = false;
    for (final e in changes.entries) {
      if (state.choice(e.key, '') != (local[e.key] ?? '')) continue;
      state.set(e.key, e.value);
      changed = true;
      if (e.key == ChatLinks.key) {
        ChatLinks.instance.heard();
        linksChanged();
      }
    }
    if (writing && edits == _edits) state.keep('kept_pending_$account', '');
    if (!writing && state.choice('kept_pending_$account', '') == 'yes') _schedule();
    // The phone's own texts deleted beside Google Messages, by the numbers its own store gives them: only what this very
    // phone kept. They were given to any phone of the account, where the same number is another conversation, and one
    // with somebody else was left out of the list (what was kept so, `threads` and `msgs`, is no longer read).
    if (remote?['phones'] case final Map phones) {
      final phone = (await Sms.instance.hiddenLists())['phone'];
      if (phones[phone] case final Map mine when phone is String && phone.isNotEmpty) {
        final threads = (mine['threads'] as Map? ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt()));
        final msgs = [for (final m in (mine['msgs'] as List? ?? const [])) '$m'];
        if ((threads.isNotEmpty || msgs.isNotEmpty) && await Sms.instance.addHiddenLists(threads, msgs)) changed = true;
      }
    }
    return changed;
  }

  /// A list changed here: kept on the account a few seconds later, once.
  void changed() {
    if (app == null) return;
    _edits++;
    app!.keep('kept_pending_$_account', 'yes');
    _schedule();
  }

  void _schedule({bool retry = false}) {
    final account = _account;
    if (_scheduledFor != account) _failures = 0;
    if (_push?.isActive == true && _scheduledFor == account && (retry || _failures == 0)) return;
    _push?.cancel();
    _scheduledFor = account;
    final wait = retry ? 5 << min(6, _failures++) : 5;
    if (!retry) _failures = 0;
    _push = Timer(Duration(seconds: wait + (retry ? Random().nextInt(wait) : 0)), () {
      if (account == _account) unawaited(push());
    });
  }

  Future<void> push() async {
    final account = _account;
    try {
      await _serial(() async {
        for (var i = 0; i < 3; i++) {
          try {
            await _exchange(writing: true);
            if (account == _account) _failures = 0;
            return;
          } on MeError catch (e) {
            if (e.code != 'conflict' || i == 2) rethrow;
          }
        }
      });
    } catch (_) {
      if (account == _account && app?.choice('kept_pending_$account', '') == 'yes') _schedule(retry: true);
    }
  }

  /// Another device of the account gave the key they are sealed with ([Me.takeListsKey]): read at last, and what was
  /// chosen here meanwhile written with them.
  Future<void> unlocked() async {
    try {
      await pull();
    } catch (_) {}
    changed();
  }

  Future<bool> pull() => _serial(() => _exchange(writing: false));
}
