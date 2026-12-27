import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as rust;
import '../../app_core.dart';

import 'package:uplink_crypto/stores.dart' show FsStore;
import '../hub_carrier.dart' show NetSigner;

import '../switchboard.dart';
import 'card.dart';
import 'node.dart';
import 'p2p_carrier.dart';

/// What a relay hosted on this device and the Routes page can see.
abstract class P2p extends ChangeNotifier {
  static const kind = 'p2p',
      keyName = 'p2p_node',
      idName = 'p2p_id',
      cardName = 'p2p_card',
      cardsName = 'p2p_cards',
      checkedName = 'p2p_checked',
      toldName = 'p2p_told',
      helpersName = 'p2p_helpers',
      whereName = 'p2p_where',
      helpersOnlyName = 'p2p_helpers_only';
  static final keptNames = List<String>.unmodifiable(rust.directRules().kept);
  static final secretNames = List<String>.unmodifiable(rust.directRules().secret);
  P2pNode get node;
  String? get nodeId;
  bool get on;
  List<String> get helpers;
  bool get helpersOnly;
  int get ownDevices;
  int get friendsDevices;
  DirectPaths get carrier;
  Future<void> setHelpersOnly(bool only);
  Future<void> up();
  void busy(bool yes);
  static Future<void> forget(FsStore secrets, FsStore plain) async {
    for (final (store, names) in [(secrets, secretNames), (plain, keptNames)]) {
      for (final name in names) {
        // Avoid creating entries on a device that never ran Direct. An unreadable
        // key can still exist, so a read error must not suppress the erase.
        try {
          if ((await store.read(name) ?? '').isEmpty) continue;
        } catch (_) {}
        await store.write(name, '');
      }
    }
  }
}

abstract interface class DirectPaths {
  List<({String account, String nodeId, P2pPathKind kind})> get links;
}

class DirectNode extends P2p {
  DirectNode({required this.node, required this.signer, required this.device, required FsStore secrets, required FsStore plain, this.computer = false})
    : _secrets = secrets,
      _plain = plain {
    carrier = P2pCarrier(this);
    _opened = node.opened.listen((s) {
      if (s.channel != P2pChannel.packets) return;
      if (_host == null || _gone) {
        s.close().ignore();
        return;
      }
      final line = register(s);
      _core.directOpened(generation: generation, line: line, node: s.nodeId).ignore();
    }, onError: (Object _) {});
    _paths = node.paths.listen((_) {
      if (!_gone) notifyListeners();
    }, onError: (Object _) {});
    node.whereabouts.addListener(whereChanged);
    node.state.addListener(_changed);
  }

  @override
  final P2pNode node;
  final NetSigner signer;
  final String device;
  final bool computer;
  final FsStore _secrets, _plain;
  @override
  late final P2pCarrier carrier;
  AppCore? _host;
  rust.Core get core => _core;
  rust.Core get _core => _host!.running;
  rust.CorePart? _part;
  rust.DirectNow? _now;
  bool _gone = false, _wanted = false, _away = false, _invisible = false;
  String get me => signer.id;
  bool get loaded => _now?.loaded ?? false;
  @override
  bool get on => _now?.on ?? false;
  bool get inUse => !_away;
  bool get failed => _now?.failed ?? false;
  @override
  String? get nodeId => loaded ? _now!.node : null;
  String? get problem => node.problem;
  @override
  List<String> get helpers => _now?.helpers ?? const [];
  @override
  bool get helpersOnly => _now?.helpersOnly ?? false;
  @override
  int get friendsDevices => _now?.friendDevices ?? 0;
  @override
  int get ownDevices => _now?.ownDevices ?? 0;
  int get dropped => _now?.dropped ?? 0;
  List<rust.DirectLink> get links => _now?.links ?? const [];
  bool mayLink(String account) => _now?.allowed.contains(account) ?? false;
  bool reaches(String account) => _now?.reachable.contains(account) ?? false;
  final _kept = <String, String>{};
  @visibleForTesting
  DeviceCard? get card {
    final raw = _kept[P2p.cardName];
    return raw == null || raw.isEmpty ? null : DeviceCard.fromJson(jsonDecode(raw), now: DateTime.now().millisecondsSinceEpoch, known: true);
  }

  @visibleForTesting
  Map<String, String> get keptForTest => Map.unmodifiable(_kept);

  late final StreamSubscription<P2pStream> _opened;
  late final StreamSubscription<P2pPath> _paths;
  StreamSubscription<rust.DirectNow>? _status;
  int generation = 0;
  static int _serial = 0;
  final streams = <int, P2pStream>{};
  final _listening = <int, StreamSubscription<Uint8List>>{};
  int register(P2pStream stream) {
    if (_serial >= 0xffffffff) _serial = 0;
    streams[++_serial] = stream;
    return _serial;
  }

  void listenTo(int line) {
    final stream = streams[line];
    if (stream == null || _listening.containsKey(line)) return;
    void gone() {
      if (!streams.containsKey(line)) return;
      closeLine(line);
      if (!_gone) _core.directClosed(line).ignore();
    }

    _listening[line] = stream.frames.listen(
      (frame) {
        if (!_gone && streams.containsKey(line)) _core.directFrame(line, frame).ignore();
      },
      onError: (Object _) => gone(),
      onDone: gone,
      cancelOnError: true,
    );
  }

  void closeLine(int line) {
    _listening.remove(line)?.cancel().ignore();
    streams.remove(line)?.close().ignore();
  }

  Future<void>? _stopped;
  void stopNode() {
    for (final line in streams.keys.toList()) {
      closeLine(line);
    }
    _stopped = node.stop().catchError((Object _) {});
  }

  void whereChanged() {
    if (!_gone && _host != null) _core.directHere(generation, node.whereabouts.value?.wire ?? 'null').ignore();
  }

  void _changed() {
    if (!_gone && _host != null && node.state.value == P2pState.down) _core.directDown(generation).ignore();
  }

  void attach(Switchboard board) {
    final host = _host = board.core;
    host.localNode = this;
    _status = _core.directNow().listen((v) {
      if (_gone) return;
      final was = _now;
      _now = v;
      carrier.restate();
      if (was == null ||
          was.loaded != v.loaded ||
          was.on != v.on ||
          was.up != v.up ||
          was.failed != v.failed ||
          was.node != v.node ||
          was.helpersOnly != v.helpersOnly ||
          was.friendDevices != v.friendDevices ||
          was.ownDevices != v.ownDevices ||
          !listEquals(was.helpers, v.helpers) ||
          !listEquals(was.links, v.links)) {
        notifyListeners();
      }
    });
  }

  Future<bool>? _reading;
  Future<bool> tryLoad() => _reading ??= _read().whenComplete(() {
    _reading = null;
  });
  Future<bool> _read() async {
    if (_gone || _host == null) return false;
    if (loaded) return true;
    try {
      final key = await _secrets.read(P2p.keyName) ?? '';
      final places = await _secrets.read(P2p.whereName) ?? '';
      for (final k in [...P2p.keptNames, P2p.helpersOnlyName]) {
        _kept[k] = await _plain.read(k) ?? '';
      }
      if (_gone) return false;
      if (_part case final old?) _core.remove(old);
      var first = true;
      _core.add(
        _part = rust.CorePart(
          kept: _kept,
          keep: (name, value) {
            _kept[name] = value;
            if (!_gone) _plain.write(name, value).ignore();
          },
          begin: (c) {
            if (!first) {
              _now = null;
              scheduleMicrotask(() => tryLoad().ignore());
              return;
            }
            first = false;
            c.directBegin((
              device: device,
              publicKey: Uint8List.fromList(signer.publicKey),
              secret: key,
              places: places,
              computer: computer,
              wanted: _wanted,
              invisible: _invisible,
              away: _away,
            )).ignore();
          },
        ),
      );
      await _core.settled;
      return loaded;
    } catch (_) {
      return false;
    }
  }

  Future<void> refresh() async {
    if (!_gone && _host != null) await _core.directRefresh();
  }

  void setMode(String mode) {
    _invisible = mode == 'invisible';
    _apply();
  }

  void setAway(bool value) {
    _away = value;
    _apply();
  }

  void setOn(bool value) {
    _wanted = value;
    _apply();
  }

  void _apply() {
    if (!_gone && _host != null) _core.directSet(wanted: _wanted, invisible: _invisible, away: _away).ignore();
  }

  void setHelpers(List<String> helpers) {
    if (!_gone && _host != null) _core.directHelpers(helpers).ignore();
  }

  void networkChanged() => _core.directChanged().ignore();
  @override
  Future<void> setHelpersOnly(bool only) => _core.directHelpersOnly(only);
  @override
  void busy(bool yes) {
    if (!_gone && _host != null) _core.directBusy(yes).ignore();
  }

  @override
  Future<void> up() async {
    if (!loaded) await tryLoad();
    if (!on) throw P2pError('Direct is off');
    await _core.directNeeded();
    if (_now?.up == true) return;
    final started = await _core
        .directNow()
        .firstWhere((it) => rust.directSettled(up: it.up, failed: it.failed, on: it.on))
        .timeout(Duration(milliseconds: rust.directRules().waitMs));
    if (!started.up) throw P2pError(node.problem ?? 'Direct could not start');
  }

  Future<void> wipe() async {
    await shutdown();
    await P2p.forget(_secrets, _plain);
  }

  Future<void> shutdown() async {
    if (_gone) return;
    _gone = true;
    _now = null;
    carrier.finish();
    node.whereabouts.removeListener(whereChanged);
    node.state.removeListener(_changed);
    await _opened.cancel();
    await _paths.cancel();
    await _status?.cancel();
    if (_host case final host?) {
      if (identical(host.localNode, this)) {
        await host.running.directEnd();
        host.localNode = null;
      }
      if (_part case final p?) host.running.remove(p);
    }
    await _stopped;
    for (final line in streams.keys.toList()) {
      closeLine(line);
    }
  }
}
