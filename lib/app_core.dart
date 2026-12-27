/// The app's core, running (native/core/src/running.rs), and what it asks of the app.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/packet.dart';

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
import 'friends/buddies.dart';
import 'friends/friends_host.dart';
import 'inbox/curl_sync.dart' show SignInsHost;
import 'inbox/linked_account.dart' show LinkedHost;
import 'me/me.dart' show AppMeStore, KeptHost, Me;
import 'net/added_relays.dart';
import 'net/circle_fallback.dart';
import 'net/homes.dart';
import 'net/hub_carrier.dart';
import 'net/moves.dart';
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
import 'voice/channels.dart' show Voice;
import 'voice/rooms_host.dart';
import 'wallet/money_host.dart';

class AppCore
    with _RecapDefaults, LinkHost, BoardHost, HomesHost, OwnRoomHost, RelaysHost, FallbackHost, PeopleHost, FriendsHost, CirclesHost, RoomsHost, AssistantHost, FilesHost, CallsHost, PacksHost, SearchHost, KeptHost, RecordsHost, SwitchesHost, SignInsHost, MoneyHost, LockHost, VaultDevice, AgentsHost, LinkedHost {
  /// A test may give it a clock and timers of its own.
  AppCore({Net? network, DateTime Function()? now, Timer Function(Duration, void Function())? timer}) : _given = network, _now = now, _timer = timer;

  static final _of = Expando<AppCore>();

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
    void Function(String) keep(String name) => (value) => app.set(name, value);
    // No test reaches a relay.
    if (isUnderTest) core.askRelay = (_) async => null;
    core
      ..keepAccount(AppMeStore(app), of: Me.instance)
      ..keepRail(app)
      ..inCall = (() => Voice.instance.session != null)
      ..beginRelays(added: app.choice(AddedRelays.keptAs, ''), keep: keep(AddedRelays.keptAs), picks: !PlatformInfo.isWeb && !isUnderTest);
    if (!isUnderTest) core.beginFallback(kept: app.choice(CircleFallback.keptAs, ''), keep: keep(CircleFallback.keptAs));
    OfficialRelays.instance.follow(core);
    AddedRelays.instance.follow(core);
    CircleFallback.instance.follow(core);
    Moves.instance.follow(core, kept: app.choice(Moves.keptAs, ''), keep: keep(Moves.keptAs));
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
  late final running = Core(this, now: now, timer: _timer ?? _timersOf(Zone.current));

  /// Its clock.
  DateTime now() => (_now ?? clock)();
  final DateTime Function()? _now;
  final Timer Function(Duration, void Function())? _timer;

  /// It wakes where it was made, whoever asked last.
  static Timer Function(Duration, void Function()) _timersOf(Zone zone) => (after, then) => zone.run(() => Timer(after, then));
  String _me = '';

  /// For a test: it ends as with the app, whose choices are begun with anew by the next.
  Future<void> end() {
    _ended = true;
    return running.end();
  }

  bool _ended = false;

  bool _hasRail = false, _hasLater = false;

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

  /// Speaks to the account's other devices from now on, where the app runs the account's own network.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(core.railSay());
    network.listen((r) {
      if (!r.sealed || !Sms.ownNetwork || r.peer.id != Buddies.instance.me?.id) return;
      switch (r.envelope) {
        case Envelope(kind: OwnRoom.helloKind):
          unawaited(core.railSay());
        case Envelope(kind: 'rail-mine', body: {'at': final int at, 'order': final String order} && final body):
          unawaited(core.railHeard(at: at, order: order, ask: body['ask'] == 1));
      }
    });
  }

  /// Not on a computer that follows its phone, which has no network of the account's. What is not kept goes by the
  /// account's own room alone: the relay would hold it for a phone that is closed, and wake it.
  @override
  Future<bool> sendMine({required String kind, required String body, required bool keep}) async {
    final said = jsonDecode(body) as Map<String, Object?>;
    if (tellMine(Envelope(kind: kind, body: said), keep: keep) case final told?) return told;
    return Sms.ownNetwork && (await network.sendMine(Envelope(kind: kind, body: said, ack: keep), room: keep ? 'kept' : 'live', relay: keep)).sent;
  }
}

/// A host without a recap model declines the job immediately. A recap host can override these answers.
mixin _RecapDefaults implements Host {
  Core get running;

  @override
  void recapModel(RecapJob job) => unawaited(running.recapAnswer(session: job.session, ticket: job.ticket));

  @override
  void recapStop(int session, int ticket) {}

  @override
  void recapResult({required int session, required int id, String? answer}) {}

  @override
  Future<bool> recapSend(int session, String body) async => false;
}
