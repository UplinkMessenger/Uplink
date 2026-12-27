import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:ghost_relay/circle_relays.dart' show CircleStore;
import 'package:ghost_relay/fed_dial.dart' show DialRefused;
import 'package:ghost_relay/federation.dart';
import 'package:ghost_relay/files.dart';
import 'package:ghost_relay/home_record.dart' show HomeBook;
import 'package:ghost_relay/host_limits.dart' as relay show HostLimits, HostUsage;
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/place.dart' show RelayPlace;
import 'package:ghost_relay/traffic.dart';
import 'package:ghost_relay/public_relays.dart' show PublicConfig, PublicStore;
import 'package:ghost_relay/ws_door.dart' show WireBudget, WireHold;
import 'package:uplink_core/uplink_core.dart';

import '../circles/circles.dart' show Circles;
import '../account/account.dart' show AppAccountProfiles;
import '../net/hub_link.dart';
import '../net/net.dart';
import '../net/p2p/node.dart';
import '../net/p2p/p2p.dart';
import '../platform_info.dart';
import '../sms.dart';
import 'direct_link.dart' show DirectFrames, CircleBridge;
import 'handover.dart';
import 'pass_policy.dart';
import 'hosting.dart';
import 'lan_door.dart';
import 'public_share.dart';
import 'limits.dart';
import 'relay_stats.dart';
import 'zone_place.dart';

/// The file in the relay's folder [dir] that keeps its limits (lib/relay_host/limits.dart), and the month's count beside
/// it: read and written here, where the relay is.
File relayLimitsFile(Directory dir) => File('${dir.path}${PlatformInfo.pathSeparator}${HostLimits.fileName}');
File relayUsageFile(Directory dir) => File('${dir.path}${PlatformInfo.pathSeparator}${HostLimits.usageFileName}');

/// The limits kept in the relay's folder [dir]; null where none are, or they can't be read.
HostLimits? readRelayLimits(Directory dir) {
  try {
    final f = relayLimitsFile(dir);
    return f.existsSync() ? HostLimits.decode(f.readAsStringSync()) : null;
  } catch (_) {
    return null;
  }
}

/// Keeps [limits] in the relay's folder [dir]: written beside it first and moved over it, so a crash never leaves half.
void writeRelayLimits(Directory dir, HostLimits limits) {
  dir.createSync(recursive: true);
  final f = relayLimitsFile(dir), tmp = File('${f.path}.tmp');
  tmp.writeAsStringSync(limits.encode(), flush: true);
  tmp.renameSync(f.path);
}

/// The relay's own reading of [limits], the same JSON (services/relay/lib/host_limits.dart).
relay.HostLimits _forRelay(HostLimits limits) => relay.HostLimits.fromJson(limits.toJson())!;

/// All three file stores reserve space synchronously. Each admission check must
/// account for the other stores, including uploads already promised by Files.
class _HostedFilesConfig extends FilesConfig {
  _HostedFilesConfig(int budget, this.otherBytes)
      : super(maxFile: hostingAvailable(total: budget, used: 0, other: 0, ceiling: const FilesConfig().maxFile), spaceQuota: budget, total: budget, roomy: const {});

  final (int, int) Function() otherBytes;
  @override
  int get total {
    final (circles, public) = otherBytes();
    return hostingAvailable(total: super.total, used: circles, other: public);
  }
}

class _HostedPublicStore extends PublicStore {
  _HostedPublicStore({required super.capacity, super.dir, required this.available});
  final (int, int, int) Function() available;
  @override
  int get capacity {
    final (budget, files, circles) = available();
    return hostingAvailable(total: budget, used: files, other: circles, ceiling: super.capacity);
  }
}

/// Chunks arrive over the outgoing federation link, outside the LAN door.
/// Attribute their payload to the grant's room hash without hashing it again.
class _HostedCircleStore extends CircleStore {
  _HostedCircleStore({
    required super.dir, required super.disk, required super.circles, required super.keepGranted,
    required super.diskOk, required super.shares, required super.public, required this.traffic,
  });
  final Traffic traffic;

  @override
  Future<Map<String, Object?>?> answerAsync(Map frame, {required bool Function() live}) async {
    final room = frame['room'];
    if (room is! String || !keys.contains(room)) return {'t': 'chunk-ans', 'id': frame['id'], 'a': 'gone'};
    final result = await super.answerAsync(frame, live: live);
    final down = frame['bytes'] ?? frame['frame'], up = result?['bytes'];
    final charge = hostingChunkCharge(
      op: frame['t'] is String ? frame['t'] as String : null,
      received: down is String ? down.length : 0, sent: up is String ? up.length : 0,
    );
    if (charge != null) {
      traffic.countFor(room, up: charge.sent, down: charge.received);
      traffic.kind(charge.history ? TrafficKind.history : TrafficKind.files, charge.total);
    }
    return result;
  }
}

/// This device's relay host (lib/relay_host/relay_host.dart): one where the device can host one (the Mac, Windows,
/// Linux, Android), none on an iPhone. On a computer it shares its relay with Uplink Relay (UplinkMessenger/relay-app), which may run
/// it instead where the person chose (lib/relay_host/handover.dart); a phone has no Uplink Relay.
RelayHosting? makeRelayHost() {
  if (!RelayHost.canHost) return null;
  if (PlatformInfo.isAndroid) return RelayHost();
  return RelayHost(handover: RelayHandover(folder: RelayHost.defaultFolder, side: RelaySide.app));
}

/// A relay hosted from the app (docs/network/open-network.md, section 5): the same hub satellite.im runs
/// (services/relay/lib/hub.dart), in the app.
///
/// - **Its own key and folder**, under the folder this copy of the app keeps everything in (`relay/`: on a computer
///   beside the app's store, on Android in the app's files): `relay-key.json` (its name to everyone), `homes.json`
///   (where its people said they live), `hub-v2.json` (who signs in the newer way). Nothing anyone said is written.
/// - **Small limits**, through the hub's own: 200 connections, 32 MB kept for people who are away (24 MB held for
///   them, 8 MB of what rooms keep), a budget of 16 MB for what connections hold on their way in and out, and the
///   federation's queue for its public relay 8 MB.
/// - **A pass phrase**, where the person sets one: the hub's own option (services/relay/lib/hub.dart, `pass`), asked of everyone
///   who uses it, this app included (in memory it gives the proof as anyone does).
/// - **Reached three ways:** by this app in memory ([dialHere]: a HubLink straight to a HubSocket, no socket); by
///   devices on the same network at `ws://address:port/hub` ([lanUrls]); and over Direct by anyone given its address
///   ([directUrl]), a hub connection on channel 1 to this device's node, with Direct on at both ends.
/// - **Linked to a public relay** (`via`, satellite.im's): it dials out as a relay with no address does and asks to stay
///   (services/relay/lib/federation.dart), so nothing needs to reach in; its people's home records name it
///   (`ghost-relay://<its name>?via=…`) and others reach them through that link. satellite.im doesn't take such links yet
///   ([viaLink] says so, as the public relay answered).
/// - **Up while the app runs:** on a computer as long as it is open; on Android while the app is in use (stopped a
///   minute after it is put away, started as it comes back). Stopping closes every connection (their apps see their
///   relay gone and try again by themselves) and loses what it kept in memory; what it keeps in its folder stays.
/// - **A circle relay, once its host set it up** (docs/network/circle-relays.md, sections 1 and 2; Settings › Host Relay):
///   its limits in `limits.json` ([LimitsFile]) in place of the small ones. The disk the host gave is split 20/70/10
///   between rooms' history, Files spaces' files and DMs held for people away, each kept on the chosen drive (`held/`,
///   `files/`); every connection, Files and hops pass through the host's caps ([Traffic]), counted for the month in
///   `usage.json`; no new file is taken within 5% of a full drive. Its counts every [lookEvery] are [stats].
class RelayHost extends ChangeNotifier implements RelayHosting, PublicSharing, SharedWithUplinkRelay {
  RelayHost({
    String Function(String key)? read,
    void Function(String key, String value)? write,
    Future<String?> Function(String name)? secretRead,
    Future<void> Function(String name, String value)? secretKeep,
    Future<Directory?> Function()? folder,
    P2p? Function()? p2p,
    FedDial? viaDial,
    this.viaPorts = const {},
    this.viaPlain = false,
    String? via,
    InternetAddress? listenOn,
    Future<List<String>> Function()? addresses,
    bool? phone,
    Timer Function(Duration after, void Function() then)? timer,
    String Function()? hubUrl,
    Future<String?> Function(String url)? useRelay,
    Future<void> Function(String url)? moveBack,
    void Function(String url)? forgetHub,
    void Function()? passChanged,
    RelayPlace? Function()? zonePlace,
    bool Function()? routesDirect,
    this.handover,
    this.commitChoices,
    Future<List<DriveChoice>> Function()? drives,
  })  : _drives = drives,
        _read = read ?? Net.instance.recall,
        _write = write ?? Net.instance.remember,
        _secretRead = secretRead ?? Sms.instance.secretRead,
        _secretKeep = secretKeep ?? Sms.instance.secretKeep,
        _folder = folder ?? defaultFolder,
        _p2p = p2p ?? (() => Net.instance.p2p),
        _viaDial = viaDial ?? (_inTest ? _noVia : null),
        _zonePlace = zonePlace ?? (_inTest ? (() => null) : _zoneRelayPlace),
        // Under a test, this machine alone, at a port it is given: a test never opens a door to the network (a
        // computer's firewall would ask the person sitting at it).
        _listenOn = listenOn ?? (_inTest ? InternetAddress.loopbackIPv4 : InternetAddress.anyIPv4),
        _addresses = addresses ?? (_inTest ? (() async => const ['127.0.0.1']) : lanAddresses),
        phone = phone ?? PlatformInfo.isAndroid,
        _timer = timer ?? Timer.new,
        _hubUrl = hubUrl ?? (() => Net.instance.hubUrl),
        _useRelay = useRelay ?? _netUseRelay,
        _moveBack = moveBack ?? ((url) => Net.instance.setHub(url)),
        _forgetHub = forgetHub ?? ((url) => Net.instance.remember('net_hub', url)),
        _passChanged = passChanged ?? (() => Net.instance.hub?.passAgain()),
        _routesDirect = routesDirect ?? (() => Net.instance.directOn),
        _defaultVia = via ?? Net.defaultHub;

  /// Whether this device can host a relay: a computer, or an Android phone. Not an iPhone (an app there is stopped as
  /// soon as it is put away, and may not listen for others), not a browser.
  static bool get canHost => hostingPlatform(
    web: PlatformInfo.isWeb, mac: PlatformInfo.isMacOS, windows: PlatformInfo.isWindows, linux: PlatformInfo.isLinux, android: PlatformInfo.isAndroid,
  );

  static bool get _inTest => PlatformInfo.environment.containsKey('FLUTTER_TEST');

  /// Under a test, the public relay is never dialled unless the test says how: nothing leaves the machine by itself.
  static Future<HubSocket> _noVia(Uri url) => Future.error(const DialRefused('a test dials no relay it did not set up'));

  static Future<String?> _netUseRelay(String url) async => (await Net.instance.useRelay(url)).problem;

  final String Function(String key) _read;
  final void Function(String key, String value) _write;
  final Future<String?> Function(String name) _secretRead;
  final Future<void> Function(String name, String value) _secretKeep;
  final Future<Directory?> Function() _folder;
  final P2p? Function() _p2p;
  final FedDial? _viaDial;
  final InternetAddress _listenOn;
  final Future<List<String>> Function() _addresses;
  final Timer Function(Duration after, void Function() then) _timer;
  final String Function() _hubUrl;
  final Future<String?> Function(String url) _useRelay;
  final Future<void> Function(String url) _moveBack;
  final void Function(String url) _forgetHub;
  final void Function() _passChanged;
  final bool Function() _routesDirect;
  final Future<List<DriveChoice>> Function()? _drives;

  /// How this relay is shared with the other program that may run it (Uplink, or Uplink Relay: lib/relay_host/handover.dart):
  /// only the side the person chose runs it, holding the folder's lock while it does; the other hands it over at its next
  /// look. None: this one alone runs it, as before there was Uplink Relay.
  final RelayHandover? handover;
  final Future<void> Function(Map<String, String>)? commitChoices;

  /// The other side runs it now, as the person chose ([handover]): not a problem, so not [HostState.failed].
  @override
  bool get handedAway => _life.elsewhere;

  @override
  bool get otherSideRuns => _life.elsewhere && _life.otherRuns;

  late HostLifecycle _life = hostingInitial();

  HostTransition _advance(HostSignal signal, {bool? home, bool? runner, bool? online, bool? away, bool missingPass = false, bool enabled = false}) {
    final step = hostingAdvance(_life, (
      signal: signal, home: home, runner: runner, online: online, away: away,
      seat: handover != null, missingPass: missingPass, phone: phone,
      enabled: enabled, running: _hub != null, starting: _starting != null, wifiOnly: _limits?.wifiOnly,
    ));
    _life = step.state;
    if (step.event case final event?) _log(RelayEvent.values.byName(event));
    if (step.delay case final ms? when step.action != HostingAction.pauseLater) {
      _lookAgain(Duration(milliseconds: ms));
    }
    if (step.notify) notifyListeners();
    return step;
  }

  static final _timings = hostingTimings();
  static final _bounds = hostingDefaults();

  /// How long the side the person moved it to waits for the other to let it go: the other's next look
  /// ([lookEvery]) and its stop.
  static final handoverWait = Duration(milliseconds: _timings.handover);

  /// The choices that move with the relay from one side to the other (with its pass phrase); its key and what it keeps
  /// are in the folder both use.
  static final movedKeys = List<String>.unmodifiable(hostingMovedKeys());

  /// The last move ([RelayHandover.homeAt]) this side handed its choices over for, where it wasn't running it.
  static const givenKey = 'relay_host_given';

  /// Ports besides 443 the public relay may be dialled at, and whether `ws://` may be (a local relay, for a test).
  final Set<int> viaPorts;
  final bool viaPlain;

  /// Whether this is a phone, where it runs only while the app is in use.
  @override
  final bool phone;

  /// The public relay it stays linked to unless the person chose another: Uplink's own.
  final String _defaultVia;

  @override
  String get via => hostingSavedHub(_read(viaKey), _defaultVia);

  /// The choices it keeps (with the app's), and the secret: whether it is on, the local network's door and port, the
  /// relay this app used before it moved onto this one, the relay's name once known, the link helpers its people's
  /// direct links use, and the pass phrase.
  static const onKey = 'relay_host_on', lanKey = 'relay_host_lan', portKey = 'relay_host_port', beforeKey = 'relay_host_before', idKey = 'relay_host_id', helpersKey = 'relay_host_helpers', viaKey = 'relay_host_via', passKey = 'relay_host_pass';

  /// A circle relay's choices kept with the app's: the circles chosen (room hashes), what happened lately, and its limits
  /// where it has no folder to keep them in (under a test).
  static const circlesKey = 'relay_host_circles', activityKey = 'relay_host_activity', limitsKey = 'relay_host_limits';
  static const _quickKey = 'relay_host_quick';

  /// The port devices on the same network reach it at, unless the person chose another.
  static final defaultPort = _bounds.port;

  /// Its limits (the hub's own settings): connections, what it keeps for people away and for rooms, and what
  /// connections hold together and each.
  static final maxConnections = _bounds.connections, heldBytes = _bounds.held, roomKeepBytes = _bounds.history;
  static final wireMost = _bounds.wireMost, wireEach = _bounds.wireEach;

  /// What it keeps of who signs in and where people live: v2 keys (and new ones an hour, from everywhere), its own
  /// people's home records and others'.
  static final maxSignsV2 = _bounds.signs, newV2AnHourAll = _bounds.newSigns, homesOwn = _bounds.homesOwn, homesOthers = _bounds.homesOthers;

  /// The local network's door ([LanDoor]): the most connections at it at once, all together and from one address, and
  /// how long one may take to finish its request before it is closed.
  static final doorMost = _bounds.doorMost, doorEach = _bounds.doorEach, doorThrough = _bounds.doorThrough;
  static final doorWait = Duration(milliseconds: _timings.door);

  /// What waits for the public relay while it can't be reached.
  static final viaQueue = _bounds.viaQueue;

  /// How long after the app is put away a phone's relay stops.
  static final awayFor = Duration(milliseconds: _timings.away);

  /// How often what it shows is looked at again while it runs (connections, the link to via, Direct).
  static final lookEvery = Duration(milliseconds: _timings.look);

  /// Where it keeps its files: `relay/` under the folder this copy of the app keeps everything in (a computer's store
  /// folder; Android's files); in memory where there is none, and under a test.
  static Future<Directory?> defaultFolder() async {
    if (_inTest) return null;
    if (PlatformInfo.isAndroid) return Directory('${Directory.systemTemp.parent.path}/files/relay');
    final app = AppAccountProfiles.appFolder;
    return app == null ? null : Directory('$app${PlatformInfo.pathSeparator}relay');
  }

  /// This device's addresses on its local networks (IPv4, as the door listens), at most four: private ones on a network
  /// of its own ([lanAddressOk]), never a phone's mobile data (found in the second review, 2026-11-23: it listed those).
  static Future<List<String>> lanAddresses() async {
    try {
      final all = await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4);
      return hostingInterfaces([
        for (final i in all) for (final a in i.addresses) (name: i.name, address: a.address, bytes: a.rawAddress),
      ]);
    } catch (_) {
      return const [];
    }
  }

  /// Whether [a], on the network interface named [interface], is an address of a local network the door may be reached
  /// at: a private IPv4 address (10/8, 172.16/12, 192.168/16), on an interface that isn't a phone's mobile data
  /// (Android's rmnet, ccmni and pdp, and the clat and v4- ones made over them).
  static bool lanAddressOk(String interface, InternetAddress a) => hostingLan(interface, a.rawAddress);

  /// The addresses of this device the door takes connections at: those it lists ([lanUrls]).
  Set<String> _doorAt = const {};

  Hub? _hub;
  Federation? _fed;
  Files? _files;
  Traffic? _traffic;
  HttpServer? _server;
  LanDoor? _lanDoor;
  Future<void>? _starting;
  HostState get _state => HostState.values.byName(_life.phase.name);
  String? _problem, _lanProblem;
  String? _pass;
  List<String> _lanUrls = const [];
  Timer? _away, _look;
  Object? _shown;
  P2p? _direct;
  StreamSubscription<P2pStream>? _directSub;
  final Set<_DirectSocket> _directSockets = {};
  final Set<_MemoryPair> _pairs = {};

  HostAccess _access([RelaySide? home]) => hostingAccess(
    power: _read(onKey), configured: _limits != null, phone: phone, side: handover?.side.name, home: home?.name,
  );

  @override
  bool get on => _access().enabled;
  @override
  HostState get state => _state;
  @override
  String? get problem => _state == HostState.failed ? _problem : _lanProblem;
  @override
  String? get relayId => _fed?.id ?? hostingSavedId(_read(idKey));
  @override
  int get connections => _hub?.connected ?? 0;

  /// How many connections are at the local network's door now, and how many it closed (full, or too slow); for a test.
  int get doorOpen => _lanDoor?.open ?? 0;
  int get doorClosed => (_lanDoor?.turnedAway ?? 0) + (_lanDoor?.timedOut ?? 0);
  /// This device's zone's city ([thisDeviceZonePlace]) as the relay says a place.
  static RelayPlace? _zoneRelayPlace() {
    final z = thisDeviceZonePlace();
    return z == null ? null : RelayPlace(city: z.city, lat: z.lat, lon: z.lon);
  }

  /// Where this device's time zone puts it, asked once.
  final RelayPlace? Function() _zonePlace;
  late final RelayPlace? _zone = _zonePlace();

  static const placeKey = 'relay_host_place';

  @override
  String? get placeCity => _zone?.city;

  @override
  bool get placeShown => hostingEnabled(HostSetting.place, _read(placeKey));

  /// What its hello says of where it is.
  RelayPlace? get _placeSaid => placeShown ? _zone : null;

  @override
  Future<void> setPlaceShown(bool on) => _edit(HostSetting.place, enabled: on, saved: _read(placeKey));
  @override
  bool get lan => hostingEnabled(HostSetting.lan, _read(lanKey));
  @override
  int get port => hostingSavedPort(_read(portKey), _inTest ? 0 : defaultPort);
  @override
  List<String> get lanUrls => _lanUrls;
  @override
  bool get directBuilt => _p2p() != null;
  @override
  bool get directOn => _directWanted(_p2p());
  @override
  bool get directHelped => _p2p()?.helpers.isNotEmpty ?? false;

  /// Whether channel 1 is to be open on [p2p]: its route is on, or Direct is switched on in the routes (the node is
  /// made with Direct on, but its route starts only with someone to reach: a relay with no friends of its keeper's
  /// still takes joiners; found in the fourth review, 2026-11-23).
  HostingRoutes _routes(P2p? p2p) => hostingRoutes((
    quick: _quick, lan: _read(lanKey), live: _fed?.id, saved: _read(idKey), current: _hubUrl(),
    shared: _sharePublic, public: _limits?.public == true, handedAway: handedAway,
    directWhenDown: _limits?.directWhenDown == true, built: p2p != null, directOn: p2p?.on == true, routeOn: p2p != null && !p2p.on && _routesDirect(),
  ));

  bool _directWanted(P2p? p2p) => _routes(p2p).direct;
  @override
  bool get hasPass => (_pass ?? '').isNotEmpty;
  @override
  String? get ownPass => hasPass ? _pass : null;

  /// The hub, while it runs, for a test to look at.
  @visibleForTesting
  Hub? get hub => _hub;

  /// The federation, while it runs, for a test to look at.
  @visibleForTesting
  Federation? get federation => _fed;

  // --- sharing with everyone on Uplink (public_share.dart) ---------------------------------------------------------

  bool _sharePublic = false;

  /// The relay's limits.json, as stage 1 writes it in its folder; empty where there is none or it can't be read.
  Future<String> _limitsText(Directory? dir) async {
    if (dir == null) return '';
    try {
      return await relayLimitsFile(dir).readAsString();
    } catch (_) {
      return '';
    }
  }

  @override
  bool get sharePublic => _sharePublic;

  @override
  Future<void> setSharePublic(bool on) async {
    await _loadLimits();
    final dir = await _folder();
    if (dir != null) {
      await dir.create(recursive: true);
      final updated = hostingShare(await _limitsText(dir), on);
      await relayLimitsFile(dir).writeAsString(updated, flush: true);
      _limits = HostLimits.decode(updated);
    } else if (_limits != null) {
      _limits = _limits!.copyWith(public: on);
      _write(limitsKey, _limits!.encode());
    }
    _sharePublic = on;
    await _edit(HostSetting.shared);
  }

  @override
  PublicShareView get publicShare {
    final fed = _fed;
    if (fed == null || _state != HostState.up) return const PublicShareView();
    final s = fed.publicShare, kept = fed.publicStore?.counts;
    return PublicShareView(state: s.state, wait: s.wait, chunks: kept?.chunks ?? 0, copies: kept?.copies ?? 0, bytes: kept?.bytes ?? 0);
  }

  @override
  String? get ownUrl => _published().own;

  HostPublication _published({String? node, String? current}) => hostingPublication((
    live: _fed?.id, saved: _read(idKey), via: _read(viaKey), fallback: _defaultVia,
    node: node, up: _state == HostState.up, current: current,
  ));

  String get canonicalVia => _published().canonical;

  @override
  String? get directUrl => _published(node: _directNode).direct;

  String? get _directNode {
    final p2p = _direct;
    if (p2p == null || !p2p.on || !_channelOpen) return null;
    try {
      return p2p.node.state.value == P2pState.up ? p2p.nodeId : null;
    } catch (_) {
      return null;
    }
  }

  @override
  bool isMine(String url) => _published(current: url).mine;

  @override
  bool get inUse => isMine(_hubUrl());

  @override
  ViaLink get viaLink {
    final fed = _fed;
    final l = _state == HostState.up ? fed?.viaLink : null;
    final view = hostingLinkStatus(linked: l?.linked, stays: l?.stays ?? false, reason: l?.why);
    return ViaLink(ViaKind.values.byName(view.kind), said: view.said, next: view.retry ? l?.next : null);
  }

  // --- starting and stopping ---------------------------------------------------------------------------------------

  @override
  Future<void> startIfOn() async {
    if (handover != null) await lookAtHandover();
    // Started, the limits are read as it starts; never held up by them, so a slow folder holds up no route (the second
    // review, 2026-11-23).
    if (on) {
      await _start();
    } else {
      await _loadLimits();
    }
  }

  /// Where the person moved the relay to the other side and this one isn't running it, hands this side's choices over,
  /// once for each move; where something was handed to this side while it runs it, takes it. Called as it starts, and
  /// at each look while it runs; the window or the app may call it more often.
  Future<void> lookAtHandover() async {
    final seat = handover;
    if (seat == null || _handing) return;
    _handing = true;
    try {
      final home = await seat.home() == seat.side;
      if (!home) {
        _advance(HostSignal.moved, home: home);
        _advance(HostSignal.runner, runner: await seat.runner() == seat.side.other);
      }
      HostMove move(int? at) => hostingMove((
        home: home, running: _hub != null, starting: _starting != null, away: handedAway, holding: seat.holding,
        used: _read(idKey).isNotEmpty, at: at, sent: _read(givenKey),
      ));
      var step = move(null);
      int? at;
      if (step == HostMove.readTime) {
        at = await seat.homeAt();
        step = move(at);
      }
      if (step == HostMove.takeBack) {
        _advance(HostSignal.returnHome);
        step = hostingResumed(enabled: on, running: _hub != null, holding: seat.holding);
      }
      switch (step) {
        case HostMove.handOver:
          // Write while this side still holds the lock.
          await seat.give(_movedChoices(), _pass);
          _write(givenKey, '${await seat.homeAt()}');
          await _stop();
          return;
        case HostMove.sendSettings:
          await _readPass();
          await seat.give(_movedChoices(), _pass);
          _write(givenKey, '$at');
          notifyListeners();
          return;
        case HostMove.start:
          unawaited(_start());
        case HostMove.checkSettings:
          if (await _takeHanded(seat)) {
            await _stop();
            await _start();
          }
        case HostMove.readTime:
        case HostMove.takeBack:
        case HostMove.wait:
          return;
      }
    } catch (_) {
      await _stop();
      _advance(HostSignal.failed);
      _problem = 'Relay transfer failed. Restore the pass phrase and check storage permissions, then retry.';
      notifyListeners();
    } finally {
      _handing = false;
    }
  }

  bool _handing = false;

  /// While the other side has it, looked at again every [lookEvery]: moved back, this side starts it; and this side's
  /// choices are handed over for each move. Stopped as the routes go ([shutdown]).
  Timer? _awayLook;

  HostProbe _probe([bool? transfer]) => hostingProbe(
    away: handedAway, enabled: on, failed: _state == HostState.failed, seat: handover != null, transfer: transfer,
  );

  void _lookAgain([Duration? after]) {
    _awayLook ??= _timer(after ?? lookEvery, () {
      _awayLook = null;
      switch (_probe()) {
        case HostProbe.handover: unawaited(lookAtHandover());
        case HostProbe.lookForTransfer: unawaited(_waitForTransfer());
        default: break;
      }
    });
  }

  Future<void> _waitForTransfer() async {
    final dir = await _folder();
    if (dir == null || _probe() != HostProbe.lookForTransfer) return;
    final file = File('${dir.path}${PlatformInfo.pathSeparator}${RelayHandover.handedName}');
    switch (_probe(await file.exists())) {
      case HostProbe.start: await _start();
      case HostProbe.wait: _lookAgain();
      default: break;
    }
  }

  Map<String, String> _movedChoices() => {for (final k in movedKeys) k: _read(k)};

  Future<void> _readPass() async {
    _pass = await RelayPassPolicy(await _folder()).load(() => _secretRead(passKey));
  }

  Future<void> _savePass(String p, {bool transfer = false}) async {
    await RelayPassPolicy(await _folder()).save(p, (v) => _secretKeep(passKey, v), () => _secretRead(passKey), transfer: transfer);
    _pass = p.isEmpty ? null : p;
  }

  Future<bool> _takeHanded(RelayHandover seat) async {
    final handed = await seat.receive(choicesOnly: true, commit: (h) async {
      final choices = h.settings;
      if (commitChoices != null) {
        await commitChoices!(choices);
      } else {
        choices.forEach(_write);
      }
      await _savePass(h.pass ?? '', transfer: true);
    });
    return handed != null;
  }

  Future<void> _start() {
    if (_hub != null) return Future.value();
    return _starting ??= _startNow().whenComplete(() => _starting = null);
  }

  Future<void> _startNow() async {
    _advance(HostSignal.begin);
    _problem = null;
    notifyListeners();
    try {
      final dir = await _folder();
      if (dir != null) await dir.create(recursive: true);
      final seat = handover;
      if (seat != null) {
        final plan = _advance(HostSignal.seat, home: await seat.home() == seat.side);
        final wait = plan.wait;
        if (wait == null) {
          notifyListeners();
          return;
        }
        if (!await seat.takeWithin(Duration(milliseconds: wait))) {
          throw _StillThere(seat.side.other);
        }
        await _takeHanded(seat);
      }
      await _loadLimits();
      final limits = _limits;
      // Check before the first outbound dial as well as while running.
      final plan = hostingStartPlan(limits: limits?.record, folder: dir?.path, phone: phone);
      final check = _advance(HostSignal.address, online: plan.watch ? (await _addresses()).isNotEmpty : null);
      if (check.action == HostingAction.pause) {
        _watchNetwork();
        await handover?.release();
        _advance(HostSignal.stop);
        notifyListeners();
        return;
      }
      // A circle relay keeps its history and files on the drive its host chose, its own folder unless another.
      final data = plan.data == null ? null : Directory(plan.data!);
      if (data != null) await data.create(recursive: true);
      final traffic = limits == null ? null : Traffic(limits: _forRelay(limits), usageFile: dir == null ? null : relayUsageFile(dir), drivePath: data?.path);
      traffic?.circles(_circleRooms);
      await _readPass();
      // Linked to the public relay as a relay with no address is: it dials out and asks to stay, and links with no
      // other (list mode, with nobody on the list: its via is always let). Shared with everyone where limits.json says
      // so (public_share.dart): it asks the official relay for public standing too.
      final public = hostingPublicSettings(await _limitsText(dir));
      final share = public.shared;
      late final Federation fed;
      fed = Federation(
        dataDir: dir,
        // Its circles' grants, as the app writes them ([setGrants]): shown to the official relay it stays linked to, so
        // it is linked as their circle relay and their Files spaces' chunks are placed on it.
        config: FedConfig(mode: FedMode.list, via: canonicalVia, plain: viaPlain, ports: viaPorts, grantsFile: dir == null ? '' : '${dir.path}${PlatformInfo.pathSeparator}$grantsFileName', public: PublicConfig(share: share, disk: public.capacity)),
        // Keep the federation's guarded dial. Meter the resulting socket with
        // the very same buckets as the local network and Files.
        dial: traffic == null ? _viaDial : (url) async => _MeteredVia(await (_viaDial ?? fed.guard.dial)(url), traffic),
        queueBytes: viaQueue,
        queuedBytes: viaQueue,
        maxLinks: _bounds.links,
        maxPeers: _bounds.peers,
        // Home records sized for the few who use it, not a server's twenty thousand.
        homes: HomeBook(file: dir == null ? null : File('${dir.path}/homes.json'), maxOwn: homesOwn, maxOthers: homesOthers),
      );
      final hub = Hub(
        federation: fed,
        dataDir: dir,
        maxConnections: maxConnections,
        // A circle relay's share of its disk for DMs held and rooms' history, on disk too; else the small ones, in
        // memory.
        heldBytes: plan.held,
        roomKeepBytes: plan.history,
        keepHeld: data != null,
        heldDir: data == null ? null : Directory('${data.path}${PlatformInfo.pathSeparator}held'),
        // The v2 keys it keeps, and how many new ones an hour, sized for the few who use it (a server's are 200,000 and
        // 5,000: found in the second review, 2026-11-23).
        maxSignsV2: maxSignsV2,
        newV2AnHourAll: newV2AnHourAll,
        wire: WireBudget(most: wireMost, eachOut: wireEach, traffic: traffic),
        pass: _pass,
        // Its key salted with this relay's own name: guesses made into keys for another relay are no use here.
        passSalt: fed.id,
        hosted: true,
        place: _placeSaid,
        trustsProxy: false,
        helpers: _helpers(),
        // A sign-in bound to its own name (this app, in memory); the local network's addresses and its node id over
        // Direct are added as they open.
        names: [fed.id],
      );
      Files? files;
      // Its circles' Files chunks, placed here by the official relays (stage 4; docs/network/circle-relays.md, section 5): in
      // circles/ on the drive the host chose, within the disk given to files, divided between the circles by the
      // shares in limits.json.
      if (data != null) {
        fed.circleStore = _HostedCircleStore(
          traffic: traffic!,
          dir: Directory('${data.path}${PlatformInfo.pathSeparator}circles'),
          disk: () => hostingAvailable(total: plan.files!, used: files?.used ?? 0, other: fed.publicStore?.used ?? 0, ceiling: null),
          circles: () => hostingGrantRooms(rooms: fed.ownGrantRooms.toList(), quick: _quick, chosen: _read(circlesKey)),
          keepGranted: hub.keepGranted,
          diskOk: () => hostingAccepting(low: traffic.diskLow, capped: traffic.capped, degraded: hub.persistenceDegraded),
          shares: () => _limits?.shares ?? const {},
          public: () => _sharePublic,
        );
      }
      // Finish counting replicas before the other stores check available space.
      await fed.circleStore?.prepare();
      if (share) {
        final capacity = public.capacity;
        fed.publicStore = _HostedPublicStore(
          capacity: capacity,
          dir: dir == null ? null : Directory('${dir.path}/public'),
          available: () => (plan.files ?? capacity, files?.used ?? 0, fed.circleStore?.used ?? 0),
        );
      }
      _sharePublic = share;
      // Load existing reservations before the first link can accept new chunks.
      if (data != null) {
        files = Files(
          dir: Directory('${data.path}${PlatformInfo.pathSeparator}files'),
          config: _HostedFilesConfig(plan.files!, () => (fed.circleStore?.used ?? 0, fed.publicStore?.used ?? 0)),
          traffic: traffic,
        );
        await files.start();
      }
      hub.start();
      traffic?.start();
      _fed = fed;
      _hub = hub;
      _files = files;
      _traffic = traffic;
      _since = DateTime.now();
      _advance(HostSignal.started);
      if (plan.watch) _watchNetwork();
      if (_read(idKey) != fed.id) _write(idKey, fed.id);
      _advance(HostSignal.published);
      if (lan) await _openLan();
      _openDirect();
      _watch();
    } catch (e) {
      await _teardown();
      _advance(HostSignal.failed, missingPass: e is StateError && e.message == RelayPassPolicy.unavailable);
      _problem = 'It couldn\'t start: ${'$e'.split('\n').first}';
    }
    notifyListeners();
  }

  /// The link helpers its people's direct links use (services/relay/lib/hub.dart `helpers`): those this device's own relay last
  /// named, kept so the relay names them still once this app is on it.
  List<String> _helpers() {
    final choice = hostingHelpers(_p2p()?.helpers ?? const <String>[], _read(helpersKey));
    if (choice.save case final value?) _write(helpersKey, value);
    return choice.names;
  }

  Future<void> _stop() async {
    _away?.cancel();
    _away = null;
    final starting = _starting;
    if (starting != null) await starting;
    _advance(HostSignal.stopping);
    await _teardown();
    _advance(HostSignal.stop);
    _problem = null;
    _lanProblem = null;
    notifyListeners();
  }

  /// Everything closed: the door, Direct's channel, every connection (each told the relay is going), the link to the
  /// public relay; what it keeps in its folder written.
  Future<void> _teardown() async {
    _look?.cancel();
    _look = null;
    final hub = _hub, server = _server, files = _files, traffic = _traffic;
    _hub = null;
    _fed = null;
    _files = null;
    _traffic = null;
    _since = null;
    _stats.value = RelayStats.none;
    _server = null;
    _lanDoor = null;
    _lanUrls = const [];
    await _closeDirect();
    for (final p in _pairs.toList()) {
      p.cut();
    }
    _pairs.clear();
    // Finish any staged replica writes before handing the folder to another process.
    await hub?.stopAsync();
    files?.stop();
    traffic?.close();
    await server?.close(force: true);
    // Let go once what it keeps is written: the other side may start it the moment it is.
    await handover?.release();
  }

  // --- the local network's door ------------------------------------------------------------------------------------

  Future<void> _openLan() async {
    final hub = _hub;
    if (hub == null || _server != null) return;
    try {
      // Counted and timed at the door, before dart:io's server sees a byte ([LanDoor]).
      final door = LanDoor(await ServerSocket.bind(_listenOn, port), most: doorMost, each: doorEach, eachThrough: doorThrough, wait: doorWait, localOk: (a) => _doorAt.contains(a.address));
      final server = HttpServer.listenOn(door)..idleTimeout = doorWait;
      // Stopped while it was being opened.
      if (!identical(hub, _hub)) {
        await server.close(force: true);
        return;
      }
      _server = server;
      _lanDoor = door;
      server.listen((r) => unawaited(_door(r).catchError((Object _) {})), onError: (Object _) {});
      final found = await _addresses();
      _advertise(hub, server, found);
      _lanProblem = null;
    } catch (e) {
      final taken = hostingPortTaken(e is SocketException ? e.osError?.errorCode : null);
      _lanProblem = taken ? 'Devices on this network can\'t reach it: port $port is taken on this device. Choose another port.' : 'Devices on this network can\'t reach it: port $port couldn\'t be opened (${e is SocketException ? e.message : e}).';
    }
  }

  Future<void> _closeLan() async {
    final server = _server;
    _server = null;
    _lanDoor = null;
    _lanUrls = const [];
    await server?.close(force: true);
  }

  /// A request at the local network's door: the hub, at any address ending `/hub`; a line saying what this is,
  /// anywhere else.
  Future<void> _door(HttpRequest r) async {
    final reply = hostingDoor(
      admitted: _lanDoor?.through(r.connectionInfo?.remoteAddress, r.connectionInfo?.remotePort) ?? true,
      upgrade: WebSocketTransformer.isUpgradeRequest(r), hub: _hub != null, files: _files != null,
      path: r.uri.path, first: r.uri.pathSegments.firstOrNull, full: doorFullWords,
    );
    switch (reply.endpoint) {
      case HostEndpoint.hub: return _hub!.accept(r);
      case HostEndpoint.files: return _files!.handle(r);
      case HostEndpoint.busySocket:
        try {
          final ws = await WebSocketTransformer.upgrade(r);
          ws.add(reply.body!);
          await ws.close(reply.code, reply.reason);
        } catch (_) {}
        return;
      case HostEndpoint.busy:
      case HostEndpoint.welcome:
      case HostEndpoint.missing:
        break;
    }
    r.response
      ..persistentConnection = false
      ..statusCode = reply.code!;
    if (reply.body case final body?) {
      r.response
        ..headers.contentType = ContentType.text
        ..write(body);
    }
    await r.response.close();
  }

  // --- Direct ------------------------------------------------------------------------------------------------------

  /// Opens channel 1 to anyone on the direct network, where this build has it and Direct is on: hub connections from
  /// devices it never heard of (lib/net/p2p/node.dart, openToAll), each taken as one more connection to the hub. A
  /// phone's node is kept up meanwhile ([P2p.busy]).
  void _openDirect() {
    final p2p = _p2p();
    if (p2p == null) return;
    if (!identical(p2p, _direct)) {
      _direct?.removeListener(_directChanged);
      _direct = p2p;
      p2p.addListener(_directChanged);
    }
    _directChanged();
  }

  bool _channelOpen = false, _upping = false;

  @override
  void directChanged() {
    if (_hub == null) return;
    final now = _p2p();
    if (identical(now, _direct)) return _directChanged();
    // The old one's channel closed (where it had one), then the new one taken.
    final turn = ++_directTurn;
    unawaited(_closeDirect().then((_) {
      if (_hub != null && turn == _directTurn) _openDirect();
      _notifyIfChanged();
    }).catchError((Object _) {}));
  }

  int _directTurn = 0;

  /// Direct switched on or off, or its node came up with an id: channel 1 follows.
  void _directChanged() {
    final p2p = _direct, hub = _hub;
    if (p2p == null) return;
    final want = hub != null && _directWanted(p2p);
    HostChannel next() => hostingChannel(wanted: want, open: _channelOpen, on: p2p.on, upping: _upping);
    var step = next();
    if (step == HostChannel.open) {
      _channelOpen = true;
      p2p.busy(true);
      try {
        p2p.node.openToAll(const {P2pChannel.hub, P2pChannel.relays});
      } catch (_) {}
      try {
        _directSub = p2p.node.opened.listen((s) {
          if (s.channel == P2pChannel.hub) _takeStream(s);
          if (s.channel == P2pChannel.relays) _takeHop(s, p2p);
        }, onError: (Object _) {});
      } catch (_) {}
      unawaited(p2p.up().then((_) => _directChanged(), onError: (Object _) {}));
      // Opening the stream may have brought its node up synchronously.
      step = next();
    } else if (step == HostChannel.close) {
      unawaited(_closeDirect(keepListening: true));
    }
    // Its route came on after the channel was opened (Direct switched on, its route started a moment later): the node
    // is brought up now, once at a time.
    if (step == HostChannel.checkNode) {
      var down = false;
      try {
        down = p2p.node.state.value == P2pState.off;
      } catch (_) {}
      if (down) {
        _upping = true;
        unawaited(p2p.up().then((_) {}, onError: (Object _) {}).whenComplete(() {
          _upping = false;
          if (identical(p2p, _direct)) _notifyIfChanged();
        }));
      }
    }
    final node = _directNode;
    if (hub != null && node != null) hub.names.add(node);
    // The link helpers its device's Direct knows now, named to those who sign in from here on: a relay started before
    // any were known (Direct off, or never on) named none, and joiners over Direct had nothing to find it by.
    if (hub != null && hostingNewHelpers(p2p.helpers.isNotEmpty, listEquals(hub.helpers, Hub.linkHelpers(p2p.helpers)))) hub.helpers = _helpers();
    _notifyIfChanged();
  }

  final _bridges = <CircleBridge>{};

  String? _circleTarget(String room, String target) {
    final node = _directNode;
    final circles = Circles.instance.all.toList();
    final index = hostingForwardIndex((
      open: _channelOpen, running: _hub != null, on: _direct?.on == true,
      helpersOnly: _direct?.helpersOnly ?? true, directWhenDown: limits?.directWhenDown == true,
      room: room, names: [for (final c in circles) c.room], chosen: _read(circlesKey), node: node,
    ));
    if (index == null) return null;
    return hostingTarget(own: relayId, node: node, target: target,
      grants: [for (final g in Circles.instance.relaysOf(circles[index])) (relay: g.relay, direct: g.direct)]);
  }

  void _takeHop(P2pStream s, P2p p2p) {
    if (!hostingAllowHop(active: [for (final b in _bridges) b.incoming.nodeId], from: s.nodeId, enabled: limits?.directWhenDown == true)) {
      unawaited(s.close().catchError((Object _) {}));
      return;
    }
    final bridge = CircleBridge(s);
    _bridges.add(bridge);
    unawaited(bridge.run(_circleTarget, (node) {
      final helper = hostingHint(p2p.helpers);
      return p2p.node.open(node, P2pChannel.hub, hint: helper == null ? null : Whereabouts(helper: helper), timeout: Duration(milliseconds: _timings.dial));
    }).whenComplete(() => _bridges.remove(bridge)));
  }

  void _takeStream(P2pStream s) {
    final hub = _hub;
    if (hub == null) {
      unawaited(s.close().catchError((Object _) {}));
      return;
    }
    final socket = _DirectSocket(s, hub.wire, onGone: (x) => _directSockets.remove(x));
    _directSockets.add(socket);
    // Its place, for what the hub counts by place: the node it came from (keys are free, so everyone's counts hold
    // too).
    // Signed for as reached at this device's node, which the joiner dialled and checks ([Federation.signReached]).
    hub.attach(socket, from: 'p2p:${s.nodeId}', reachedAs: _directNode);
  }

  Future<void> _closeDirect({bool keepListening = false}) async {
    final p2p = _direct;
    if (_channelOpen && p2p != null) {
      _channelOpen = false;
      try {
        p2p.node.openToAll(const {});
      } catch (_) {}
      p2p.busy(false);
    }
    await Future.wait([for (final b in _bridges.toList()) b.close()]);
    await _directSub?.cancel();
    _directSub = null;
    for (final s in _directSockets.toList()) {
      await s.close(1001, 'stopped');
    }
    _directSockets.clear();
    if (!keepListening) {
      p2p?.removeListener(_directChanged);
      _direct = null;
    }
  }

  // --- this app, in memory -----------------------------------------------------------------------------------------

  @override
  Future<HubLink> dialHere() async {
    final starting = _starting;
    if (starting != null) await starting;
    final hub = _hub;
    if (hub == null) throw const HubDialRefused('The relay on this device isn\'t running.');
    final pair = _MemoryPair(onCut: (p) => _pairs.remove(p));
    _pairs.add(pair);
    // The keeper's own app: never asked for the pass phrase, so no stranger's wrong ones can shut it out.
    hub.attach(pair.socket, own: true, reachedAs: _fed?.id);
    return pair.link;
  }

  // --- what it shows -----------------------------------------------------------------------------------------------

  /// Looks again every [lookEvery] while it runs: listeners are told when how many are connected, the link to the
  /// public relay, or the address over Direct changed; and every [addressesEvery], its addresses on the network.
  void _watch() {
    _look?.cancel();
    _look = _timer(lookEvery, () {
      _look = null;
      final look = hostingInspect(tick: _looks, running: _hub != null, direct: _direct != null, handover: handover != null);
      if (look == null) return;
      _looks = look.tick;
      if (look.addresses) unawaited(_lookAtAddresses());
      if (look.direct) _directChanged();
      if (look.handover) unawaited(lookAtHandover());
      _lookAtStats();
      _notifyIfChanged();
      _watch();
    });
  }

  int _looks = 0;

  /// How often its addresses on the network are looked at again while it runs: a computer moved to another network is
  /// shown, and reached, at its address there.
  static final addressesEvery = Duration(milliseconds: _timings.addresses);

  Future<void> _lookAtAddresses() async {
    final hub = _hub, server = _server;
    if (hub == null || server == null) return;
    final found = await _addresses();
    if (!identical(hub, _hub) || !identical(server, _server)) return;
    _advertise(hub, server, found, refresh: true);
  }

  void _advertise(Hub hub, HttpServer server, List<String> found, {bool refresh = false}) {
    final plan = hostingAddresses(found: found, port: server.port, before: refresh ? _lanUrls : null);
    if (plan == null) return;
    _doorAt = found.toSet();
    _lanUrls = plan.urls;
    hub.names.addAll(plan.names);
    if (refresh) _notifyIfChanged();
  }

  void _notifyIfChanged() {
    final v = viaLink;
    final now = (connections, v.kind, v.said, directUrl, _lanUrls.join(' '));
    if (now == _shown) return;
    _shown = now;
    notifyListeners();
  }

  // --- what the person does ----------------------------------------------------------------------------------------

  Future<String?> _edit(HostSetting setting, {bool enabled = false, int number = 0, String text = '', String saved = '', String? defaultHub}) async {
    final command = hostingEdit((
      setting: setting, enabled: enabled, number: number, text: text, saved: saved,
      defaultHub: defaultHub ?? _defaultVia, plain: viaPlain, running: _hub != null,
      lan: lan, inUse: setting == HostSetting.useHere ? isMine(text) : setting == HostSetting.power && !enabled && inUse,
    ));
    if (command.key case final key?) _write(key, command.value);
    for (final effect in command.effects) {
      switch (effect) {
        case HostEffect.start: await _start();
        case HostEffect.stop: await _stop();
        case HostEffect.notify: notifyListeners();
        case HostEffect.moveBack:
          try {
            await _moveBack(_read(beforeKey));
          } catch (_) {}
        case HostEffect.openLan: await _openLan();
        case HostEffect.closeLan:
          await _closeLan();
          _lanProblem = null;
        case HostEffect.storePass:
          try {
            await _savePass(command.value);
          } catch (_) {
            await _edit(HostSetting.saveFailed);
            rethrow;
          }
          await _edit(HostSetting.savedPass);
        case HostEffect.fail:
          _advance(HostSignal.failed);
          _problem = RelayPassPolicy.unavailable;
        case HostEffect.passChanged:
          if (inUse) _passChanged();
        case HostEffect.reportLan: return _lanProblem;
        case HostEffect.badPort: return 'A port is a number from 1024 to 65535.';
        case HostEffect.badHub: return "The relay it stays linked to is a public relay's address, like relay.example.com.";
      }
    }
    return null;
  }

  @override
  Future<void> setOn(bool on) => _edit(HostSetting.power, enabled: on);
  @override
  Future<void> setLan(bool on) => _edit(HostSetting.lan, enabled: on);
  @override
  Future<String?> setVia(String typed) => _edit(HostSetting.via, text: typed, saved: _read(viaKey));
  @override
  Future<String?> setPort(int port) => _edit(HostSetting.port, number: port);
  @override
  Future<void> setPass(String? phrase) => _edit(HostSetting.pass, text: phrase ?? '');

  @override
  Future<String?> useHere() async {
    await _start();
    final own = ownUrl;
    if (_hub == null || own == null) return problem ?? 'The relay on this device isn\'t running.';
    final now = _hubUrl();
    await _edit(HostSetting.useHere, text: now, defaultHub: Net.defaultHub);
    return _useRelay(own);
  }

  @override
  void appAway(bool away) {
    if (!phone) return;
    _away?.cancel();
    _away = null;
    final step = _advance(HostSignal.away, away: away, enabled: on);
    if (step.action == HostingAction.pauseLater) {
      _away = _timer(Duration(milliseconds: step.delay!), () {
        _away = null;
        unawaited(_stop());
      });
    } else if (step.action == HostingAction.start) {
      unawaited(_start());
    }
  }

  @override
  Future<void> signedOut() async {
    _write(onKey, '');
    // Its pass phrase is the person's: forgotten with them. Its folder stays, as when it is switched off.
    _pass = null;
    try {
      final seat = handover;
      final home = seat == null ? null : await seat.home();
      if (_access(home).clearShared) {
        await _savePass('');
      } else {
        await _secretKeep(passKey, '');
      }
    } catch (_) {}
    // The next to sign in here starts on the relay this app used before, not on one that is switched off.
    if (inUse) _forgetHub(_read(beforeKey));
    await _stop();
  }

  @override
  Future<void> shutdown() async {
    _awayLook?.cancel();
    _awayLook = null;
    _netWatch?.cancel();
    _netWatch = null;
    await _stop();
    _direct?.removeListener(_directChanged);
    _direct = null;
  }

  // --- a circle relay ----------------------------------------------------------------------------------------------

  HostLimits? _limits;
  Future<void>? _readingLimits;
  DateTime? _since;
  final _stats = _Stats();

  @override
  HostLimits? get limits => _limits;

  @override
  bool get setUp => _access().setUp;

  @override
  ValueListenable<RelayStats> get stats => _stats;

  @override
  DateTime? get runningSince => _since;

  /// The relay's counts, while it runs, for a test to look at.
  @visibleForTesting
  Traffic? get traffic => _traffic;

  /// Its Files spaces, while it runs as a circle relay, for a test to look at.
  @visibleForTesting
  Files? get files => _files;

  /// Startup and the first switch can both arrive while the folder is opening.
  /// Both must see the saved limits before deciding whether this is a new relay.
  Future<void> _loadLimits() => _readingLimits ??= _readLimits().catchError((Object error, StackTrace stack) {
    _readingLimits = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<void> _readLimits() async {
    final dir = await _folder();
    _limits = dir != null ? readRelayLimits(dir) : HostLimits.decode(_read(limitsKey));
    _sharePublic = _limits?.public ?? false;
    notifyListeners();
  }

  String get _quick => _read(_quickKey);

  @override
  bool get circlesOnly => _routes(null).circlesOnly;

  @override
  Future<String?> prepareForCircles() async {
    await _loadLimits();
    bool? file;
    List<HostCapacity>? volumes;
    HostSetupPlan setup() => hostingPrepare((
      configured: _limits != null, elsewhere: handedAway, file: file, drives: volumes, enabled: on, id: relayId, phone: phone,
    ));
    var plan = setup();
    if (plan.stage == HostPreparation.inspectFile) {
      final dir = await _folder();
      file = dir != null && relayLimitsFile(dir).existsSync();
      plan = setup();
    }
    if (plan.stage == HostPreparation.inspectDrive) {
      volumes = [for (final d in await drives()) (own: d.own, free: d.free, total: d.total)];
      plan = setup();
    }
    switch (plan.stage) {
      case HostPreparation.inspectFile:
      case HostPreparation.inspectDrive:
        throw StateError('Relay setup requested an already completed probe.');
      case HostPreparation.configured:
        return null;
      case HostPreparation.elsewhere:
        return 'Set up this relay in Uplink Relay first.';
      case HostPreparation.checkLimits:
        return 'Check your saved limits in Host Relay before starting.';
      case HostPreparation.noSpace:
        return 'Free up space on this device or choose another drive in Host Relay.';
      case HostPreparation.fresh:
      case HostPreparation.existing:
        break;
    }
    final problem = await setLimits(HostLimits.fromRecord(plan.limits!));
    if (problem == null) {
      for (final choice in plan.choices) {
        _write(choice.key, choice.value);
      }
    }
    return problem;
  }

  // --- Uplink Relay ---------------------------------------------------------------------------------------------------

  @override
  bool get mayHandOver => _access().mayHandOver;

  @override
  Future<void> runIn({required bool uplinkRelay}) async {
    final seat = handover;
    if (seat == null) return;
    await seat.setHome(uplinkRelay ? seat.side.other : seat.side);
    await lookAtHandover();
    notifyListeners();
  }

  /// The folder, once known: [noteCircles] and [notedCircles] are called as the screens draw, so never wait for it.
  Directory? _known;
  String _noted = '';

  @override
  void noteCircles(List<HostCircle> circles) {
    final text = hostingNote([
      for (final c in circles) (room: c.room, name: c.name, members: c.members, owner: c.owner, mine: c.mine, rooms: c.rooms.toList()),
    ], circlesChosen.toList());
    if (text == _noted) return;
    _noted = text;
    unawaited(() async {
      final dir = _known ??= await _folder();
      if (dir == null) return;
      try {
        await dir.create(recursive: true);
        final f = File('${dir.path}/circles.json');
        await File('${f.path}.new').writeAsString(text, flush: true);
        await File('${f.path}.new').rename(f.path);
      } catch (_) {}
    }());
  }

  @override
  List<HostCircle> notedCircles() {
    final dir = _known;
    if (dir == null) {
      unawaited(_folder().then((d) {
        if (d != null && _known == null) {
          _known = d;
          notifyListeners();
        }
      }));
      return const [];
    }
    try {
      final saved = hostingNotes(File('${dir.path}/circles.json').readAsStringSync());
      return [for (final c in saved) HostCircle(room: c.room, name: c.name, members: c.members, owner: c.owner, mine: c.mine, rooms: c.rooms.toSet())];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<HostLimits?> loadLimits() async {
    await _loadLimits();
    return _limits;
  }

  @override
  Future<String?> setLimits(HostLimits limits) async {
    await _loadLimits();
    final was = _limits;
    HostLimitsChange adjustment() => hostingAdjust(before: was?.record, after: limits.record, running: _hub != null, metered: _traffic != null, quick: _quick);
    if (adjustment().change == HostAdjustment.same) return null;
    try {
      final dir = await _folder();
      if (dir != null) {
        writeRelayLimits(dir, limits);
      } else {
        _write(limitsKey, limits.encode());
      }
    } catch (e) {
      return 'Its limits couldn\'t be kept: ${'$e'.split('\n').first}';
    }
    _limits = limits;
    final plan = adjustment();
    if (plan.event case final event?) _log(RelayEvent.values.byName(event));
    // Rates, the month's cap and its day change in place; the disk and the drive are the hub's and Files' own from their
    // start, so a running relay starts again with them (and one running with no limits at all, to take them).
    final traffic = _traffic;
    final change = plan.change;
    if (change == HostAdjustment.restart) {
      await _stop();
      await _start();
    } else {
      traffic?.setLimits(_forRelay(limits));
      if (change == HostAdjustment.direct) directChanged();
      _lookAtStats();
    }
    notifyListeners();
    return null;
  }

  /// The file in the relay's folder its circles' grants are written to, which Uplink Relay reads too.
  static const grantsFileName = 'grants.json';

  @override
  Future<void> setGrants(List<Map<String, Object?>> grants, {Map<String, Object?>? keeper}) async {
    final dir = await _folder();
    if (dir == null) return;
    final text = hostingGrantRecord(jsonEncode(grants), keeper == null ? null : jsonEncode(keeper));
    final f = File('${dir.path}${PlatformInfo.pathSeparator}$grantsFileName');
    if (f.existsSync() && f.readAsStringSync() == text) return;
    // Report failures to an interactive switch. Background sync retries later.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> forgetLimits() async {
    await _loadLimits();
    if (on) await setOn(false);
    final dir = await _folder();
    if (dir != null) {
      try {
        final f = relayLimitsFile(dir);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    } else {
      _write(limitsKey, '');
    }
    _limits = null;
    _write(_quickKey, '');
    notifyListeners();
  }

  @override
  Future<List<DriveChoice>> drives() async {
    final given = _drives;
    if (given != null) return given();
    final dir = await _folder();
    final own = dir?.path ?? Directory.systemTemp.path;
    final here = await DriveSpace.of(own);
    // Android keeps it in the app's files: no other drive is offered there.
    final others = PlatformInfo.isAndroid ? const <DriveSpace>[] : await DriveSpace.all();
    HostVolume volume(DriveSpace d) => (mount: d.mount, total: d.total, free: d.free);
    final choices = hostingDrives(own: own, here: here == null ? null : volume(here), others: others.map(volume).toList(), separator: PlatformInfo.pathSeparator);
    return [for (final d in choices) DriveChoice(mount: d.mount, path: d.path, total: d.total, free: d.free, own: d.own)];
  }

  // What happened lately ([activity]): kept with the app's choices, the newest first.
  String? _activityText;
  List<RelayActivity>? _activity;
  String get _savedActivity => _activityText ??= _read(activityKey);
  @override
  List<RelayActivity> get activity => _activity ??= RelayActivity.readAll(_savedActivity);

  void _log(RelayEvent e, [String? circle]) {
    final saved = hostingAppendActivity(_savedActivity, (at: DateTime.now().millisecondsSinceEpoch, event: e.name, circle: circle));
    _activityText = saved;
    _activity = null;
    _write(activityKey, saved);
  }

  @override
  Set<String> get circlesChosen => hostingKnown(_read(circlesKey)).toSet();

  @override
  void chooseCircle(String room, bool on, {required String name}) {
    final saved = hostingSelect(raw: _read(circlesKey), room: room, on: on);
    if (saved == null) return;
    _write(circlesKey, saved.value);
    _log(RelayEvent.values.byName(saved.event), name);
    notifyListeners();
  }

  @override
  HostCircleState circleState(String room) => HostCircleState.chosen;

  @override
  bool get remote => false;

  Map<String, Set<String>> _circleRooms = const {};

  @override
  void circleRooms(Map<String, Set<String>> byCircle) {
    _circleRooms = {for (final e in byCircle.entries) e.key: {...e.value}};
    _traffic?.circles(_circleRooms);
  }

  // Only on Wi-Fi or Ethernet (always, on a phone): with no address on a local network it pauses, and starts again
  // once it has one, while it is still switched on.
  Timer? _netWatch;

  void _watchNetwork() {
    _netWatch ??= Timer.periodic(addressesEvery, (_) => unawaited(_lookAtNetwork()));
  }

  Future<void> _lookAtNetwork() async {
    final l = _limits;
    HostingAction probe(bool? online) => _advance(HostSignal.network, online: online, enabled: on).action;
    if (probe(null) == HostingAction.stopWatching) {
      _netWatch?.cancel();
      _netWatch = null;
      return;
    }
    final found = await _addresses();
    if (_netWatch == null || _limits != l) return;
    final next = probe(found.isNotEmpty);
    if (next == HostingAction.pause) {
      await _stop();
    } else if (next == HostingAction.start) {
      await _start();
    }
  }

  HostCounters _counters = (capped: false, low: false, month: '');

  /// The relay's counts as they stand, for [stats]; what rooms keep given to the month's count, and what changed for
  /// the activity log (the month's cap reached, a new month, the drive nearly full or not).
  void _lookAtStats() {
    final hub = _hub, traffic = _traffic;
    if (hub == null) return;
    if (traffic == null) {
      _stats.value = RelayStats(connections: hub.connected);
      return;
    }
    final files = _files;
    final chunks = _fed?.circleStore;
    List<HostBytes> bytes(Map<String, int>? byRoom) => [for (final e in byRoom?.entries ?? const <MapEntry<String, int>>[]) (key: e.key, bytes: e.value)];
    final kept = hostingStoredBytes(
      rooms: bytes(hub.keptByRoom()), files: bytes(files?.usedBySpace()), copies: bytes(chunks?.byRoom),
      shared: _fed?.publicStore?.used ?? 0, uploaded: files?.used ?? 0, replicas: chunks?.used ?? 0,
    );
    traffic.roomsKeep({for (final e in kept.local) e.key: e.bytes}, byKey: {for (final e in kept.copies) e.key: e.bytes});
    // The drive's room as the dashboard shows it, while it can be seen.
    if (_stats.watched) unawaited(traffic.lookIfOld());
    final u = traffic.usage, l = traffic.limits, k = traffic.kinds, d = traffic.drive;
    final next = (capped: traffic.capped, low: traffic.diskLow, month: u.month);
    final readings = hostingReadings(before: _counters, after: next, rooms: [
      for (final e in u.byRoom.entries) (key: e.key, disk: e.value.disk, up: e.value.up, down: e.value.down),
    ]);
    for (final event in readings.events) {
      _log(RelayEvent.values.byName(event));
    }
    _counters = readings.counters;
    final (up, down) = traffic.rate;
    _stats.value = RelayStats(
      up: up,
      down: down,
      minute: traffic.series(TrafficSpan.minute),
      hour: traffic.series(TrafficSpan.hour),
      day: traffic.series(TrafficSpan.day),
      month: u.month,
      monthUp: u.up,
      monthDown: u.down,
      monthCap: l.month,
      resets: relay.HostUsage.nextReset(u.month, l.resetDay),
      messages: k[TrafficKind.messages] ?? 0,
      files: k[TrafficKind.files] ?? 0,
      hops: k[TrafficKind.hops] ?? 0,
      history: k[TrafficKind.history] ?? 0,
      given: l.disk,
      historyBytes: hub.keptBytes,
      filesBytes: kept.total,
      heldBytes: hub.heldNow,
      oldestKept: hub.oldestKept,
      diskByRoom: {for (final e in readings.disk) e.key: e.bytes},
      trafficByRoom: {for (final e in readings.traffic) e.key: e.bytes},
      hopsNow: traffic.hopsNow,
      hopsAll: traffic.hopsAll,
      driveFree: d?.free,
      driveTotal: d?.total,
      diskLow: traffic.diskLow,
      capped: traffic.capped,
      connections: hub.connected,
    );
  }

  /// Looks at the counts now, for a test (the screen looks every [lookEvery]).
  @visibleForTesting
  void lookAtStats() => _lookAtStats();
}

/// The counts the dashboard listens to, and whether it does so in a window that can be seen.
class _Stats extends ValueNotifier<RelayStats> {
  _Stats() : super(RelayStats.none);
  bool get watched => hasListeners && !hostAwayIn(SchedulerBinding.instance.lifecycleState ?? AppLifecycleState.resumed);
}

/// The other side still holds the relay's lock after [RelayHost.handoverWait]: said as the problem.
class _StillThere implements Exception {
  const _StillThere(this.side);
  final RelaySide side;
  @override
  String toString() => '${side.words} still runs it. Quit the relay there, or try again in a moment.';
}

/// Federation dials out, so its socket never goes through the hub's inbound
/// WebSocket budget. Pace both directions in order and bound queued writes.
class _MeteredVia implements ChunkSocket {
  _MeteredVia(this.socket, this.traffic);
  final HubSocket socket;
  final Traffic traffic;
  final _queue = Queue<(Object, int)>();
  int _waiting = 0;
  Timer? _timer;
  bool _closed = false;

  @override
  void allowChunks(int textLimit) {
    final inner = socket;
    if (inner is ChunkSocket) inner.allowChunks(textLimit);
  }

  static int _bytes(Object? data) => data is String ? utf8.encode(data).length : data is List<int> ? data.length : 0;

  @override
  bool get isOpen => !_closed && socket.isOpen;

  @override
  Stream<Object?> get incoming => socket.incoming.asyncMap((frame) async {
    await traffic.into(_bytes(frame));
    return frame;
  });

  @override
  void add(Object data) {
    if (!isOpen) return;
    final size = _bytes(data);
    final next = hostingViaWrite(_waiting, size);
    if (next.waiting == null) {
      close(next.code, next.reason).ignore();
      return;
    }
    _waiting = next.waiting!;
    _queue.add((data, size));
    if (_timer == null) _send();
  }

  void _send() {
    while (_queue.isNotEmpty && isOpen) {
      final (data, size) = _queue.first;
      final delay = traffic.outWait(size);
      if (delay > Duration.zero) {
        _timer = Timer(delay, () {
          _timer = null;
          if (!isOpen) return;
          _write(data, size);
          _send();
        });
        return;
      }
      _write(data, size);
    }
  }

  void _write(Object data, int size) {
    _queue.removeFirst();
    _waiting -= size;
    try {
      socket.add(data);
    } catch (_) {
      close().ignore();
    }
  }

  @override
  Future<void> close([int? code, String? reason]) {
    _closed = true;
    _timer?.cancel();
    _queue.clear();
    return socket.close(code, reason);
  }
}

/// A hub connection over the direct network, as the hub holds it ([HubSocket]): each message one frame of the stream
/// ([DirectFrames]), what waits to go out counted against the hub's budget as a WebSocket's is (services/relay/lib/ws_door.dart),
/// so a device that reads nothing can't make the app hold more than its share.
class _DirectSocket implements HubSocket {
  _DirectSocket(this._stream, WireBudget budget, {required this.onGone}) {
    _hold = budget.open(() => scheduleMicrotask(() => unawaited(close(1008, 'too much'))));
    _sub = _stream.frames.listen((frame) {
      final kind = DirectFrames.kind(frame, hello: _first);
      if (kind == HostFrame.tooBig) {
        unawaited(close(1009, 'too big'));
        return;
      }
      _first = false;
      final m = DirectFrames.decode(frame, asKind: kind);
      if (m == null) {
        unawaited(close(1003, 'not a hub\'s'));
        return;
      }
      if (!_in.isClosed) _in.add(m);
    }, onDone: _end, onError: (Object _) => _end(), cancelOnError: true);
  }

  final P2pStream _stream;
  final void Function(_DirectSocket) onGone;
  late final WireHold _hold;
  late final StreamSubscription<Uint8List> _sub;
  final _in = StreamController<Object?>();
  final Queue<Uint8List> _out = Queue();
  bool _first = true, _closed = false, _sending = false;

  @override
  Stream<Object?> get incoming => _in.stream;

  @override
  bool get isOpen => !_closed;

  @override
  void add(Object data) {
    if (_closed) return;
    final frame = DirectFrames.outbound(data);
    if (frame == null) return;
    if (!_hold.queued(frame.length)) return;
    _out.add(frame);
    unawaited(_send());
  }

  /// One frame at a time, each once the one before it has been taken.
  Future<void> _send() async {
    if (_sending) return;
    _sending = true;
    while (_out.isNotEmpty && !_closed) {
      final frame = _out.removeFirst();
      try {
        await _stream.add(frame);
      } catch (_) {
        unawaited(close());
        break;
      }
      _hold.sent(frame.length);
    }
    _sending = false;
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (_closed) return;
    _closed = true;
    _out.clear();
    _hold.close();
    try {
      await _stream.close();
    } catch (_) {}
    _end();
  }

  void _end() {
    _closed = true;
    _hold.close();
    if (!_in.isClosed) unawaited(_in.close());
    unawaited(_sub.cancel());
    onGone(this);
  }
}

/// This app's connection to its own relay, in memory: [link] is the app's end (what a HubDial hands a HubCarrier),
/// [socket] the hub's (what Hub.attach takes). What one end says the other hears a moment later, in order, as a copy of
/// its own; closed by either end it is closed for both.
class _MemoryPair {
  _MemoryPair({required this.onCut});
  final void Function(_MemoryPair) onCut;
  final _toApp = StreamController<Object>();
  final _toHub = StreamController<Object?>();
  bool _open = true;

  late final HubLink link = _AppEnd(this);
  late final HubSocket socket = _HubEnd(this);

  void cut() {
    if (!_open) return;
    _open = false;
    unawaited(_toApp.close());
    unawaited(_toHub.close());
    onCut(this);
  }

  static Object _copy(Object said) => said is String ? said : Uint8List.fromList(said as List<int>);
}

class _AppEnd implements HubLink {
  _AppEnd(this._pair);
  final _MemoryPair _pair;

  @override
  Stream<Object> get said => _pair._toApp.stream;

  @override
  void say(Object message) {
    if (_pair._open) _pair._toHub.add(_MemoryPair._copy(message));
  }

  @override
  Future<void> close() async => _pair.cut();
}

class _HubEnd implements HubSocket {
  _HubEnd(this._pair);
  final _MemoryPair _pair;

  @override
  Stream<Object?> get incoming => _pair._toHub.stream;

  @override
  void add(Object data) {
    if (_pair._open) _pair._toApp.add(_MemoryPair._copy(data));
  }

  @override
  bool get isOpen => _pair._open;

  @override
  Future<void> close([int? code, String? reason]) async => _pair.cut();
}
