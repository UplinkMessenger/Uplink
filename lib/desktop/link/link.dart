import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../analytics/analytics.dart';
import '../../app_core.dart';
import 'crypto.dart';
import 'relay_socket.dart';
import 'session.dart';

/// Somewhere the phone may be listening on the local network.
@immutable
class Peer {
  const Peer(this.host, this.port);
  final String host;
  final int port;

  /// `192.168.1.20:47811`, or `[fe80::1]:47811`.
  static Peer? parse(String text) {
    final parsed = core.pairPeer(text);
    return parsed == null ? null : Peer(parsed.host, parsed.port);
  }

  @override
  bool operator ==(Object other) => other is Peer && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => core.pairPeerText(host, port);
}

/// What finds phones announcing themselves on the local network: Bonjour on a Mac (lib/desktop/platform.dart).
abstract class PeerFinder {
  List<Peer> get current;

  /// Told each time what is found changes.
  set onChange(void Function()? listener);
  void start();
  void stop();
}

/// The phone this Mac is paired with, as the Mac keeps it.
class PairedPhone {
  PairedPhone({required this.id, required this.name, required this.key, required this.mode, required this.relay, required this.since, this.host, this.port, this.link});
  /// The pairing's id, made from its key ([DeskCrypto.id]): what the Mac says first so the phone knows which key.
  final String id;
  String name;

  /// The pairing's key: what its id, relay channel, code and this Mac's cache key are made from. Kept in the Keychain
  /// (lib/desktop/store.dart). Connections are made under it until the two first change [link].
  final Uint8List key;

  /// The key connections are made under now (D7): made anew at each connection with a phone that can, and kept by
  /// both, so a copy of the pairing taken before stops opening anything. Null until the first; kept beside [key].
  Uint8List? link;

  /// both, local, relay.
  String mode;

  /// The relay's address as it was at pairing; empty where the pairing has none.
  final String relay;
  final DateTime since;

  /// Where the phone was reached on the local network last, tried first the next time.
  String? host;
  int? port;
}

/// Where the pairing is kept between runs.
abstract class LinkStore {
  Future<PairedPhone?> load();
  Future<void> save(PairedPhone phone);
  Future<void> clear();
}

/// A pairing while it is being made: the QR code is on the screen, then the six digits, then it is done.
class PairingAttempt {
  PairingAttempt({required this.offer}) : started = DateTime.now();
  /// What the QR code says. The private key stays in the core.
  final DeskOffer offer;
  final DateTime started;

  /// showing (the QR code, waiting for the phone), code (both show six digits), done, failed.
  String phase = 'showing';

  /// The six digits, once the phone has connected.
  String? code;
  String phoneName = '';

  /// How the two will connect from then on: what the Mac offered until the phone says otherwise.
  late String mode = offer.mode;

  /// "They match" was said here, and on the phone.
  bool mine = false;
  bool theirs = false;
  String? error;

  core.PairPrompt get _prompt => (phase: phase, mine: mine, theirs: theirs);

  void _show(core.PairPrompt next) {
    phase = next.phase;
    mine = next.mine;
    theirs = next.theirs;
  }

  bool _advance(core.PairGesture action) {
    final next = core.pairPrompt(phase: phase, mine: mine, theirs: theirs, action: action);
    if (next == null) return false;
    _show(next);
    return true;
  }

  /// The code has been on the screen longer than a pairing may take.
  bool get expired => core.pairExpired(DateTime.now().difference(started).inMicroseconds, PhoneLink.pairingLife.inMicroseconds);
}

/// The Mac's link to the phone (docs/app/desktop.md): pairing with it, staying connected to it, asking it things.
///
/// **Which way.** With the pairing set to both, the local network is tried first: the places the phone may be
/// listening (where it was last, what Bonjour finds, an address given by hand), one after another. Only when none
/// answers is a connection made through the relay, which is held ready meanwhile. While connected through the relay
/// the local network is tried again now and then, and taken when it answers. Local only never dials the relay;
/// relay only never looks on the network.
///
/// It is the same over either: a [LinkSession], sealed under the pairing's key.
class PhoneLink extends ChangeNotifier {
  PhoneLink({required this.store, required this.name, this.app = '', this.finder, List<Peer> given = const []}) : given = List.of(given);

  final LinkStore store;
  AppCore? _ownCore;
  core.Core? _running;
  core.Core get running => _running ??= (_ownCore = AppCore()).running;

  /// The desktop starts listening only after it has its application state.
  void attach(AppCore app) {
    _running ??= app.running;
  }

  /// This Mac's name, as the phone shows it.
  final String name;

  /// Said to the phone as each connection opens, beside the name.
  final String app;
  final PeerFinder? finder;

  /// Addresses given by hand: tried first, before what is remembered and what Bonjour finds.
  List<Peer> given;

  /// How long a pairing code stays good while it waits for the phone.
  static Duration pairingLife = Duration(milliseconds: pairTimers.offer);

  /// How often the phone is looked for while there is no connection, and how often the local network is tried
  /// again while the relay carries the connection. Shorter under test.
  static Duration lookEvery = Duration(milliseconds: pairTimers.look);
  static Duration upgradeEvery = Duration(milliseconds: pairTimers.upgrade);

  /// How often a live connection is asked whether the phone is still there.
  static Duration pingEvery = Duration(milliseconds: pairTimers.ping);

  /// How long one address on the local network is given to answer, and how long the phone has to say hello back.
  static Duration connectTimeout = Duration(milliseconds: pairTimers.connect);
  static Duration helloTimeout = Duration(milliseconds: pairTimers.hello);

  /// The phone paired with, and the pairing being made; either may be null.
  PairedPhone? phone;
  PairingAttempt? attempt;

  /// How the phone is connected now: local, relay, or null when it is not.
  String? get via => shownVia ?? (_session?.live == true ? _session!.transport.via : null);

  /// For pictures of the screens (test/desktop/desk_screens_test.dart), which have no phone to be connected to.
  @visibleForTesting
  String? shownVia;

  /// Connected to the paired phone, and not in the middle of pairing.
  bool get online => _client.online;

  /// The phone answered that it does not have this pairing: it was unpaired there while the Mac was away.
  bool refused = false;

  /// What the phone says happened: `changed` with a conversation.
  final events = StreamController<({String name, Map<String, dynamic> args})>.broadcast();

  /// Fires each time a connection to the paired phone comes up.
  final connected = StreamController<void>.broadcast();

  LinkSession? _session;

  /// Where on the local network the connection now open was made; null through the relay.
  Peer? _sessionPeer;

  /// The connection to the relay, held ready whether or not a session runs over it ([_holdRelay]).
  RelaySocket? _relay;
  Timer? _looker;
  Timer? _pinger;

  /// One look at a time: a look asked for during another runs straight after it.
  bool _looking = false;
  bool _lookAgain = false;
  bool _started = false;
  bool _disposed = false;

  /// The pairing currently being unpaired or forgotten; while set for [phone], background looks do not open new
  /// connections or tear down the existing relay socket before `store.clear()` finishes.
  PairedPhone? _unpairing;
  Future<void>? _unpairOp;
  bool get _isUnpairing => _unpairing != null && identical(phone, _unpairing);

  /// The mode was changed here while the phone was away, and it has not been told yet.
  bool _modeDirty = false;
  core.PairBackoff? _backoff;

  /// Serializes pairing persistence (`store.save` / `store.clear`) and tracks the pairing generation so stale saves
  /// from an earlier pairing can never overwrite a clear or a newer pairing.
  Future<void> _storeOp = Future.value();
  int _pairingGen = 0;
  int _offerGen = 0;

  /// The most recent persistence error from saving or clearing the pairing, if any.
  Object? lastStoreError;

  Future<void> _savePairing(PairedPhone p, int gen, [core.PairStoreReason reason = core.PairStoreReason.metadata]) =>
      _writeStore(gen, p, reason).then<void>((_) {});

  Future<bool> _writeStore(int gen, PairedPhone target, core.PairStoreReason reason) {
    final next = _storeOp.then((_) async {
      final plan = core.pairPersist(reason: reason, current: gen == _pairingGen, samePhone: identical(phone, target));
      try {
        switch (plan.action) {
          case core.PairStoreAction.skip:
            return false;
          case core.PairStoreAction.clear:
            await store.clear();
          case core.PairStoreAction.save:
            await store.save(target);
        }
      } catch (e) {
        if (gen == _pairingGen) {
          lastStoreError = e;
          _changed();
        }
        if (plan.propagate) rethrow;
        return false;
      }
      if (gen == _pairingGen) lastStoreError = null;
      return true;
    });
    _storeOp = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  /// Reads the pairing kept and starts looking for the phone, on a timer and whenever Bonjour finds something.
  Future<void> start() async {
    _started = true;
    phone = await store.load();
    finder?.onChange = look;
    finder?.start();
    _looker = Timer.periodic(lookEvery, (_) => look());
    if (pingEvery != Duration(milliseconds: pairTimers.ping)) _pinger = Timer.periodic(pingEvery, (_) => _ping());
    notifyListeners();
    look();
  }

  @override
  void dispose() {
    _disposed = true;
    _looker?.cancel();
    _pinger?.cancel();
    finder?.onChange = null;
    finder?.stop();
    final session = _session;
    final relay = _relay;
    _session = null;
    _relay = null;
    session?.close();
    relay?.close();
    if (attempt case final a?) unawaited(_running?.pairDiscardOffer(a.offer.text));
    unawaited(_ownCore?.end());
    events.close();
    connected.close();
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // --- what is being connected to ---------------------------------------------------------------------------------------

  /// While a pairing is being made, what is connected to is the attempt's offer (its mode, relay and temporary
  /// channel); otherwise the paired phone's.
  core.PairClient get _client => core.pairClient(
    phase: attempt?.phase, live: _session?.live == true, phone: phone != null, unpairing: _isUnpairing, shown: shownVia != null,
  );
  bool get _pairing => _client.pairing;

  core.PairAdmission _admission(int gen, bool pairing, PairedPhone? target, {String? refusal}) => core.pairAdmission(
    pending: (
      disposed: _disposed, unpairing: _isUnpairing, current: gen == _pairingGen,
      startedPairing: pairing, pairing: _pairing, samePhone: identical(phone, target),
    ),
    refusal: refusal, refused: refused,
  );

  bool _current(int gen, PairedPhone target) => !_disposed && !_isUnpairing && gen == _pairingGen && identical(phone, target);

  ({Uint8List? key, core.PairRoute route}) get _target {
    final offer = _pairing ? attempt!.offer : null;
    return (
      key: offer?.secret ?? phone?.key,
      route: (
        how: offer?.mode ?? phone?.mode ?? 'both',
        relay: offer?.relay ?? phone?.relay ?? '', refused: offer == null && refused,
        live: _session?.live == true ? _session!.transport.via : '',
        held: _relay?.url, closed: _relay?.closed == true, joined: _relay?.joined == true, peer: _relay?.peer == true,
      ),
    );
  }

  core.PairLook _plan() {
    final remembered = phone?.host != null && phone?.port != null ? Peer(phone!.host!, phone!.port!) : null;
    final target = _target;
    return core.pairLook(
      previous: _backoff, now: DateTime.now().microsecondsSinceEpoch,
      interval: lookEvery.inMicroseconds, upgrade: upgradeEvery.inMicroseconds,
      key: target.key, route: target.route,
      hosts: (
        given: given.map((p) => p.toString()).toList(), remembered: remembered?.toString(),
        found: [for (final p in finder?.current ?? const <Peer>[]) p.toString()],
      ),
    );
  }

  Future<void> look() async {
    if (_disposed) return;
    if (_looking) {
      _lookAgain = true;
      return;
    }
    _looking = true;
    try {
      final a = attempt;
      if (a != null && a.expired && a._advance(core.PairGesture.expired)) {
        a.error = 'The code ran out. Show a new one.';
        _changed();
      }
      if (!_client.look) return;
      final plan = _plan();
      _backoff = plan.next;
      _holdRelay(plan);
      if (plan.local.isNotEmpty && await _tryLocal(plan.local)) return;
      if (_disposed || _isUnpairing) return;
      switch (plan.fallback) {
        case core.PairFallback.skip:
          return;
        case core.PairFallback.recheck:
          // The pairing or mode may have changed while the TCP socket opened.
          final target = _target;
          if (!core.pairLinkFallback(target.key, target.route)) return;
        case core.PairFallback.open:
          break;
      }
      if (_relay case final relay?) await _tryRelay(relay);
    } finally {
      _looking = false;
      if (_lookAgain) {
        _lookAgain = false;
        scheduleMicrotask(look);
      }
    }
  }

  /// Keeps the connection to the relay as it should be: open while the pairing may use it, closed when it may not.
  void _holdRelay(core.PairLook plan) {
    if (plan.close) {
      final had = _relay;
      _relay = null;
      had?.close();
    }
    final token = plan.token;
    if (token == null) return;
    late final RelaySocket socket;
    socket = RelaySocket(url: plan.url!, token: token, temp: _pairing, onChange: () {
      if (_disposed || !identical(_relay, socket)) return;
      if (socket.joined) _backoff = core.pairBackoff(_backoff, true);
      look();
    });
    _relay = socket;
    socket.connect();
  }

  /// Opens a session over [transport]: as a pairing (the offer's secret and a fresh key pair) while one is being
  /// made, else under the paired phone's key. Throws where the other end is not that phone.
  Future<LinkSession> _open(FrameTransport transport, {Duration? localWait}) async {
    final session = LinkSession(transport, running, _paired);
    final a = attempt;
    if (_pairing) {
      await session.open(offer: a!.offer.text, mode: a.mode, name: name, app: app, timeout: helloTimeout);
    } else {
      final p = phone!;
      final gen = _pairingGen;
      await session.open(
        mode: p.mode,
        pairKey: p.key,
        link: p.link,
        // The next connection's key, kept before the phone is told it was.
        onNext: (next) async {
          if (!_current(gen, p)) throw const LinkDown();
          final before = p.link;
          p.link = next;
          try {
            await _savePairing(p, gen, core.PairStoreReason.key);
            if (!_current(gen, p)) throw const LinkDown();
          } catch (_) {
            if (identical(p.link, next)) p.link = before;
            rethrow;
          }
        },
        name: name,
        app: app,
        timeout: localWait ?? helloTimeout,
      );
    }
    return session;
  }

  /// Tries each place the phone may be listening, in turn; true once a session is open with one.
  Future<bool> _tryLocal(List<core.PairPeer> candidates) async {
    final started = Stopwatch()..start();
    for (final peer in candidates) {
      final client = _client;
      final budget = core.pairTimeout(
        pairing: client.pairing, live: _session?.live == true, joined: _relay?.joined == true, peer: _relay?.peer == true,
        elapsed: started.elapsedMicroseconds, connect: connectTimeout.inMicroseconds, hello: helloTimeout.inMicroseconds,
      );
      if (budget == null || _disposed || !client.dial) return false;
      final gen = _pairingGen;
      final wasPairing = client.pairing;
      final expectedPhone = phone;
      try {
        final transport = await TcpTransport.connect(peer.host, peer.port, timeout: Duration(microseconds: budget.connect));
        if (!_admission(gen, wasPairing, expectedPhone).connected) {
          await transport.close();
          return false;
        }
        final session = await _open(transport, localWait: Duration(microseconds: budget.hello));
        if (!_admission(gen, wasPairing, expectedPhone).adopt) {
          await session.close();
          return false;
        }
        _adopt(session, Peer(peer.host, peer.port));
        return true;
      } catch (_) {
        // Nothing there, or a phone that is not this one's (another copy of the app on the network): the next.
      }
    }
    return false;
  }

  /// Opens a session through the relay, once this side has joined the channel and the phone is on it too.
  Future<void> _tryRelay(RelaySocket relay) async {
    final gen = _pairingGen;
    final wasPairing = _pairing;
    final expectedPhone = phone;
    try {
      final session = await _open(relay.transport());
      if (!_admission(gen, wasPairing, expectedPhone).adopt) {
        await session.close();
        return;
      }
      _adopt(session, null);
    } on LinkRefused catch (e) {
      // Only the phone holds the channel's token with this Mac: it is the phone saying the pairing is gone.
      if (_admission(gen, wasPairing, expectedPhone, refusal: e.why).refused) {
        refused = true;
        _changed();
      }
    } catch (_) {}
  }

  /// Makes [session] the connection in use, in place of any before it (which is told goodbye). In a pairing it
  /// brings the six digits; with a paired phone it brings the phone's name and mode, and where it was reached.
  void _adopt(LinkSession session, Peer? peer) {
    final old = _session;
    _session = session;
    _sessionPeer = peer;
    if (old != null && !old.closed) {
      unawaited(old.event('bye').whenComplete(old.close));
    }
    refused = false;
    session.events.listen((e) => _onEvent(session, e.name, e.args));
    session.done.then((_) => _ended(session));
    _applyLink(core.pairLinkReady(ready: session.readyJson, prompt: attempt?._prompt, dirty: _modeDirty), session, peer: peer);
  }

  /// The connection in use closed. A session already replaced is ignored.
  void _ended(LinkSession session) {
    if (!identical(_session, session)) return;
    _session = null;
    _applyLink(core.pairLinkLost(attempt?._prompt), session);
  }

  Future<void> _ping() async {
    final session = _session;
    if (!_client.ping || session == null) return;
    try {
      await session.request('ping', null, Duration(milliseconds: pairTimers.hello));
    } catch (_) {
      // Silence: the connection is taken to be gone, and the phone is looked for again.
      if (identical(_session, session)) session.close();
    }
  }

  /// What the phone says without being asked. During a pairing's six digits: its mode, its "They match", its cancel.
  /// Otherwise: unpaired and a change of mode are dealt with here, and anything else goes out on [events].
  void _onEvent(LinkSession session, String name, Map<String, dynamic> args) {
    if (!identical(_session, session)) return;
    final mode = args['mode'];
    final update = core.pairLinkNotice(
      prompt: attempt?._prompt, event: name, how: mode is String ? mode : null, phone: phone != null, unpairing: _isUnpairing,
    );
    _applyLink(update, session, event: name, args: args);
  }

  /// The session that produced an effect can be replaced by a listener.
  /// Capture the handles here and recheck their generation after any timer.
  void _applyLink(core.PairLinkUpdate update, LinkSession? session, {Peer? peer, String? event, Map<String, dynamic>? args}) {
    final target = phone;
    final wizard = attempt;
    if (update.prompt case final next?) wizard!._show(next);
    for (final effect in update.effects) {
      switch (effect) {
        case core.PairLinkOp.digits:
          final a = wizard!;
          a.code = session!.code;
          a.phoneName = update.name!;
          if (update.mode case final mode?) a.mode = mode;
        case core.PairLinkOp.remember:
          final p = target!;
          if (update.name case final name?) p.name = name;
          if (peer != null) {
            p.host = peer.host;
            p.port = peer.port;
          }
          if (update.mode case final mode?) p.mode = mode;
        case core.PairLinkOp.announce:
          unawaited(session!.event('mode', {'mode': update.mode ?? target!.mode}));
        case core.PairLinkOp.clean:
          _modeDirty = false;
        case core.PairLinkOp.deferMode:
          _modeDirty = true;
        case core.PairLinkOp.persist:
          unawaited(_savePairing(target!, _pairingGen));
        case core.PairLinkOp.connected:
          connected.add(null);
        case core.PairLinkOp.notify:
          _changed();
        case core.PairLinkOp.offer:
          wizard!.mode = update.mode!;
        case core.PairLinkOp.cancelled:
          wizard!.error = 'Pairing was cancelled on the phone.';
        case core.PairLinkOp.close:
          unawaited(session!.close());
        case core.PairLinkOp.forget:
          unawaited(_remove(target!, peer: true));
        case core.PairLinkOp.forward:
          if (!events.isClosed) events.add((name: event!, args: args!));
        case core.PairLinkOp.look:
          unawaited(look());
        case core.PairLinkOp.clearCode:
          wizard!.code = null;
        case core.PairLinkOp.retry:
          if (!_disposed) Timer(Duration(milliseconds: pairTimers.retry), look);
        case core.PairLinkOp.committed:
          refused = false;
          _modeDirty = false;
          _unpairing = null;
        case core.PairLinkOp.track:
          Analytics.instance.capture(UsageEvent.devicePaired, {'mode': target!.mode, 'via': session!.transport.via});
        case core.PairLinkOp.switchChannel:
          final gen = _pairingGen;
          final previous = session!;
          _session = null;
          Timer(Duration(milliseconds: pairTimers.switchOver), () async {
            await previous.close();
            if (!_disposed && gen == _pairingGen) look();
          });
      }
    }
  }

  /// Asks the paired phone for [method]. Throws [LinkDown] when it is not connected, [PhoneError] with its words
  /// when it would not.
  Future<dynamic> request(String method, [Map<String, dynamic>? args, Duration? timeout]) {
    final session = _session;
    if (!_client.request || session == null) return Future.error(const LinkDown());
    return session.request(method, args, timeout);
  }

  // --- pairing ----------------------------------------------------------------------------------------------------------

  /// Starts a pairing: what the QR code shows is in what it returns. The phone is then looked for, by [mode].
  Future<PairingAttempt?> beginPairing({required String mode, required String relay}) async {
    if (_disposed) return null;
    final generation = ++_offerGen;
    _session?.close();
    final device = running;
    final shown = await device.pairDesktopOffer(name: name, how: mode, relay: relay);
    if (shown == null) throw const FormatException('Invalid pairing mode');
    final offer = DeskOffer(key: shown.key, secret: shown.secret, name: shown.name, mode: shown.mode, relay: shown.relay);
    if (_disposed || generation != _offerGen) {
      if (!_disposed || _ownCore == null) await device.pairDiscardOffer(offer.text);
      return null;
    }
    final a = PairingAttempt(offer: offer);
    attempt = a;
    _backoff = core.pairBackoff(_backoff, false);
    _changed();
    look();
    return a;
  }

  /// "They match", here.
  void confirmPairing() {
    final a = attempt;
    if (a == null || !a._advance(core.PairGesture.confirm)) return;
    _session?.event('confirmed');
    _changed();
  }

  /// Gives the pairing up from here: the phone is told where it is already showing the digits.
  Future<void> cancelPairing() {
    _offerGen++;
    final a = attempt;
    if (a == null) return Future.value();
    return _release(core.pairCancelOrder(a.phase), _session);
  }

  /// The wizard has shown how the pairing ended.
  void pairingShown() {
    if (_client.finished) {
      // A successful pairing is still finishing its durable write. The
      // core retires that offer as part of acknowledging the save.
      if (attempt case final a? when a.phase == 'failed') unawaited(_running?.pairDiscardOffer(a.offer.text));
      attempt = null;
      _changed();
    }
  }

  /// The core requests this write only once the two confirmations agree.
  Future<bool> _paired(LinkSession session, Uint8List key, core.PairState state) async {
    final a = attempt;
    if (a == null || !_client.comparing || !identical(session, _session) || _disposed) return false;
    final p = PairedPhone(id: state.id, name: a.phoneName, key: key, mode: state.mode, relay: a.offer.relay, since: AppCore.clock(), host: _sessionPeer?.host, port: _sessionPeer?.port);
    final savedAt = ++_pairingGen;
    phone = p;
    try {
      await _savePairing(p, savedAt, core.PairStoreReason.pairing);
    } catch (error) {
      if (identical(phone, p)) phone = null;
      a._advance(core.PairGesture.failed);
      a.error = error.toString();
      _changed();
      return false;
    }
    if (_disposed || savedAt != _pairingGen || !identical(phone, p) || !identical(attempt, a)) return false;
    _applyLink(core.pairLinkPaired(prompt: a._prompt, via: session.transport.via, how: p.mode), session);
    return true;
  }

  // --- the pairing, once made ---------------------------------------------------------------------------------------------

  /// How the two connect: both, local, relay. The phone is told, now or when it is next reached.
  Future<void> setMode(String mode) async {
    final p = phone;
    if (p == null || _isUnpairing || !core.pairMode(how: mode, relay: p.relay).accepted) return;
    final gen = _pairingGen;
    p.mode = mode;
    await _savePairing(p, gen, core.PairStoreReason.mode);
    if (!_current(gen, p)) return;
    final session = _session;
    _applyLink(core.pairLinkMode(mode, session != null && session.live ? session.transport.via : null), session);
  }

  /// Unpairs from this side: the phone is told if it is reachable, the relay is told to forget the channel, and the
  /// key is deleted here.
  Future<void> unpair() {
    final p = phone;
    if (p == null) return Future.value();
    if (identical(_unpairing, p) && _unpairOp != null) return _unpairOp!;
    final op = _remove(p, peer: false);
    _unpairOp = op;
    return op.whenComplete(() {
      if (identical(_unpairOp, op)) _unpairOp = null;
    });
  }

  (LinkSession?, RelaySocket?) _detach() {
    final handles = (_session, _relay);
    _session = null;
    _sessionPeer = null;
    _relay = null;
    return handles;
  }

  Future<void> _remove(PairedPhone p, {required bool peer}) async {
    final gen = ++_pairingGen;
    _unpairing = p;
    final order = core.pairRemovalOrder(peer);
    if (order.closeFirst) {
      final (session, relay) = _detach();
      _changed();
      await Future.wait([
        if (session != null) session.close(),
        if (relay != null) relay.close(),
      ]);
    }
    var cleared = false;
    late final core.PairRemoval action;
    try {
      cleared = await _writeStore(gen, p, order.reason);
    } finally {
      if (identical(_unpairing, p)) _unpairing = null;
      action = core.pairRemoved(
        peer: peer, cleared: cleared,
        state: (disposed: _disposed, started: _started, current: gen == _pairingGen, samePhone: identical(phone, p)),
      );
      // A failed local delete can throw. Resume looking before it propagates.
      if (action == core.PairRemoval.look) look();
    }
    switch (action) {
      case core.PairRemoval.ignore:
      case core.PairRemoval.look:
        return;
      case core.PairRemoval.refuse:
        refused = true;
        _modeDirty = false;
        _changed();
      case core.PairRemoval.forget:
        _discardPairing();
      case core.PairRemoval.sayGoodbye:
        final (session, relay) = _detach();
        _discardPairing();
        await _release(order.goodbye, session, paired: p, relay: relay);
    }
  }

  void _discardPairing() {
    _pairingGen++;
    phone = null;
    refused = false;
    _modeDirty = false;
    _changed();
  }

  /// Await control messages in order. Whether a specific transport is
  /// still live must be rechecked after the preceding write.
  Future<void> _release(List<core.PairReleaseOp> steps, LinkSession? session, {PairedPhone? paired, RelaySocket? relay}) async {
    final closing = <Future<void>>[];
    final shown = attempt;
    for (final step in steps) {
      switch (step) {
        case core.PairReleaseOp.cancel:
          await session?.event('cancel');
        case core.PairReleaseOp.dropOffer:
          if (shown != null) await _running?.pairDiscardOffer(shown.offer.text);
          if (identical(attempt, shown)) attempt = null;
        case core.PairReleaseOp.close:
          await session?.close();
        case core.PairReleaseOp.notify:
          _changed();
        case core.PairReleaseOp.look:
          unawaited(look());
        case core.PairReleaseOp.tellPhone:
          if (session != null && session.live) await session.event('unpaired');
        case core.PairReleaseOp.releaseRelay:
          if (relay == null) break;
          final p = paired!;
          final forget = core.pairForgetChannel(key: p.key, how: p.mode, relay: p.relay, url: relay.url, temporary: relay.temp, closed: relay.closed);
          closing.add(forget ? relay.forgetAndClose(timeout: helloTimeout) : relay.close());
        case core.PairReleaseOp.drainSession:
          if (session != null) closing.add(_drain(session));
      }
    }
    if (closing.isNotEmpty) await Future.wait(closing);
  }

  Future<void> _drain(LinkSession session) async {
    if (session.live) await session.done.timeout(Duration(milliseconds: pairTimers.forget), onTimeout: () {});
    await session.close();
  }
}
