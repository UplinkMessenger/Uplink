import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as rust;
import '../../app_core.dart';

import 'package:uplink_crypto/stores.dart' show FsStore;
import '../hub_carrier.dart' show NetSigner;

import '../switchboard.dart';
import 'card.dart';
import 'node.dart';
import 'p2p_carrier.dart';

part 'file_links.dart';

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
        bool? empty;
        try {
          empty = (await store.read(name) ?? '').isEmpty;
        } catch (_) {}
        if (rust.directErase(empty)) await store.write(name, '');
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
      if (s.channel == P2pChannel.files || s.channel == P2pChannel.spaceFiles) {
        files._incoming(s);
        return;
      }
      switch (rust.directIncoming(s.channel, _attached)) {
        case rust.DirectIncoming.ignore:
          return;
        case rust.DirectIncoming.close:
          s.close().ignore();
        case rust.DirectIncoming.accept:
          _core.directOpened(generation: generation, line: register(s), node: s.nodeId).ignore();
      }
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
  late final files = DirectFileLinks._(this);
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
  bool _gone = false;
  bool get _attached => !_gone && _host != null;
  rust.DirectMode _mode = rust.directMode();
  String get me => signer.id;
  bool get loaded => _now?.loaded ?? false;
  @override
  bool get on => _now?.on ?? false;
  bool get inUse => !_mode.away;
  bool get failed => _now?.failed ?? false;
  @override
  String? get nodeId => _now?.visibleNode;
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
  DeviceCard? get card => DeviceCard.kept(_kept[P2p.cardName] ?? '', DateTime.now().millisecondsSinceEpoch);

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
    _serial = rust.directHandle(_serial);
    streams[_serial] = stream;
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
    files._reset();
    for (final line in streams.keys.toList()) {
      closeLine(line);
    }
    _stopped = node.stop().catchError((Object _) {});
  }

  void whereChanged() {
    if (_attached) _core.directHere(generation, node.whereabouts.value?.wire ?? 'null').ignore();
  }

  void _changed() {
    if (rust.directDownEvent(_attached, node.state.value.name)) _core.directDown(generation).ignore();
  }

  void attach(Switchboard board) {
    final host = _host = board.core;
    host.localNode = this;
    _status = _core.directNow().listen((v) {
      if (_gone) return;
      final was = _now;
      _now = v;
      files._changed();
      carrier.restate();
      if (rust.directRedraw(was, v)) notifyListeners();
    });
  }

  Future<bool>? _reading;
  Future<bool> tryLoad() => _reading ??= _read().whenComplete(() {
    _reading = null;
  });
  Future<bool> _read() async {
    switch (rust.directLoad(_attached, loaded)) {
      case rust.DirectLoad.stop:
        return false;
      case rust.DirectLoad.ready:
        return true;
      case rust.DirectLoad.read:
        break;
    }
    try {
      final key = await _secrets.read(P2p.keyName) ?? '';
      final places = await _secrets.read(P2p.whereName) ?? '';
      for (final k in rust.directRules().read) {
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
              wanted: _mode.wanted,
              invisible: _mode.invisible,
              away: _mode.away,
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
    if (_attached) await _core.directRefresh();
  }

  void setMode(String mode) => _apply(mode: mode);
  void setAway(bool value) => _apply(away: value);
  void setOn(bool value) => _apply(wanted: value);

  void _apply({String? mode, bool? away, bool? wanted}) {
    _mode = rust.directMode(previous: _mode, wanted: wanted, mode: mode, away: away);
    if (!_mode.wanted) files._finish();
    if (_mode.invisible) files._leaveRooms();
    if (_attached) _core.directSet(wanted: _mode.wanted, invisible: _mode.invisible, away: _mode.away).ignore();
  }

  void setHelpers(List<String> helpers) {
    if (_attached) _core.directHelpers(helpers).ignore();
  }

  void networkChanged() => _core.directChanged().ignore();
  @override
  Future<void> setHelpersOnly(bool only) => _core.directHelpersOnly(only);
  @override
  void busy(bool yes) {
    if (_attached) _core.directBusy(yes).ignore();
  }

  @override
  Future<void> up() async {
    var step = rust.directStep(_now, null);
    while (true) {
      switch (step) {
        case rust.DirectStep.read:
          await tryLoad();
        case rust.DirectStep.need:
          await _core.directNeeded();
        case rust.DirectStep.waiting:
          final state = await _core.directNow().firstWhere((it) => rust.directSettled(up: it.up, failed: it.failed, on: it.on))
              .timeout(Duration(milliseconds: rust.directRules().waitMs));
          step = rust.directStep(state, step);
          continue;
        case rust.DirectStep.off:
          throw P2pError('Direct is off');
        case rust.DirectStep.failed:
          throw P2pError(node.problem ?? 'Direct could not start');
        case rust.DirectStep.ready:
          return;
      }
      step = rust.directStep(_now, step);
    }
  }

  Future<void> wipe() async {
    await shutdown();
    await P2p.forget(_secrets, _plain);
  }

  Future<void> shutdown() async {
    if (_gone) return;
    files._finish();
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
