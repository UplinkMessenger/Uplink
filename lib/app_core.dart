/// The app's core, running (native/core/src/running.rs), and what it asks of the app.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart';

import 'ai/recap_host.dart';
import 'app/app_seen.dart';
import 'app/searches.dart' show SearchHost;
import 'account/records_host.dart';
import 'agents/agents.dart' show AgentsHost;
import 'app_lock/app_lock.dart' show LockHost;
import 'vault/vault.dart' show VaultDevice;
import 'app_state.dart';
import 'chat/scheduled.dart';
import 'chat/snooze.dart';
import 'circles/circles.dart' show CirclesHost;
import 'claude/assistant_host.dart';
import 'desktop/window_size.dart' show isUnderTest;
import 'files/files_host.dart';
import 'discord_clone/clone_host.dart';
import 'friends/buddies.dart';
import 'friends/friends_host.dart';
import 'inbox/curl_sync.dart' show SignInsHost;
import 'inbox/linked_account.dart' show LinkedHost;
import 'me/me.dart' show AppMeStore, KeptHost, Me;
import 'net/added_relays.dart';
import 'net/circle_fallback.dart';
import 'net/homes.dart';
import 'net/direct_host.dart';
import 'net/hub_carrier.dart';
import 'net/moves.dart';
import 'net/nearby.dart';
import 'net/net.dart';
import 'net/official_relays.dart';
import 'net/own_room.dart';
import 'net/switchboard.dart';
import 'platform_info.dart';
import 'plugins/pack/installed.dart' show PacksHost;
import 'plugins/plugin_sync.dart' show SwitchesHost;
import 'sms.dart';
import 'standalone/chats.dart';
import 'voice/calls_host.dart';
import 'vpn/vpn.dart' show VpnHost;
import 'voice/channels.dart' show Voice;
import 'voice/rooms_host.dart';
import 'wallet/money_host.dart';

class AppCore
    with VpnHost, NearbyHost, LinkHost, BoardHost, DirectHost, HomesHost, OwnRoomHost, RelaysHost, FallbackHost, PeopleHost, FriendsHost, CirclesHost, RoomsHost, AssistantHost, FilesHost, CallsHost, PacksHost, SearchHost, KeptHost, RecordsHost, SwitchesHost, SignInsHost, MoneyHost, LockHost, VaultDevice, AgentsHost, LinkedHost, RecapHost, CloneHost {
  /// The Direct node can already be up before this account's contacts have been opened.
  @override
  Future<Uint8List> sign(String by, Uint8List words) async {
    final owner = localNode;
    if (people == null && owner != null && owner.me == by) {
      return Uint8List.fromList(await owner.signer.sign(words));
    }
    return super.sign(by, words);
  }

  /// A test may give it a clock and timers of its own.
  AppCore({Net? network, DateTime Function()? now, Timer Function(Duration, void Function())? timer}) : _given = network, _now = now, _timer = timer;

  static final _of = Expando<AppCore>();
  static AppCore? _active;

  // A linked computer can have inbox accounts without any friends service.
  // Use the device's core on that computer too, even before it adopts the phone.
  static void _visibility() {
    final device = _active;
    if (device == null) return;
    final visible = AppSeen.now.value;
    device.running.chatsVisible(visible).ignore();
    if (!visible) {
      device.running.assistantsKeep().ignore();
      device.keepOldSpaces().ignore();
    }
  }

  /// Android can keep the same chats open through account exit.
  static Future<void> leaveAccount() async {
    final device = UsernameChats.app?.seat ?? _active;
    if (device == null || device._ended) return;
    await device.running.noticeLeaveAccount().catchError((_) {});
  }

  /// Complete the copy for the next process before it can choose a different database.
  static Future<void> beforeExit() async {
    final device = _active ?? UsernameChats.app?.seat;
    if (device == null || device._ended) return;
    await device.running.chatsFinish().catchError((_) {});
  }

  /// What time it is: a test puts its own clock here.
  static DateTime Function() clock = DateTime.now;

  /// The lock starts before the tunnel and before the first connection.
  static AppCore beforeStart(AppState app) {
    if (_of[app] case final has? when !has._ended) return has;
    final chats = UsernameChats.app?.seat;
    return _of[app] = chats == null || chats._hasRail ? AppCore() : chats;
  }

  /// The device's core, which keeps the rail, the relays and the moves with [app]'s choices. It is the one with the
  /// conversations, where there are any.
  static AppCore of(AppState app) {
    final core = beforeStart(app);
    if (core._hasRail) return core;
    // No test reaches a relay.
    if (isUnderTest) core.askRelay = (_) async => null;
    core.keepAccount(AppMeStore(app), of: Me.instance);
    core.inCall = () => Voice.instance.session != null;
    core._settings = app;
    app.keepSettings(core.running);
    core._begin(app);
    OfficialRelays.instance.follow(core);
    AddedRelays.instance.follow(core);
    CircleFallback.instance.follow(core);
    Moves.instance.follow(core, started: true);
    return core;
  }

  /// Has the device's core do something, or one made for it alone where no app runs here (a test).
  static Future<T> use<T>(Future<T> Function(AppCore core) what) async {
    if (Net.instance.app case final app?) return what(of(app));
    final core = AppCore();
    try {
      return await what(core);
    } finally {
      await core.running.end();
    }
  }

  final Net? _given;
  @override
  Net get network => _given ?? Net.instance;

  /// The core itself, which each part of the app adds what it keeps to.
  @override
  late final running = Core(this, now: now, timer: _timer ?? timersOf(Zone.current));

  /// Its clock.
  DateTime now() => (_now ?? clock)();
  final DateTime Function()? _now;
  final Timer Function(Duration, void Function())? _timer;

  /// It wakes where it was made, whoever asked last.
  static Timer Function(Duration, void Function()) timersOf(Zone zone) =>
      (after, then) => debugTimer?.call(zone, after, then) ?? zone.run(() => Timer(after, then));

  /// For tests, which rest its alarm when they are over (test/support/core_alarms.dart).
  @visibleForTesting
  static Timer Function(Zone zone, Duration after, void Function() then)? debugTimer;
  String _me = '';

  /// For a test: it ends as with the app, whose choices are begun with anew by the next.
  Future<void> end() {
    _ended = true;
    if (identical(_active, this)) {
      AppSeen.now.removeListener(_visibility);
      _active = null;
    }
    _settings?.endSettings(running);
    return running.end();
  }

  AppState? _settings;
  bool _ended = false;

  bool _hasRail = false, _hasLater = false;

  /// The names available before the account and its hosts attach. Scheduled messages
  /// are supplied by [keepLater] once the send and wake callbacks are in place.
  void _begin(AppState app) {
    _hasRail = true;
    AppSeen.follow();
    _active = this;
    AppSeen.now
      ..removeListener(_visibility)
      ..addListener(_visibility);
    const rail = ['rail_order', 'rail_order_sync'];
    const names = [...rail, AddedRelays.keptAs, CircleFallback.keptAs, Moves.keptAs];
    final desktop = PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux;
    final host = startupHost(web: PlatformInfo.isWeb, desktop: desktop, paired: Sms.paired, texts: Sms.phoneTexts, own: Sms.ownNetwork);
    running.add(CorePart(
      kept: {
        for (final name in names) name: app.choice(name, ''),
        'me_username': app.choice('me_username', ''),
      },
      keep: (name, value) {
        if (name == 'me_username') return; // The profile owns its writes.
        rail.contains(name) ? app.keep(name, value) : app.set(name, value);
      },
      begin: (core) {
        if (_me.isNotEmpty) unawaited(core.signedIn(_me));
        core.start((on: host.on, linked: host.linked, adopted: host.adopted, taken: false, offline: isUnderTest, chats: null, network: null)).ignore();
        core.chatsVisible(AppSeen.now.value).ignore();
        restoreRelayViews(core);
        if (_started) unawaited(core.railSay());
      },
    ));
  }

  /// Keeps the rail with [app]'s choices.
  void keepRail(AppState app) {
    _hasRail = true;
    running.add(
      CorePart(
        kept: {for (final name in const ['rail_order', 'rail_order_sync']) name: app.choice(name, '')},
        keep: app.keep,
        begin: (core) {
          if (_me.isNotEmpty) unawaited(core.signedIn(_me));
          unawaited(core.railBegin());
          if (_started) unawaited(core.railSay());
        },
      ),
    );
  }

  /// Keeps what waits for its time with [app]'s choices: [Scheduled], and [Snoozed].
  void keepLater(AppState app) {
    if (_hasLater) return;
    _hasLater = true;
    running.add(
      CorePart(
        kept: {for (final name in const [Scheduled.storeKey, Snoozed.storeKey]) name: app.choice(name, '')},
        keep: app.keep,
        begin: (core) => core.laterBegin().ignore(),
      ),
    );
  }

  @override
  void plannedDue(ScheduledMessage message) => Scheduled.instance.send(message);
  @override
  void snoozeOver({required String chat, String? id, required String title, required String words}) =>
      id == null ? Snoozed.woke(chat, title) : Snoozed.wokeMessage(chat, id, title, words);

  /// Whether it speaks to the account's other devices.
  bool get started => _started;
  bool _started = false;

  /// The core, told whose account is signed in to here.
  Core get core {
    final me = network.id ?? '';
    if (me.isNotEmpty && me != _me) unawaited(running.signedIn(_me = me));
    return running;
  }

  /// Tells the account's other devices of the rail from now on, where the app runs the account's own network.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(core.railSay());
  }
}
