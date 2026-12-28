import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show linkedUnset, linkedStartedHere, LinkedStop, linkedStop, LinkedSlot, LinkedSubset, linkedSubset, linkedPresenceQuery, linkedBestSeen, LinkedAdapter, linkedAdapters, LinkedLaunch, linkedLaunch, linkedStartAfter, linkedStartDue, linkedSwitch, linkedSettled, linkedRetired;

import '../app_state.dart';
import '../claude/claude_network.dart';
import '../store_build.dart';
import 'account_helper.dart';
import 'bluesky.dart';
import 'office_bridge.dart';
import 'inbox_network.dart';
import 'helper_store.dart';
import 'helper_watch.dart';
import 'mastodon.dart';
import 'merged_chats.dart';
import 'matrix.dart';
import 'signal.dart';

import 'whatsapp.dart';
import 'telegram.dart';

export 'inbox_network.dart';

/// The networks, as the app holds them.
class Inbox {
  Inbox._(this.networks);

  static Inbox? _instance;
  // Bluesky is built and tested, and offered later.
  // Mastodon is built and tested, and offered later too.
  // Signal through mautrix-signal, offered from
  // 0.7.40 (2026-11-16: "Add it to a release it's okay as long as our app bundle stays under 200mb").
  // Matrix through mautrix-go, encryption included.
  // WhatsApp through whatsmeow, linked as WhatsApp Web is: its sign-in and Settings say WhatsApp may ban accounts on
  // unofficial apps. Microsoft Teams over Microsoft Graph: "Not in this build" until it is built with a Microsoft app
  // id (GHOST_TEAMS_CLIENT_ID). Google Chat the same, until
  // built with a Google app id (GHOST_GCHAT_CLIENT_ID and _SECRET).
  // Messenger, Instagram and LinkedIn through account helpers: LinkedIn ended the browser's session whenever the
  // helper used it. Its sign-in is deleted from the
  // device as the networks start ([start]); its source stays in native/bridges/linkedin, carried by no build.
  // None in a browser (lib/web): each needs a helper program, a library in C or sockets of its own, which a page
  // hasn't, and four of them could not even be made there (dart:io's HttpClient throws as it is constructed).
  // None in the App Store build either (lib/store_build.dart; docs/development/app-store.md): most sign in as the network's own
  // website or app does, which those networks forbid, and the rest need a helper program or a library the iPhone
  // build doesn't carry. Uplink's own chats, groups, circles and calls are the App Store app.
  static Inbox get instance => _instance ??= Inbox._(kIsWeb || StoreBuild.on ? const [] : [
        for (final adapter in linkedAdapters())
          switch (adapter) {
            LinkedAdapter.telegram => Telegram(),
            LinkedAdapter.bluesky => Bluesky(soon: true),
            LinkedAdapter.mastodon => Mastodon(soon: true),
            LinkedAdapter.signal => Signal(),
            LinkedAdapter.whatsApp => WhatsApp(),
            LinkedAdapter.matrix => Matrix(),
            LinkedAdapter.teams => TeamsBridge(),
            LinkedAdapter.googleChat => GoogleChatBridge(),
            LinkedAdapter.messenger => AccountHelper(messengerService),
            LinkedAdapter.instagram => AccountHelper(instagramService),
            LinkedAdapter.discord => AccountHelper(discordService),
            LinkedAdapter.twitter => AccountHelper(xService),
            LinkedAdapter.slack => AccountHelper(slackService),
          },
      ]);

  /// Stand-ins for a test of a screen; null puts the app's own back.
  @visibleForTesting
  static set instance(Inbox? i) => _instance = i;

  @visibleForTesting
  static Inbox of(List<InboxNetwork> networks) => Inbox._(networks);

  final List<InboxNetwork> networks;

  /// The network whose [InboxNetwork.id] is [id]; null for none.
  InboxNetwork? named(String id) {
    for (final n in networks) {
      if (n.id == id) return n;
    }
    // One person's chats put together (lib/inbox/merged_chats.dart): never listed among the networks, found by its id.
    if (id == MergedChats.networkId) return MergedChats.instance;
    // The Claude chat (lib/claude/claude_network.dart), the same.
    if (id == ClaudeNetwork.networkId) return ClaudeNetwork.instance;
    if (id == 'codex') return ClaudeNetwork.codex;
    if (id == 'local') return ClaudeNetwork.local;
    return null;
  }

  /// Told whenever anyone's presence changes on any network. One thing for as long as these are the networks (they
  /// are the same from when this is made): a new one at each asking had every face leave and join every network's
  /// presence each time it was built.
  late final Listenable presenceChanges = Listenable.merge([for (final n in networks) n.presenceChanges, ClaudeNetwork.presence]);

  /// The presence of whoever [address] names: `<network>:<id>` (a chat or person on that network), or a phone number,
  /// looked for on every network signed in. Online anywhere wins; else the latest seen.
  InboxPresence? presenceOfAddress(String address) {
    final lookup = linkedPresenceQuery(address);
    final n = lookup.network == null ? null : named(lookup.network!);
    if (n != null) return n.state == InboxState.ready ? n.presenceOf(lookup.id) : null;
    final digits = lookup.digits;
    if (digits == null) return null;
    final seen = [for (final network in ready) ?network.presenceOfNumber(digits)];
    if (seen.isEmpty) return null;
    final best = linkedBestSeen([for (final p in seen) (online: p.online, last: p.lastSeen?.microsecondsSinceEpoch)]);
    return best == null ? null : seen[best];
  }

  // Rust selects by position. Check the live flags even when an adapter
  // changed without a notification. Never share a mutable list with a caller.
  List<LinkedSlot> _slots = const [];
  final _subsets = <LinkedSubset, List<int>>{};

  bool _unchanged() {
    if (_slots.length != networks.length) return false;
    for (var i = 0; i < networks.length; i++) {
      final n = networks[i], slot = _slots[i];
      if (slot.soon != n.soon || slot.official != n.official || slot.ready != (n.state == InboxState.ready)) return false;
    }
    return true;
  }

  List<InboxNetwork> _subset(LinkedSubset which) {
    if (!_unchanged()) {
      _slots = [for (final n in networks) (soon: n.soon, official: n.official, ready: n.state == InboxState.ready)];
      _subsets.clear();
    }
    final indices = _subsets[which] ??= linkedSubset(which, _slots);
    return [for (final i in indices) networks[i]];
  }

  /// The networks currently offered by this build.
  List<InboxNetwork> get available => _subset(LinkedSubset.available);

  /// The networks signed in, whose chats the list shows.
  List<InboxNetwork> get ready => _subset(LinkedSubset.ready);

  /// Told whenever any network changes. The same object each time it is asked for, so what listens to it from a
  /// build is not made to leave every network and listen again at each one (the sixth performance audit, shell4); made
  /// anew only where the helper store is another, as a test's is.
  Listenable get changes {
    final store = HelperStore.instance;
    if (!identical(store, _changesWith)) {
      _changesWith = store;
      _changes = Listenable.merge([...networks, store]);
    }
    return _changes!;
  }

  Listenable? _changes;
  HelperStore? _changesWith;

  /// Starts every network that is to start. Each has its choices from the first moment and starts on its own: a
  /// network slow to start (no connection, a helper that doesn't answer) once held up every one after it, and until
  /// its turn came a later one had no choices to read its switch from — so it showed as switched off, in Settings and
  /// in the Marketplace, and couldn't be switched on.
  Future<void> start(AppState app, {Duration launchSpacing = Duration.zero, Duration launchDelay = Duration.zero}) async {
    final available = _subset(LinkedSubset.available);
    for (final n in available) {
      n.listStore = app;
    }
    // LinkedIn is no longer a network here: what it kept on this device (the sign-in, its chats) goes.
    if (identical(this, _instance) && linkedRetired(linkedInService.id, app.choice('inbox_on_linkedin', ''))) {
      app.set('inbox_on_linkedin', '');
      unawaited(AccountHelper.forget(linkedInService));
    }
    // Only enabled networks take a slot. No adapter waits for another to connect.
    var slot = 0;
    Duration stagger() => Duration(microseconds: linkedStartAfter(slot: slot++, delay: launchDelay.inMicroseconds, spacing: launchSpacing.inMicroseconds));
    await Future.wait([for (final n in available) _startOne(n, app, stagger)]);
  }

  /// Starts one network where its switch allows, and settles a switch never set.
  Future<void> _startOne(InboxNetwork n, AppState app, Duration Function() stagger) async {
    await n.clearLeft(app);
    final key = linkedSwitch(n.id, true).key;
    final unset = linkedUnset(n.official, app.choice(key, ''));
    LinkedLaunch decide([bool? kept]) => linkedLaunch(choice: app.choice(key, ''), official: n.official, helper: n.helperName != null, kept: kept);
    if (n.listStore != app || _stops.containsKey(n)) return;
    var next = decide();
    if (next == LinkedLaunch.inspect) {
      final kept = await n.keptHere(app);
      if (n.listStore != app || _stops.containsKey(n)) return;
      next = decide(kept);
    }
    switch (next) {
      case LinkedLaunch.skip:
      case LinkedLaunch.inspect:
        return;
      case LinkedLaunch.keepOff:
        app.set(key, linkedSwitch(n.id, false).on);
        return;
      case LinkedLaunch.keepOn:
        app.set(key, linkedSwitch(n.id, true).on);
      case LinkedLaunch.start:
        break;
    }
    final delay = stagger();
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
      if (n.listStore != app || !linkedStartDue(
        official: n.official, choice: app.choice(key, ''), stopping: _stops.containsKey(n),
        started: linkedStartedHere(n.state),
      )) {
        return;
      }
    }
    await _launch(n, app);
    final settled = linkedSettled(
      unset: unset, same: n.listStore == app, stopping: _stops.containsKey(n), choice: app.choice(key, ''),
      started: linkedStartedHere(n.state),
    );
    if (settled != null) app.set(key, settled);
  }

  final _launches = <InboxNetwork, Future<void>>{};
  final _stops = <InboxNetwork, Future<void>>{};

  Future<void> _launch(InboxNetwork n, AppState app) => _launches[n] ??=
      _start(n, app).whenComplete(() { _launches.remove(n); });

  Future<void> _start(InboxNetwork n, AppState app) async {
    try {
      await n.start(app);
    } catch (e) {
      debugPrint('inbox: ${n.id} did not start: $e');
    }
  }

  /// Where it is kept that the person switched network [id] off ([disable]), apart from the switch itself: the switch
  /// is also settled off by the app, at a device's first start, for every network it finds no session of ([_startOne]),
  /// and a sign-in synced from another device must not take that for the person's choice (lib/inbox/curl_sync.dart).
  static String offByHandKey(String id) => linkedSwitch(id, false).offKey;

  /// Switches a plugin network on and starts it, so it can be signed in to.
  Future<void> enable(InboxNetwork n) async {
    final store = n.listStore;
    if (n.soon || store == null) return;
    if (_stops.containsKey(n)) await _stops[n];
    if (store != n.listStore) return;
    final choice = linkedSwitch(n.id, true);
    store.set(choice.key, choice.on);
    store.set(choice.offKey, choice.hand);
    await _launch(n, store);
    notifyChange();
  }

  /// Cancel any fetch before signing out. A reconnect waits for deletion.
  Future<void> disable(InboxNetwork n) =>
      _stops[n] ??= _disconnect(n).whenComplete(() { _stops.remove(n); });

  Future<void> _disconnect(InboxNetwork n) async {
    if (n.helperName != null) HelperStore.instance.cancel(n.helperName!);
    await _launches[n];
    final store = n.listStore;
    final state = n.state;
    LinkedStop next([bool? kept]) => linkedStop(state: state, helper: n is HelperWatch, store: store != null, kept: kept);
    var action = next();
    if (action == LinkedStop.inspect) action = next(await n.keptHere(store!));
    if (action == LinkedStop.signOut) await n.signOut();
    if (action == LinkedStop.local) await (n is AccountHelper ? n.signOut(shared: false) : n.signOut());
    if (n is OfficeBridge) {
      if (store != null && await n.keptHere(store)) await n.signOut();
      n.disconnect();
    }
    final choice = linkedSwitch(n.id, false);
    if (store == n.listStore) {
      store?.set(choice.key, choice.on);
      store?.set(choice.offKey, choice.hand);
    }
    try {
      await n.releaseRuntime();
    } finally {
      if (n.helperName != null) await HelperStore.instance.forget(n.helperName!);
    }
    notifyChange();
  }

  /// A network was switched on or off: [switches] ticks, and the Marketplace is told.
  void notifyChange() {
    _change.value++;
    // The Marketplace draws these switches too (lib/plugins/networks.dart): a word in the plugins' choices redraws it.
    networks.map((n) => n.listStore).nonNulls.firstOrNull?.set('plugins_switched', '${DateTime.now().microsecondsSinceEpoch}');
  }
  final ValueNotifier<int> _change = ValueNotifier(0);
  ValueListenable<int> get switches => _change;

  /// Official networks, then plugins the person switched on.
  List<InboxNetwork> get official => _subset(LinkedSubset.official);
  List<InboxNetwork> get plugins => _subset(LinkedSubset.plugins);
}
