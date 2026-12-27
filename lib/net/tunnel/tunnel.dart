/// Hiding this device's network address from the relay too. "Mask my IP address" (lib/ui/network/ip_mask.dart) keeps it from
/// friends; the relay still saw it, as any server a device talks to does. This goes one step on, two ways, the
/// person's choice:
///
/// - **Through another relay** ([TunnelWay.hop]): the app's connections to its relay go through a second relay, the
///   hop (services/relay/lib/hop.dart, hop_bridge.dart here), TLS to the relay inside. The hop sees this device's address and
///   that it reached the relay, never what it says; the relay sees the hop's address. Worth something only where the
///   hop is kept by someone other than the relay's keeper. Only connections to relays go through it (the relay in use,
///   and the others the hop says it goes to); anything else goes as it would.
/// - **Through Tor** ([TunnelWay.tor]): every connection the app itself makes, to its relay and to anyone else, goes
///   through Tor (Arti in the Rust core: tor_core.dart), each service on circuits of its own; to a relay with an onion
///   address, there, so it never leaves Tor. Slower to start, and the core has to be in the build (Android, the Mac,
///   Windows and Linux; not an iPhone or a browser).
///
/// **One way out.** Every HttpClient the app makes, the WebSocket to its hub among them, gets its connections from
/// [Tunnel.connect] ([TunnelHttpOverrides], installed on main's first line, before anything can make a client: so even
/// the one dart:io's WebSocket makes for itself once, at its first dial, has it): through the tunnel where it carries
/// the host, as dart:io would otherwise. Which, is asked again for each connection, so a way chosen later holds for a
/// client made before. With the tunnel on but not ready (Tor still finding its way in, a hop that doesn't
/// answer), a host it carries is not reached at all: nothing goes straight in its place.
///
/// **The VPN** (lib/vpn, Matt, 2026-12-08: "Yes, app-only"): while it is up, every connection that neither way above
/// carries goes through its proxy instead ([useVpn]): WireGuard in the core, out at the node chosen. It carries the app's
/// own connections and nothing else of the device's; Direct is off while it is up too. Its own asks (a lease, another
/// node) go straight ([connect]'s `vpn: false`), and so do the app's updates ([directClient]).
///
/// **What it doesn't carry.** Calls: their sound and picture go to the relay's call server (TURN) as before, so it sees
/// this device's address for a call it carries; WebRTC makes its own sockets and Tor can't carry live sound well.
/// Direct, which links straight to friends' devices, is off while either way is on ([Net.directChosen]), and calls go
/// through the relay alone. What other networks' chats do (Telegram, Signal, WhatsApp, Matrix) is theirs, and what the
/// system does for the app (push notifications) the system's.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as rust;
import 'package:uplink_core/uplink_core.dart' show TunnelWay;
import '../../app_core.dart';
import '../../app_state.dart';
import '../net.dart' show Net;
import 'give_up.dart';
import 'hop_bridge.dart';
import 'socks.dart';
import 'tor_core.dart';

/// How the app's connections leave this device.
export 'package:uplink_core/uplink_core.dart' show TunnelWay;

/// HttpClient as dart:io makes it, every connection through [Tunnel.connect].
class TunnelHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) => Tunnel.instance.connect(uri, context: context);
    return client;
  }
}

/// HttpClient as dart:io makes it, straight out (never through the tunnel), whose cancelled dials still close
/// their sockets ([givingUpCloses]).
class _Plain extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      final secure = uri.scheme == 'https' || uri.scheme == 'wss';
      final host = uri.host, port = Tunnel.portOf(uri);
      return givingUpCloses(() => secure ? SecureSocket.startConnect(host, port, context: context) : Socket.startConnect(host, port));
    };
    return client;
  }
}

/// An HttpClient that goes straight out, never through the tunnel: for the app's own updates alone. What it shows
/// the box is that this address fetched an update; nothing it brings is believed
/// on the box's word, the files being held to the signed description (lib/desktop/updates.dart).
HttpClient directClient() => HttpOverrides.runWithHttpOverrides(() => HttpClient(), _Plain());

class Tunnel extends ChangeNotifier {
  Tunnel._();
  static final Tunnel instance = Tunnel._();

  /// The choices it is kept as: the way (`hop`, `tor`, nothing for off), the hop's address, and the relays' onion
  /// addresses as their hellos said them (a JSON object, host to onion).
  static const wayName = 'net_tunnel', hopName = 'net_hop', onionsName = 'net_onions';

  /// Two hops, where the way is a hop (`net_hops`, `2` or nothing): see [HopBridge.twoHops].
  static const hopsName = 'net_hops';

  /// The host of the relay in use: what a hop always carries. The relay chosen (`net_hub`, as lib/net/net.dart reads
  /// it), or Uplink's; a test gives its own.
  static String Function()? relayHostForTest;
  String relayHost() {
    final given = relayHostForTest;
    if (given != null) return given();
    final own = _app?.choice('net_hub', '').trim() ?? '';
    return Uri.tryParse(own.isEmpty ? Net.homeHub : own)?.host.toLowerCase() ?? '';
  }

  /// Told when the way changes, after it has: the routes dial their relay again, and Direct follows (net.dart).
  static Future<void> Function()? onChanged;

  /// Makes Tor's proxy: the core's, where this build has one ([TorCore.open]). A test gives its own.
  static Future<({int port, TorCore? core})> Function()? torStarter;

  AppState? _app;
  AppState? get app => _app;
  rust.Core? _core;
  rust.CorePart? _part;

  /// Done once the way chosen has been read and started ([useForApp]): a connection asked for before then waits for
  /// it (ten seconds at most), so nothing a tunnel would carry goes straight in the moments before.
  final Completer<void> _read = Completer<void>();

  TunnelWay _way = TunnelWay.off;
  String _hop = '';
  bool _twoHops = false;
  int? _port;
  HopBridge? _bridge;
  TorCore? _tor;
  Timer? _watch;
  Set<String> _hopTo = {};
  final Map<String, String> _onions = {};

  /// Why the way chosen isn't working, in words to show; null where it is, or is off.
  String? problem;

  /// What is wrong now, where anything is: [problem], or what the hop last said when a connection through it failed.
  String? get trouble => problem ?? (_way == TunnelWay.hop ? _bridge?.problem : null);

  /// How the app's connections leave this device now.
  TunnelWay get way => _way;

  /// Whether this device's address is hidden from the relay: a way is chosen. (Ready or not: nothing it carries goes
  /// any other way.)
  bool get on => _way != TunnelWay.off;

  int? _vpnPort;
  String? _vpnUser;

  /// Whether the VPN is up and the app's connections go through it ([useVpn]).
  bool get vpnOn => _vpnPort != null;

  /// Sends every connection no way above carries through the VPN's proxy on loopback at [port], as [user]; null, straight
  /// again. Then the relay is dialled again, so the connection to it moves at once ([onChanged]).
  void useVpn(int? port, String? user) {
    if (port == _vpnPort && user == _vpnUser) return;
    _vpnPort = port;
    _vpnUser = port == null ? null : user;
    _core?.waysOpen(_way, vpnOn).ignore();
    notifyListeners();
    unawaited(onChanged?.call());
  }

  /// The hop's address, as chosen.
  String get hop => _hop;

  /// Whether a hop goes on through a second relay, one shared with everyone on Uplink ([HopBridge.twoHops]).
  bool get twoHops => _twoHops;

  /// Chooses two hops or one: kept, and the next connection through the hop goes so.
  void setTwoHops(bool on) {
    if (on == _twoHops) return;
    _twoHops = on;
    _bridge?.twoHops = on;
    unawaited(_core?.waysTwoHops(on));
    notifyListeners();
    unawaited(onChanged?.call());
  }

  /// Whether this build has Tor in it.
  bool get torOffered => torStarter != null || _openTor() != null;

  // Exercise both build variants even on a host with a compiled core.
  @visibleForTesting
  static TorCore? Function()? torLoaderForTest;
  static TorCore? _openTor() => (torLoaderForTest ?? TorCore.open)();

  /// Where Tor stands, and how far it has found its way in (out of 100).
  TorState get torState => _tor?.state ?? (_way == TunnelWay.tor && _port != null ? TorState.ready : TorState.off);
  int get torProgress => _tor?.progress ?? (torState == TorState.ready ? 100 : 0);

  /// Whether connections it carries can go now.
  bool get ready => switch (_way) {
    TunnelWay.off => false,
    TunnelWay.hop => _port != null && problem == null,
    TunnelWay.tor => _port != null && torState == TorState.ready,
  };

  /// Reads the way chosen, and starts it ([wayName]). Installs [TunnelHttpOverrides] where dart:io is, once: from here
  /// on every connection the app makes asks [connect].
  Future<void> useForApp(AppState app, {bool install = true}) async {
    _app = app;
    if (install && !kIsWeb) HttpOverrides.global = TunnelHttpOverrides();
    if (_part case final part?) _core?.remove(part);
    final kept = {
      for (final name in [wayName, hopName, hopsName, onionsName]) name: app.choice(name, ''),
    };
    final read = rust.tunnelChoices(way: kept[wayName]!, hop: kept[hopName]!, hops: kept[hopsName]!, onions: kept[onionsName]!);
    _hop = read.hop;
    _twoHops = read.twoHops;
    _onions
      ..clear()
      ..addAll({for (final name in read.onions) name.host: name.address});
    _way = read.way;
    _core = AppCore.of(app).running;
    _core!.add(_part = rust.CorePart(kept: kept, keep: app.keep, begin: (core) => core.waysOpen(_way, vpnOn).ignore()));
    if (_way != TunnelWay.off) await _start(_way);
    if (!_read.isCompleted) _read.complete();
  }

  String _words(rust.TunnelNo why) => switch (why) {
    rust.TunnelNo.address => "Type a relay's address, like relay.example.com.",
    rust.TunnelNo.sameRelay => "That's the relay you already use. A hop has to be another one.",
    rust.TunnelNo.noHop => "That relay doesn't carry hops.",
    rust.TunnelNo.noRoute => "That relay doesn't carry hops to yours.",
    rust.TunnelNo.noTor => "Tor isn't in this build of Uplink.",
  };

  Future<String?> choose(TunnelWay way, {String? hop}) async {
    final relay = relayHost();
    final choice = way == TunnelWay.hop ? rust.tunnelHop(hop ?? _hop, relay) : null;
    if (choice?.no case final why?) return _words(why);
    final to = choice == null ? null : await _askHop(choice.address);
    final problem = rust.tunnelCheck(way: way, tor: way == TunnelWay.tor && torOffered, relay: relay, destinations: to?.toList());
    if (problem != null) return _words(problem);
    if (choice != null) {
      _hop = choice.address;
      _hopTo = to!;
    }
    await _stop();
    _way = TunnelWay.off;
    final trouble = way == TunnelWay.off ? null : await _start(way);
    await _core?.waysChoose(_way, _hop);
    notifyListeners();
    await onChanged?.call();
    return trouble;
  }

  Future<String?> _start(TunnelWay way) async {
    _way = way;
    problem = null;
    try {
      if (way == TunnelWay.hop) {
        final at = hopAddress(_hop);
        if (at == null) throw StateError('no hop chosen');
        final bridge = _bridge = await HopBridge.open(at, dial: directDial, plain: _plainHop(at));
        bridge
          ..onProblem = notifyListeners
          ..twoHops = _twoHops;
        _port = bridge.port;
        // Where else it goes, asked again each start; the relay in use is carried whatever it answers.
        unawaited(
          _askHop(at).then((to) {
            if (to != null) _hopTo = to;
          }),
        );
      } else {
        final starter = torStarter;
        if (starter != null) {
          final made = await starter();
          _tor = made.core;
          _port = made.port;
        } else {
          final core = _openTor();
          if (core == null) throw StateError('Tor isn\'t in this build of Uplink.');
          _tor = core;
          _port = await core.start();
        }
        _watchTor();
      }
    } catch (e) {
      problem = e is StateError ? e.message : '$e';
    }
    notifyListeners();
    return problem;
  }

  Future<void> _stop() async {
    _watch?.cancel();
    _watch = null;
    final bridge = _bridge, tor = _tor;
    _bridge = null;
    _tor = null;
    _port = null;
    await bridge?.close();
    tor?.stop();
  }

  /// Says how Tor is coming along while it finds its way in, then once it is in (or has failed).
  void _watchTor() {
    _watch?.cancel();
    var last = (torState, torProgress);
    _watch = Timer.periodic(const Duration(milliseconds: 500), (t) {
      final now = (torState, torProgress);
      if (now != last) {
        last = now;
        if (now.$1 == TorState.failed) {
          final said = _tor?.problem ?? '';
          problem = said.isEmpty ? 'Tor couldn\'t find its way into the network.' : said;
        }
        notifyListeners();
      }
      if (now.$1 == TorState.ready || now.$1 == TorState.failed) t.cancel();
    });
  }

  /// Whether a connection to [host] goes through the tunnel: never one on this device or its own network; through
  /// Tor, anything else; through a hop, the relay in use and the relays the hop goes to.
  rust.DialPlan _plan(String host, {String scheme = 'https', int port = 0, bool vpn = true, Duration? direct}) {
    final lower = host.toLowerCase();
    return rust.tunnelDial(
      exits: (way: _way, relay: relayHost(), hop: _hop, known: _hopTo.contains(lower), onion: _onions[lower], open: _port != null, vpn: vpn && _vpnPort != null),
      host: host,
      scheme: scheme,
      port: port,
      direct: (direct ?? dialDirect).inMilliseconds,
    );
  }

  bool carries(String host) => switch (_plan(host).way) {
    rust.WayOut.direct || rust.WayOut.vpn => false,
    _ => true,
  };

  Duration dialWithin(String host, {Duration? direct}) => Duration(milliseconds: _plan(host, direct: direct).within);

  @visibleForTesting
  static Duration dialDirect = const Duration(seconds: 10);

  static int portOf(Uri uri) => rust.tunnelPort(uri.scheme, uri.port);

  Future<ConnectionTask<Socket>> connect(Uri uri, {SecurityContext? context, bool vpn = true}) async {
    final host = uri.host;
    if (!_read.isCompleted && !isLocal(host)) await _read.future.timeout(const Duration(seconds: 10), onTimeout: () {});
    final plan = _plan(host, scheme: uri.scheme, port: uri.port, vpn: vpn);
    switch (plan.way) {
      case rust.WayOut.direct:
        return givingUpCloses(() => plan.secure ? SecureSocket.startConnect(host, plan.port, context: context) : Socket.startConnect(host, plan.port));
      case rust.WayOut.hopClosed:
        throw const SocketException("the hop isn't open", osError: OSError('tunnel not ready'));
      case rust.WayOut.torClosed:
        throw const SocketException("Tor isn't running", osError: OSError('tunnel not ready'));
      case rust.WayOut.tlsOnly:
        throw const SocketException('a hop carries only TLS to a relay');
      case rust.WayOut.hop:
      case rust.WayOut.tor:
      case rust.WayOut.vpn:
        final throughVpn = plan.way == rust.WayOut.vpn;
        final proxy = throughVpn ? _vpnPort! : _port!;
        return givingUpCloses(
          () async => ConnectionTask.fromSocket(
            socksConnect(
              proxy,
              plan.host,
              plan.port,
              secure: plan.secure,
              tlsHost: host,
              isolation: throughVpn ? _vpnUser : plan.isolation,
              context: context,
              timeout: Duration(milliseconds: plan.proxyWithin),
            ),
            () {},
          ),
        );
    }
  }

  void learnOnion(String host, Object? onion) {
    final name = onion is String ? rust.tunnelLearn(host, onion) : null;
    if (name == null || _onions[name.host] == name.address) return;
    _onions[name.host] = name.address;
    unawaited(_core?.waysOnion(name.host, name.address));
  }

  String? onionOf(String host) => _onions[host.toLowerCase()];

  static String? hopAddress(String typed) {
    final hop = rust.tunnelHop(typed, '');
    return hop.no == null ? hop.address : null;
  }

  static bool isLocal(String host) => rust.tunnelLocal(host);
  static bool _plainHop(String at) => rust.tunnelHop(at, '').plain;

  Future<Set<String>?> _askHop(String at) async {
    final client = directClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse('${_plainHop(at) ? 'http' : 'https'}://$at/hop')).timeout(const Duration(seconds: 10));
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      return rust.tunnelDestinations(await utf8.decodeStream(res).timeout(const Duration(seconds: 10)))?.toSet();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// A WebSocket to the hop itself, straight: never through the tunnel it is part of.
  static Future<WebSocket> directDial(Uri hop) async {
    final client = directClient()..connectionTimeout = const Duration(seconds: 15);
    var ok = false;
    try {
      final ws = await WebSocket.connect(hop.toString(), customClient: client, compression: CompressionOptions.compressionOff);
      ok = true;
      return ws;
    } finally {
      client.close(force: !ok);
    }
  }

  /// Back to nothing chosen (a test).
  @visibleForTesting
  Future<void> resetForTest() async {
    await _stop();
    _way = TunnelWay.off;
    _vpnPort = null;
    _vpnUser = null;
    _hop = '';
    _hopTo = {};
    _onions.clear();
    problem = null;
    if (_part case final part?) _core?.remove(part);
    _part = null;
    _core = null;
    _app = null;
  }
}
