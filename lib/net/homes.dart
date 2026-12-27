import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import 'home_record.dart';
import 'hub_carrier.dart';
import 'hub_link.dart';

/// Where this account lives, as it signs it, and what its relay is told of where its friends live
/// (docs/network/open-network.md, section 4). The core sees to both (native/core/src/net/homes.rs): this shows its record,
/// and tells it of a move to another relay.
class Homes extends ChangeNotifier {
  /// For the account of [signer], whose record and count are read with [read] and given to [write]. [dial]: how a relay is
  /// reached that is not the account's. [pace]: how long things are given, for a test.
  Homes({required this.signer, required String Function(String key) read, required void Function(String key, String value) write, DateTime Function()? now, HubDial? dial, AppCore? core, this.pace})
      : _alone = core == null,
        _core = core ?? AppCore(now: now) {
    final host = _host;
    host._homes?._letGo();
    host._homes = this;
    _core.signer = signer;
    if (dial != null) _core.dialElsewhere = dial;
    _core.running.add(_part = CorePart(kept: {for (final name in homesKeys()) name: read(name)}, keep: write, begin: _begin));
    _said = _core.running.homes().listen(_is);
  }

  final NetSigner signer;
  final HomesPace? pace;
  final AppCore _core;
  final bool _alone;
  HomesHost get _host => _core;
  late final CorePart _part;
  late final StreamSubscription<HomesNow> _said;

  void _begin(Core core) {
    _host._none();
    unawaited(core.homesBegin(me: signer.id, key: signer.publicKey, pace: pace));
    unawaited(core.homesAt(_hub?.link));
  }

  /// This account's own record; null until one is made.
  HomeRecord? mine;

  /// The highest count that this account is known to have used for one.
  int count = 0;

  /// Why the last record could not be made, in words to show; null where nothing went wrong.
  String? problem;

  void _is(HomesNow now) {
    mine = now.mine == null ? null : HomeRecord(now.mine!);
    count = now.count;
    problem = now.unsigned ? 'Where this account lives could not be signed: ${_core.unsigned}' : null;
    notifyListeners();
  }

  /// The account's way to its relay.
  HubCarrier? get hub => _hub;
  HubCarrier? _hub;

  /// Follows [hub], the account's way to its relay.
  void attach(HubCarrier hub) {
    if (identical(hub, _hub)) return;
    _hub = hub;
    unawaited(_core.running.homesAt(hub.link));
  }

  void _letGo() {
    unawaited(_said.cancel());
    _core.running.remove(_part);
    _host._none();
    _host._homes = null;
    unawaited(_core.running.homesAt(null));
  }

  @override
  void dispose() {
    if (identical(_host._homes, this)) _letGo();
    if (_alone) unawaited(_core.running.end());
    super.dispose();
  }

  // The relay in use.

  static RelayInUse _at(HubRelay? relay, String dialled) => (url: dialled, id: relay?.id, own: relay?.url, via: relay?.via);
  /// The relay currently answering for this install.
  RelayInUse? get inUse => _here;
  RelayInUse? get _here => _hub == null ? null : _at(_hub!.relay, _hub!.url);

  /// Whether the relay this app uses passes packets to other relays, as it said in its hello.
  bool get relayTalks => _hub?.relay?.fed ?? false;

  /// The address that a record names for the relay this app uses.
  String? get here => _here == null ? null : relayHere(_here!);

  /// The same for a relay dialled at [dialled] that said [relay] of itself; null where it has no address.
  static String? addressOf(HubRelay? relay, String dialled) => relayHere(_at(relay, dialled));

  /// Whether the relay at [host] (as written after a username's `@`) is the one this app uses, or has the same usernames.
  bool isHere(String host) => _here != null && relayHostIsHere(_here!, host);

  // What it is told.

  /// Sees to it that there is a record for the relay in use, and new enough. Done once there is, or it could not be made.
  Future<void> ensure() => _host.waitForHome(_core.running.homesEnsure);

  /// The account is about to move to the relay at [address] (what a record names for it: [addressOf]), dialled at
  /// [dialled]. A record is made for it and given to the new relay first, then to the one being left, and then to the
  /// friends there, while they can still be reached through it. [pass]: the pass phrase the new relay asks for, where it asks one.
  Future<void> moveTo(String address, {String? dialled, String? pass}) => _host.waitForHome((number) => _core.running.homesMove(number: number, address: address, url: dialled ?? address, pass: pass));
}

/// What the core asks and says of where accounts live (native/core/src/net/homes.rs).
mixin HomesHost implements Host {
  Homes? _homes;

  // What was asked under a number.
  final _done = <int, Completer<void>>{};
  int _number = 0;

  @visibleForTesting
  Future<void> waitForHome(Future<void> Function(int number) ask) {
    final number = ++_number, done = _done[number] = Completer<void>();
    // A failed turn cannot deliver its callback. A restart may already have ended this wait.
    unawaited(Future<void>.sync(() => ask(number)).catchError((Object _) => homesDone(number)));
    return done.future;
  }

  /// Nothing comes any more of what was asked.
  void _none() => _done.keys.toList().forEach(homesDone);

  @override
  void homesDone(int number) => _done.remove(number)?.complete();
}
