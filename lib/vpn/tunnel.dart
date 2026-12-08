/// The device's own WireGuard tunnel, as the app's Dart sees it (Matt, 2026-12-08: a VPN in the app, its exits the
/// official relays for now). Each platform brings it up in its own way: Android's `VpnService` with WireGuard's
/// GoBackend, the Mac's and iPhone's Packet Tunnel extension with WireGuardKit. They all speak one channel:
///
/// - MethodChannel `ghost/vpn`: `prepare` → bool (the system's "allow a VPN" asked, where it needs asking), `up`
///   `{config, name}` (a wg-quick config, [wgQuickConfig]), `down`, `state` → `off`|`connecting`|`on`|`error`, `stats`
///   → `{rx, tx}` bytes.
/// - EventChannel `ghost/vpn/state`: each state as it changes.
///
/// Windows, Linux and a browser have none yet: [VpnTunnel.offeredHere] says so, and Settings says "coming soon".
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../platform_info.dart';

/// Where the tunnel stands, as the platform says it.
enum VpnTunnelState {
  off,
  connecting,
  on,
  error;

  static VpnTunnelState of(Object? said) => switch (said) {
        'on' => on,
        'connecting' => connecting,
        'error' => error,
        _ => off,
      };
}

/// The device's tunnel: the platform's ([ChannelVpnTunnel]), or a test's ([FakeVpnTunnel]).
abstract class VpnTunnel {
  /// Whether this kind of device has a tunnel in Uplink yet: Android, iPhone and Mac.
  static bool get offeredHere => !PlatformInfo.isWeb && (PlatformInfo.isAndroid || PlatformInfo.isIOS || PlatformInfo.isMacOS);

  /// Asks the system for leave to run a VPN where it must be asked: false where the person said no.
  Future<bool> prepare();

  /// Brings the tunnel up with [config] (wg-quick's words) under [name], or changes the one up to it.
  Future<void> up(String config, {required String name});

  Future<void> down();

  Future<VpnTunnelState> state();

  /// Bytes received and sent through the tunnel since it came up; null where the platform can't say.
  Future<({int rx, int tx})?> stats();

  /// Each state as the platform says it.
  Stream<VpnTunnelState> get states;
}

/// The platform's tunnel over `ghost/vpn`.
class ChannelVpnTunnel implements VpnTunnel {
  ChannelVpnTunnel({MethodChannel? channel, EventChannel? events})
      : _channel = channel ?? const MethodChannel('ghost/vpn'),
        _events = events ?? const EventChannel('ghost/vpn/state');

  final MethodChannel _channel;
  final EventChannel _events;
  Stream<VpnTunnelState>? _states;

  @override
  Future<bool> prepare() async => await _channel.invokeMethod<bool>('prepare') ?? false;

  @override
  Future<void> up(String config, {required String name}) => _channel.invokeMethod<void>('up', {'config': config, 'name': name});

  @override
  Future<void> down() => _channel.invokeMethod<void>('down');

  @override
  Future<VpnTunnelState> state() async => VpnTunnelState.of(await _channel.invokeMethod<String>('state'));

  @override
  Future<({int rx, int tx})?> stats() async {
    final m = await _channel.invokeMethod<Map<Object?, Object?>>('stats');
    final rx = m?['rx'], tx = m?['tx'];
    return rx is int && tx is int ? (rx: rx, tx: tx) : null;
  }

  @override
  Stream<VpnTunnelState> get states => _states ??= _events.receiveBroadcastStream().map(VpnTunnelState.of).asBroadcastStream();
}

/// A tunnel that only says what it was told, for the tests: [allow] answers [prepare], [failUp] makes [up] throw, and
/// [say] stands for the platform saying a state of its own (a network lost).
class FakeVpnTunnel implements VpnTunnel {
  FakeVpnTunnel({this.allow = true});

  bool allow;
  Object? failUp;

  /// Thrown by [prepare] where set (a platform's error, such as a build with no tunnel).
  Object? failPrepare;
  VpnTunnelState current = VpnTunnelState.off;
  ({int rx, int tx}) counted = (rx: 0, tx: 0);

  /// Each config brought up, in order, and how many times it was brought down.
  final List<({String config, String name})> ups = [];
  int downs = 0, prepares = 0;

  final _states = StreamController<VpnTunnelState>.broadcast(sync: true);

  void say(VpnTunnelState s) {
    current = s;
    _states.add(s);
  }

  @override
  Future<bool> prepare() async {
    prepares++;
    if (failPrepare != null) throw failPrepare!;
    return allow;
  }

  @override
  Future<void> up(String config, {required String name}) async {
    if (failUp != null) throw failUp!;
    ups.add((config: config, name: name));
    say(VpnTunnelState.on);
  }

  @override
  Future<void> down() async {
    downs++;
    say(VpnTunnelState.off);
  }

  @override
  Future<VpnTunnelState> state() async => current;

  @override
  Future<({int rx, int tx})?> stats() async => counted;

  @override
  Stream<VpnTunnelState> get states => _states.stream;
}

/// A wg-quick config for one peer: this device's [privateKey] at [address], everything ([allowed]) through the node
/// whose key is [server] at [endpoint], its [dns] asked for names.
String wgQuickConfig({required String privateKey, required String address, required String dns, required String server, required String endpoint, String allowed = '0.0.0.0/0, ::/0'}) => [
      '[Interface]',
      'PrivateKey = $privateKey',
      'Address = $address',
      if (dns.isNotEmpty) 'DNS = $dns',
      '',
      '[Peer]',
      'PublicKey = $server',
      'AllowedIPs = $allowed',
      'Endpoint = $endpoint',
      'PersistentKeepalive = 25',
      '',
    ].join('\n');
