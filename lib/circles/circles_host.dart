part of 'circles.dart';

/// What the circles in the core ask of the app.
mixin CirclesHost on PeopleHost {
  Circles? circles;

  @override
  Future<Uint8List> sign(String by, Uint8List words) async => switch (circles?._signerOf(by)) {
    final signer? => Uint8List.fromList(await signer.sign(words)),
    _ => await super.sign(by, words),
  };

  @override
  void keepCircleKeys(String text) => circles?._keepKeys(text);

  @override
  void circleRoomOpen({required String seed, required String room, required String token}) => circles?._rooms.open(seed, room, token);
  @override
  void circleRoomClose(String seed) => circles?._rooms.close(seed);
  @override
  void circleRoomSend({required String seed, required Uint8List sealed, required bool keep}) => circles?._rooms.send(seed, sealed, keep: keep);
  @override
  void circleRoomAgain(String seed) => circles?._rooms.again(seed);

  @override
  void circleKey(String seed) => circles?.keys.came(seed);

  @override
  void tellPair(String what) {
    if (Sms.paired) unawaited(Sms.instance.voiceSync(jsonDecode(what) as Map<String, Object?>).catchError((_) => <String, dynamic>{}));
  }

  @override
  Future<String> askInviteWord(String ask) async {
    try {
      return jsonEncode(await (circles?._words ?? InviteWords()).ask(jsonDecode(ask) as Map<String, Object?>));
    } catch (e) {
      return jsonEncode({'error': '$e'});
    }
  }

  @override
  Future<void> readAccess(String seed, List<String> ids) async {
    final pay = circles?.bySeed(seed)?.manifest.pay;
    if (pay == null) return;
    final known = <core.PaidUntil>[];
    for (final id in ids) {
      try {
        known.add((id: id, until: await PaidAccess.instance.until(pay, id)));
      } catch (_) {
        // The chain can't be asked now: they ask again.
      }
    }
    await circles?._core.circleAccess(seed, known);
  }

  @override
  void circleJoined({required String seed, required String id, required String name}) {
    if (circles?.bySeed(seed) case final circle?) circles!._joined.add(CircleJoin(circle, id, name));
  }

  @override
  void circlePutOut(String name) => circles?.removedFrom.value = name;

  @override
  void circleDone({required int work, required core.CircleDid did, required String said}) => circles?._done(work, did, said);
}

/// The circles' own rooms on the relay, as the core goes into them and out.
class _Rooms {
  _Rooms(this._circles);
  final Circles _circles;

  VoiceRoute? _route;
  final _subs = <StreamSubscription<Object?>>[];

  /// By its name on the relay, the circle each is of, what lets into it, and whether this device is in it.
  final _open = <String, ({String seed, String token})>{};
  final _in = <String>{};

  VoiceRoute? get route => _route;
  set route(VoiceRoute? next) {
    if (identical(next, _route)) return;
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    for (final MapEntry(key: room, value: (:seed, token: _)) in _open.entries) {
      _route?.leave(room);
      if (_in.remove(room)) _circles._ask((it) => it.circleRoomOut(seed));
    }
    _route = next;
    if (next == null) return;
    _subs.addAll([next.packets.listen(_heard), next.events.listen(_moved)]);
    if (next is HubVoiceRoute) next.hub.flushReplay = _keep;
    _open.keys.toList().forEach(_join);
  }

  /// A core that began again asks for its rooms anew, and is to be told of each that it is in.
  void open(String seed, String room, String token) {
    _open[room] = (seed: seed, token: token);
    _in.remove(room);
    _join(room);
  }

  String? _roomOf(String seed) => _open.entries.where((it) => it.value.seed == seed).firstOrNull?.key;

  void close(String seed) {
    final room = _roomOf(seed);
    if (room == null) return;
    _open.remove(room);
    _in.remove(room);
    _route?.leave(room);
  }

  Future<void> _join(String room) async {
    final route = _route, at = _open[room];
    if (route == null || at == null) return;
    try {
      final here = await route.join(room, at.token);
      if (identical(route, _route) && _open[room] == at) _came(room, here);
    } catch (_) {
      // The relay is away: it tells who is there once it is back.
    }
  }

  /// The route tells it as an event too: one of the two is enough.
  void _came(String room, List<String> here) {
    if (_in.add(room)) _circles._ask((it) => it.circleRoomIn(_open[room]!.seed, here));
  }

  void _moved(RoomEvent e) {
    final seed = _open[e.room]?.seed;
    if (seed == null) return;
    if (e.closed) {
      if (_in.remove(e.room)) _circles._ask((it) => it.circleRoomOut(seed));
    } else if (e.members case final here?) {
      _came(e.room, here);
    } else if (e.came ?? e.went case final id?) {
      _circles._ask((it) => it.circleRoomMoved(seed: seed, id: id, here: e.came != null));
    }
  }

  void _heard(({String room, String from, Uint8List bytes}) p) {
    if (_open[p.room]?.seed case final seed?) _circles._ask((it) => it.circleHeard(seed: seed, from: p.from, sealed: p.bytes));
  }

  void send(String seed, Uint8List sealed, {required bool keep}) {
    final room = _roomOf(seed), route = _route;
    if (room == null || route == null) return;
    try {
      keep && route is HubVoiceRoute ? route.sendKept(room, sealed) : route.send(room, sealed);
    } catch (_) {
      // The relay went away: whoever comes back asks for what it lacks.
    }
  }

  void again(String seed) {
    final room = _roomOf(seed), route = _route;
    if (room == null) return;
    if (route is HubVoiceRoute) route.askAllKept(room);
    _in.remove(room);
    unawaited(_join(room));
  }

  /// The relay's place in a room is about to be noted: what came before it doesn't come again.
  Future<void> _keep(String room) async {
    final seed = _open[room]?.seed;
    if (seed == null) return;
    if (!_circles._keeps) throw StateError('Nothing is kept any more.');
    await _circles._core.circlesKeep(seed);
  }
}
