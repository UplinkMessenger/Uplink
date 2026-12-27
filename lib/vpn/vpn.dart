/// Uplink's VPN.
///
/// Three parts, joined only by signed words (services/relay/lib/vpn_lease.dart says how the server's halves fit):
///
/// - **The authority** (`$backendUrl/vpn`, services/relay/lib/vpn_authority.dart): lists the nodes, and for a connection checks
///   the wallet's signature and the account and gives a lease signed with its own key. Asked with this account's hub
///   key ([NetSigner]), as stardust is (lib/souls/souls_send.dart), under `ghost-vpn v1`.
/// - **A node** (`<node.api>/join`, services/relay/lib/vpn_node.dart): takes the lease and lets this device's WireGuard key in.
/// - **The tunnel** (lib/vpn/tunnel.dart): the platform's WireGuard, brought up with the node's answer.
///
/// Turning it on: the nodes (`GET /vpn/nodes`), a challenge (`POST /vpn/challenge`), the wallet's signature over the
/// words the authority will check ([vpnWalletWords]), the lease (`POST /vpn/lease`), the node (`POST /join`), the
/// tunnel. A lease is good for a day: while it is, a dropped tunnel (a network changed, the app started again) is
/// brought back with it. Turning it off ends the lease (`POST /vpn/end`). The wallet signs only the first time: once
/// the authority has it bound to the account, a new lease is asked with the account's key alone. While on, what is used is asked each minute (`POST /vpn/usage`).
///
/// **More data for Stardust**: `POST
/// /vpn/buy` `{gb, id}`, one of the authority's packs at its price a GB, under a name made here for each buying so one
/// asked again (its answer lost) is bought once. Bought data is spent after the free month and carries over.
///
/// **What is kept** (in the device's vault, [VpnVault]): the relay chosen, whether it was left on, and the lease held
/// with the WireGuard key made for it. A new lease has a new key. Never anything about where the tunnel went.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../l10n/words.dart';
import '../me/me.dart' show Me;
import 'package:uplink_core/uplink_core.dart' as rust;
import 'package:uplink_core/uplink_core.dart' show VpnPhase;
import '../app_core.dart';
import '../net/hub_carrier.dart' show NetSigner;
import '../net/net.dart' show Net;
import '../net/tunnel/tunnel.dart' show Tunnel;
import '../platform_info.dart';
import '../site.dart';
import '../sms.dart';
import '../stardust/stardust_v2.dart';
import '../wallet/wallet.dart';
import '../web/http.dart' show pageHttp;
import 'tunnel.dart';

export 'package:uplink_core/uplink_core.dart' show VpnPhase;

/// The name the tunnel goes by in the system's settings.
const vpnTunnelName = 'Uplink';

/// What a wallet signs for one connection: the authority's [nonce] and everything the lease will be for. The same
/// words as the authority's (services/relay/lib/vpn_lease.dart `vpnWalletWords`), letter for letter, or the signature fails.
String vpnWalletWords({required String wallet, required String node, required String device, required String hubId, required String nonce}) =>
    rust.vpnWalletWords(wallet: wallet, node: node, device: device, hubId: hubId, nonce: nonce);

String vpnAppWords(String path, int time, String bodySha) => utf8.decode(rust.vpnAppWords(path: path, time: time, sha: bodySha));

@immutable
class VpnNodeInfo {
  const VpnNodeInfo({required this.code, required this.city, required this.endpoint, required this.server, required this.api, this.full = false, this.lat, this.lon});
  final String code, city, endpoint, server, api;
  final bool full;
  final double? lat, lon;
}

@immutable
class VpnUsage {
  const VpnUsage._(this._view);
  final rust.VpnUsage _view;
  int get used => _view.used;
  int get free => _view.free;
  int get extra => _view.extra;
  int get limit => _view.limit;
  int get mbit => _view.mbit;
  DateTime get resetsAt => DateTime.fromMillisecondsSinceEpoch(_view.resetsAt, isUtc: true);
  String? get wallet => _view.wallet;
  int get usedFree => _view.usedFree;
  int get usedBought => _view.usedBought;
  int get left => _view.left;
  bool get spent => _view.spent;
}

class VpnError implements Exception {
  const VpnError(this.code, {this.message, this.reconnect = false});
  final String code;

  /// What was said with it where the app has no words of its own for [code] (a wallet's, a server's).
  final String? message;

  /// The wallet has to be connected again before it can sign.
  final bool reconnect;

  @override
  String toString() => '$code${message == null ? '' : ': $message'}';
}

/// [e] in words for the person, in the language drawn.
String vpnProblemWords(VpnError e) => switch (e.code) {
  'too_new' => 'The VPN opens to accounts a week old. Try again in a few days.'.t,
  'wallet_taken' => 'That wallet is already used for the VPN by another Uplink account.'.t,
  'wallet_other' => 'This account uses a different wallet for the VPN. Connect that one.'.t,
  'out_of_data' => 'You\'ve used this month\'s VPN data.'.t,
  'node_full' => 'That relay\'s VPN is full just now. Pick another.'.t,
  'no_node' => 'That relay has no VPN.'.t,
  'no_account' => 'Make an Uplink account with recovery words first, then turn on the VPN.'.t,
  'bad_wallet_signature' => 'The wallet\'s signature didn\'t check out. Try again.'.t,
  'challenge' => 'That took too long. Try again.'.t,
  'rate_limited' => 'Too many tries at once. Try again in a while.'.t,
  'bad_signature' => 'Uplink\'s signature didn\'t check out. Make sure your clock is right, then try again.'.t,
  'no_lease' => 'The VPN connection ended. Turn it on again to connect.'.t,
  'ended_elsewhere' => 'The VPN connected on another device with this wallet, so it was turned off here.'.t,
  'permission' => 'Allow Uplink to add a VPN to turn it on.'.t,
  'no_wallet' => 'Connect a wallet to turn on the VPN.'.t,
  'no_evm' => 'Connect a wallet with an account on Monad to turn on the VPN.'.t,
  'no_identity' => 'Sign in first, then turn on the VPN.'.t,
  'not_here' => 'The VPN isn\'t available yet. Try again later.'.t,
  'not_offered' => 'The VPN is coming soon on this device.'.t,
  'buy_no_wallet' => 'Connect the VPN once with your wallet, then buy more data.'.t,
  'pack' => 'Pick one of the sizes on offer.'.t,
  'not_enough' => 'You don\'t have enough stardust.'.t,
  'buy_cap' => 'That\'s more VPN data than a wallet can buy in 30 days.'.t,
  'billing_off' => 'More data can\'t be bought yet.'.t,
  'tunnel' => 'The tunnel couldn\'t be started on this device.'.t,
  'unreachable' => 'Couldn\'t reach the VPN. Check your connection and try again.'.t,
  _ => e.message ?? 'The VPN couldn\'t be turned on. Try again.'.t,
};

/// Whether [text] is a WireGuard key as `wg` writes one: base64 of 32 bytes.
bool isWireGuardKey(String text) => rust.vpnKey(text);

abstract interface class VpnVault {
  Future<String?> read();
  Future<void> write(String value);
}

class _DeviceVault implements VpnVault {
  static const name = 'vpn';
  @override
  Future<String?> read() => Sms.instance.secretRead(name);
  @override
  Future<void> write(String value) => Sms.instance.secretKeep(name, value);
}

/// One request: dart:io's HttpClient, the page's own fetch in a browser, or a test's.
typedef VpnTransport =
    Future<({int status, Map<String, String> headers, Uint8List body})> Function(String method, Uri url, Map<String, String> headers, List<int> body, {required int most});

/// Where the VPN stands for the person.
class Vpn extends ChangeNotifier {
  Vpn({
    Uri? authority,
    VpnTunnel? tunnel,
    Wallet? wallet,
    NetSigner? Function()? signer,
    VpnVault? vault,
    VpnTransport? transport,
    DateTime Function()? now,
    bool? offered,
    Duration? usageEvery,
    void Function(int stardust)? onStardust,
    void Function()? askStardust,
    StardustV2? stardust,
  }) : usageEvery = usageEvery ?? Duration(milliseconds: rust.vpnTimers().usageMs),
       _stardust = stardust,
       _onStardust = onStardust ?? Me.instance.soulsNow,
       _askStardust = askStardust ?? Me.instance.askSouls,
       authority = authority ?? Uri.parse(rust.vpnAuthority(backendUrl)),
       _tunnel = tunnel,
       _wallet = wallet,
       _signer = signer ?? (() => Net.instance.hub?.signer),
       _vault = vault ?? _DeviceVault(),
       _transport = transport ?? (PlatformInfo.isWeb ? pageHttp : _http),
       _now = now ?? DateTime.now,
       offered = offered ?? VpnTunnel.offeredHere;

  static Vpn instance = Vpn();

  /// The authority's `/vpn`.
  final Uri authority;
  final VpnTunnel? _tunnel;
  final Wallet? _wallet;
  final NetSigner? Function() _signer;
  final VpnVault _vault;
  final VpnTransport _transport;
  final DateTime Function() _now;
  final Duration usageEvery;

  /// Told the account's Stardust after a buying (Me's count).
  final void Function(int stardust) _onStardust;

  /// Stardust on chain, where it is the only ledger: data is bought by a Spend the built-in wallet signs.
  final StardustV2? _stardust;
  StardustV2 get stardust => _stardust ?? StardustV2.instance;

  /// Asks for the account's Stardust afresh, where a buying asked again didn't say it.
  final void Function() _askStardust;

  /// Whether this device has a tunnel in Uplink yet ([VpnTunnel.offeredHere]).
  final bool offered;

  VpnTunnel get tunnel => _tunnel ?? (_channel ??= VpnTunnel.forHere());
  VpnTunnel? _channel;
  Wallet get wallet => _wallet ?? Wallet.instance;

  AppCore? _host;
  bool _alone = false;
  rust.Core get _core => _host!.running;
  rust.CorePart? _part;
  String _kept = '';
  rust.VpnNow? _view;
  StreamSubscription<rust.VpnNow>? _watch;
  StreamSubscription<VpnTunnelState>? _heard;
  final _waiting = <int, Completer<bool>>{};
  int _number = 0;
  Future<void>? _loading;

  List<VpnNodeInfo> get nodes => [
    for (final n in _view?.nodes ?? const <rust.VpnNode>[])
      VpnNodeInfo(code: n.code, city: n.city, endpoint: n.endpoint, server: n.server, api: n.api, full: n.full, lat: n.lat, lon: n.lon),
  ];
  bool get nodesAsked => _view?.nodesAsked ?? false;
  String? get chosen => _view?.chosen;
  VpnNodeInfo? get node => switch (_view?.selected) {
    null => null,
    final index => nodes[index],
  };
  VpnUsage? get usage => switch (_view?.usage) {
    null => null,
    final u => VpnUsage._(u),
  };
  VpnPhase get phase => _view?.phase ?? VpnPhase.off;
  VpnError? get problem => _error(_view?.problem);
  bool get on => rust.vpnFollow(phase);
  bool get wanted => _view?.wanted ?? false;
  @visibleForTesting
  String? get held => _view?.lease;
  int get stardustPerGb => _view?.perGb ?? 0;
  List<int> get packs => _view?.sizes ?? const [];
  bool get buying => _view?.buying ?? false;
  VpnError? get buyProblem => _error(_view?.buyProblem);
  VpnError? _error(rust.VpnProblem? p) => p == null ? null : VpnError(p.code, message: p.message, reconnect: p.reconnect);

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      _kept = await _vault.read() ?? '';
    } catch (_) {}
    final app = identical(this, instance) ? Tunnel.instance.app : null;
    _alone = app == null;
    _host = app == null ? AppCore(now: _now) : AppCore.of(app);
    _host!._vpn = this;
    _core.add(
      _part = rust.CorePart(
        begin: (core) {
          for (final pending in _waiting.values) {
            pending.complete(false);
          }
          _waiting.clear();
          if (_alone) unawaited(core.signedIn(_signer()?.id ?? ''));
          unawaited(core.vpnBegin(authority: authority.toString(), offered: offered, kept: _kept, interval: usageEvery.inMilliseconds));
          if (_view != null) unawaited(_resume());
        },
      ),
    );
    _watch = _core.vpnNow().listen((view) {
      _view = view;
      if (rust.vpnFollow(view.phase)) {
        _heard ??= tunnel.states.listen((state) {
          unawaited(_core.vpnStateChanged(rust.VpnDeviceState.values.byName(state.name)));
        }, onError: (_) {});
      }
      notifyListeners();
    });
    await _core.settled;
  }

  Future<bool> _ask(Future<void> Function(int) send) async {
    await load();
    final n = ++_number, reply = _waiting[n] = Completer<bool>();
    try {
      await send(n);
      final result = await reply.future;
      await _core.settled;
      return result;
    } finally {
      _waiting.remove(n);
    }
  }

  Future<void> choose(String code) => _ask((n) => _core.vpnChoose(n, code));
  Future<void> loadNodes() => _ask((n) => _core.vpnNodes(n));
  Future<void> refreshUsage() => _ask((n) => _core.vpnUsage(n, false));
  Future<void> pollUsage() => _ask((n) => _core.vpnUsage(n, true));
  Future<void> turnOn() => _ask((n) => _core.vpnOn(n));
  Future<void> turnOff({VpnError? problem}) => _ask((n) => _core.vpnOff(n, problem == null ? null : (code: problem.code, message: problem.message, reconnect: problem.reconnect)));

  /// Supply the amount on the confirmation sheet so the core can check the offer.
  Future<bool> buy(int gb, {int? confirmedPrice}) {
    final price = confirmedPrice ?? rust.vpnPrice(_view?.packs ?? const [], gb);
    return _ask((n) => _core.vpnBuy(number: n, gb: gb, price: price, chain: stardust.on));
  }

  Future<void> resume() async {
    await load();
    await _resume();
  }

  Future<void> _resume() async {
    var up = false;
    try {
      if (rust.vpnResumeCheck(offered, wanted)) {
        final state = await tunnel.state();
        up = rust.vpnDeviceUp(rust.VpnDeviceState.values.byName(state.name));
      }
    } catch (_) {}
    await _ask((n) => _core.vpnResume(n, up));
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    final host = _host;
    if (host == null) return;
    if (host._vpn == this) host._vpn = null;
    if (_part case final part?) host.running.remove(part);
    for (final pending in _waiting.values) {
      pending.complete(false);
    }
    _waiting.clear();
    final watch = _watch, heard = _heard;
    _watch = null;
    _heard = null;
    _part = null;
    _loading = null;
    _view = null;
    await watch?.cancel();
    await heard?.cancel();
    if (_alone) await host.end();
  }

  @override
  void dispose() {
    unawaited(resetForTest());
    super.dispose();
  }

  static Future<({int status, Map<String, String> headers, Uint8List body})> _http(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    // Never through the VPN itself: what asks for a lease, or moves to another node, must reach them while the one in
    // use has stopped answering.
    final plan = rust.vpnTransportPlan(method);
    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: plan.connectMs)
      ..connectionFactory = (uri, _, _) => Tunnel.instance.connect(uri, vpn: plan.tunnel);
    try {
      final req = await client.openUrl(method, url);
      headers.forEach(req.headers.set);
      if (plan.body) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close();
      final read = BytesBuilder(copy: false);
      await for (final piece in res) {
        if (!rust.vpnAcceptChunk(read: read.length, piece: piece.length, most: most)) throw const FormatException('too long');
        read.add(piece);
      }
      return (status: res.statusCode, headers: const <String, String>{}, body: read.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}

/// Access to the platform, transport, vault and the wallet the person chose.
mixin VpnHost implements rust.Host {
  rust.Core get running;
  Vpn? _vpn;

  @override
  Future<String> vpnPrepare() async {
    try {
      return rust.vpnPrepared(await _vpn!.tunnel.prepare(), null);
    } on PlatformException catch (e) {
      return rust.vpnPrepared(null, e.code);
    } catch (_) {
      return rust.vpnPrepared(null, null);
    }
  }

  @override
  Future<bool> vpnUp(String config) async {
    await _vpn!.tunnel.up(config, name: vpnTunnelName);
    return true;
  }

  @override
  Future<bool> vpnDown() async {
    await _vpn!.tunnel.down();
    return true;
  }

  Future<void> _saving = Future.value();
  @override
  Future<bool> vpnSave(String value) async {
    final vpn = _vpn!;
    vpn._kept = value;
    final saved = _saving.then((_) => vpn._vault.write(value));
    _saving = saved.catchError((_) {});
    await saved;
    return true;
  }

  @override
  Future<Uint8List> vpnSign(Uint8List words) async => await _vpn?._signer()?.sign(words) ?? Uint8List(0);
  @override
  Future<rust.VpnResponse> vpnHttp({required String url, String? body, required int time, required Uint8List signature}) async {
    final vpn = _vpn!;
    final request = rust.vpnRequest(body: body, time: time, signature: signature, key: signature.isEmpty ? Uint8List(0) : vpn._signer()!.publicKey);
    final headers = {for (final header in request.headers) header.key: header.value};
    final result = await vpn._transport(request.method, Uri.parse(url), headers, request.body, most: request.most).timeout(Duration(milliseconds: request.waitMs));
    return (status: result.status, body: result.body);
  }

  @override
  Future<rust.VpnSigned> vpnWallet() async {
    final wallet = _vpn!.wallet;
    await wallet.load();
    return rust.vpnAccount(wallet.ready, [if (wallet.ready) for (final chain in wallet.chains) wallet.addressOn(chain)]);
  }

  @override
  void vpnWalletSign(int ticket, String words) async {
    final vpn = _vpn!;
    rust.VpnSigned reply;
    try {
      final signed = await vpn.wallet.signMessage(words);
      reply = (value: signed.signature, problem: null);
    } on WalletError catch (e) {
      reply = rust.vpnWalletFailure(e.message, e.reconnect);
    } catch (_) {
      reply = rust.vpnWalletFailure(null, false);
    }
    if (_vpn == vpn) await running.vpnSigned(ticket, reply);
  }

  @override
  void vpnStopWaiting() => _vpn?.wallet.stopWaiting();

  @override
  void vpnSpend({required int gb, required int price, required String id}) async {
    final vpn = _vpn!;
    rust.VpnProblem? problem;
    try {
      await vpn.stardust.buyVpn(gb, price, id);
    } on StardustSpendError catch (e) {
      problem = rust.vpnSpendFailure(e.code, e.message);
    } catch (_) {
      problem = rust.vpnSpendFailure(null, null);
    }
    if (_vpn == vpn) await running.vpnSpent(id, problem);
  }

  @override
  void vpnBalance(int? left) => left == null ? _vpn?._askStardust() : _vpn?._onStardust(left);
  @override
  void vpnDone(int number, bool ok) => _vpn?._waiting.remove(number)?.complete(ok);
}
