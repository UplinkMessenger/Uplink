part of 'files_store.dart';

/// Session-only grants, scoped to both the Files room and the exact file.
/// The file id alone is never authority to read even the ciphertext.
class _DirectOffers {
  _DirectOffers(this.store);

  final FilesStore store;
  final _kept = <(String, String), _DirectOffer>{};
  static final _limits = DirectFileLinks.limits;
  static final _idle = Duration(milliseconds: _limits.idleMs);

  DirectNode? get node {
    final direct = store._direct();
    if (direct == null) return null;
    final permitted = core.irohFileIdentity(
      browser: store.browser, enabled: direct.files.enabled, account: direct.me,
      me: store._me(), signer: store._signer()?.id,
    );
    return permitted ? direct : null;
  }

  bool _current(VoiceChannel c, SpaceFile f) {
    final space = store._spaces[c.seed];
    final held = space?.files[f.id];
    final me = store._me();
    final drive = Drive.isDrive(c);
    final circle = c.circle == null ? null : Circles.instance.circleOf(c);
    // A drive has no hangout. Looking up its roster would create one.
    final roster = drive || space == null ? null : store._roster(c);
    return core.irohFileOffer((
      kind: c.kind.name,
      left: store.left(c),
      blend: c.blend,
      removed: Voice.instance.removed(c.seed),
      gone: space?._gone ?? true,
      owner: c.owner,
      heldOwner: space?.channel.owner,
      drive: drive,
      banned: roster?.banned.contains(me) ?? false,
      circle: c.circle,
      heldCircle: space?.channel.circle,
      circleKind: circle?.space(c.seed)?.kind.name,
      expelled: circle?.manifest.removed.contains(me) ?? false,
      out: circle != null && me != null && Circles.instance.isOut(circle, me),
      file: f.sealed, held: held?.sealed,
      sha: f.sha, heldSha: held?.sha,
    ));
  }

  // Membership is recomputed on every change of the signed records. Stream
  // checks reuse the exact snapshot, never a list supplied by the reader.
  final _audiences = Expando<({Object key, List<String> ids})>();

  final _contacts = Expando<({Object key, List<String> ids})>();

  List<String> members(VoiceChannel c, {bool friends = false}) {
    final space = store._spaces[c.seed];
    final me = store._me();
    if (space == null || me == null) return const [];
    final drive = Drive.isDrive(c);
    final roster = drive ? null : store._roster(c);
    final circle = c.circle == null ? null : Circles.instance.circleOf(c);
    final revision = space._list.rosterVersion;
    final names = friends ? node?.files.friends ?? const <String>[] : const <String>[];
    if (friends && names.isEmpty) return const [];
    final cache = friends ? _contacts : _audiences;
    final key = (me, c.owner, c.circle, drive, roster, revision, circle?.manifest, circle?.line, names);
    final old = cache[space];
    if (old != null && old.key == key) return old.ids;
    final ids = core.irohFileMembers((
      me: me, owner: c.owner, seed: c.seed, drive: drive, circle: c.circle != null, manifest: circle?.manifest.said,
      roster: roster == null ? null : jsonEncode(roster.toJson()),
      revision: revision,
    ), names);
    if (circle != null) ids.removeWhere((id) => Circles.instance.isOut(circle, id));
    cache[space] = (key: key, ids: ids);
    return ids;
  }

  Set<String> _sharedMembers() => {
    for (final offer in _kept.values)
      if (offer.includeMembers && offer.hashes != null && _live(offer)) ...[
        ...members(offer.channel), ...members(offer.channel, friends: true),
      ],
  };

  bool mayOffer(VoiceChannel c, SpaceFile f) =>
      node != null && _current(c, f) && core.irohFileValid(f.encoded(includeThumb: false));

  VoiceRoute? get meetingRoute {
    final route = store._route();
    if (route is! OneRoute || !(route as OneRoute).takesOne || route?.me != store._me()) return null;
    return route;
  }

  DirectFileLinks? readFrom(VoiceChannel c, SpaceFile f, bool includeMembers) {
    final links = node?.files;
    if (links == null || !_current(c, f) || !core.irohFileValid(f.encoded(includeThumb: false))) return null;
    final room = includeMembers && members(c).isNotEmpty && links.mayMeet && meetingRoute != null;
    final friends = includeMembers ? members(c, friends: true) : const <String>[];
    return links.canFind(friends) || room ? links : null;
  }

  bool keeps(String id) => _kept.values.any((offer) => offer.file.id == id);

  bool _live(_DirectOffer offer) => identical(_kept[offer.id], offer) &&
      !offer.expired && identical(offer.node, node) && _current(offer.channel, offer.file);

  bool sharing(VoiceChannel c, SpaceFile f, {bool members = false}) {
    final offer = _kept[(FileSeal.filesRoom(c.seed), f.id)];
    // Keep Stop available during the fetch and verification too. Admission
    // itself stays closed until we have hashes for the complete file.
    return offer != null && (!members || offer.includeMembers) && _live(offer);
  }

  Future<void> keep(VoiceChannel c, SpaceFile f, Duration? lifetime, int? rate, bool includeMembers) async {
    final direct = node;
    if (direct == null || !mayOffer(c, f) || includeMembers && !store.canKeepForMembers(c, f)) {
      throw FilesError.issue(core.FileIssue.missing);
    }
    final id = (FileSeal.filesRoom(c.seed), f.id);
    final grant = core.irohFileGrant(
      micros: lifetime?.inMicroseconds, rate: rate, others: _kept.length, duplicate: _kept.containsKey(id),
    );
    if (grant == null) throw FilesError.issue(core.FileIssue.incomplete);
    final offer = _DirectOffer(c, f, direct, id, grant, includeMembers);
    if (c.circle != null && !_kept.values.any((it) => it.channel.circle != null)) {
      Circles.instance.addListener(authorityChanged);
    }
    _kept[offer.id] = offer;
    offer.timer = Timer(Duration(microseconds: grant.micros), () => _expire(offer));
    store._changed();
    void check() {
      if (!_live(offer)) throw FilesError(-1, 'Stopped.');
    }

    try {
      check();
      await direct.up();
      check();
      await store._fetch(c, f, includeMembers);
      check();
      final path = store.cached(f);
      if (path == null) throw FilesError.issue(core.FileIssue.missing);
      final index = BytesBuilder(copy: false);
      core.Checksum? after;
      do {
        final page = await core.irohFileIndex(file: offer.descriptor, path: path, after: after);
        check();
        if (page == null) throw FilesError.issue(core.FileIssue.incomplete);
        index.add(page.hashes);
        after = page.after;
      } while (after.sha == null);
      offer.hashes = index.takeBytes();
      if (!direct.files.serve(this, _send, () {
        clear();
        store._changed();
      }, members: _sharedMembers)) {
        throw FilesError.issue(core.FileIssue.stopped);
      }
      if (includeMembers) {
        final meeting = offer.meeting = _FileMeeting.create(this, c, f, direct.files, offer);
        if (meeting != null) await meeting.join();
        check();
      }
      store._changed();
    } catch (e) {
      if (!identical(_kept[offer.id], offer)) throw FilesError(-1, 'Stopped.');
      _expire(offer);
      if (e is FilesError) rethrow;
      throw FilesError.issue(core.FileIssue.connection);
    }
  }

  void _expire(_DirectOffer offer) {
    if (!identical(_kept[offer.id], offer)) return;
    _remove(offer);
    store._changed();
  }

  void _remove(_DirectOffer offer) {
    _kept.remove(offer.id);
    if (offer.channel.circle != null && !_kept.values.any((it) => it.channel.circle != null)) {
      Circles.instance.removeListener(authorityChanged);
    }
    offer.close();
    if (!_kept.values.any((o) => o.hashes != null && o.node == offer.node)) {
      offer.node.files.stop(this);
    } else if (offer.includeMembers) {
      offer.node.files.refresh();
    }
  }

  void stop(VoiceChannel c, SpaceFile f) {
    final offer = _kept[(FileSeal.filesRoom(c.seed), f.id)];
    if (offer != null) _expire(offer);
  }

  void forget(String id) {
    for (final offer in _kept.values.where((it) => it.file.id == id).toList()) {
      _remove(offer);
    }
  }

  void clear() {
    for (final offer in _kept.values.toList()) {
      _remove(offer);
    }
  }

  void authorityChanged() {
    final before = _kept.length;
    prune();
    if (before != _kept.length) store._changed();
  }

  void prune() {
    if (_kept.isEmpty) return;
    for (final offer in _kept.values.toList()) {
      if (!_live(offer)) _remove(offer);
    }
    for (final offer in _kept.values) {
      if (offer.includeMembers) {
        offer.node.files.refresh();
        break;
      }
    }
  }

  Future<(_DirectOffer, core.IrohFileRequest)?> _range(P2pStream line, DirectFileLinks links, String account) async {
    if (account == links.me) {
      final request = core.irohFileRead(await line.frames.first.timeout(_idle));
      if (request == null) return null;
      final offer = _kept[(request.room, request.blob)];
      return offer == null ? null : (offer, request);
    }

    // Never send identifiers to a friend to ask which files they hold.
    // The short-lived challenge identifies neither a room nor a file.
    final sender = links.localNodeId;
    if (sender == null || !_sharedMembers().contains(account)) return null;
    final challenge = NetCrypto.randomBytes(32);
    await line.add(challenge).timeout(_idle);
    final proof = await line.frames.first.timeout(_idle);
    if (!await links.admits(line, account)) return null;
    for (final offer in _kept.values) {
      if (!offer.includeMembers || offer.hashes == null || !_live(offer) ||
          !members(offer.channel, friends: !links.scoped(line)).contains(account)) {
        continue;
      }
      if (links.scoped(line) && !offer.meets(line, account)) continue;
      final request = core.irohMatchProof(
        key: offer.file.sealed.key, room: offer.id.$1, blob: offer.id.$2,
        sender: sender, reader: line.nodeId, challenge: challenge, proof: proof,
      );
      if (request != null) return (offer, request);
    }
    return null;
  }

  Future<void> _send(P2pStream line) async {
    final links = node?.files;
    final account = links?.reader(line);
    if (links == null || account == null) return;
    final range = await _range(line, links, account);
    if (range == null) return;
    final (offer, request) = range;
    final hashes = offer.hashes;
    if (hashes == null) return;
    bool active() {
      if (!_live(offer)) {
        _expire(offer);
        return false;
      }
      return identical(offer.node.files, links) && links.reader(line) == account &&
          (!links.scoped(line) || offer.meets(line, account)) &&
          (account == links.me || offer.includeMembers && members(offer.channel, friends: !links.scoped(line)).contains(account));
    }
    final end = request.first + request.count;
    if (end * _limits.digest > hashes.length) return;
    offer.lines.add(line);
    try {
      for (var i = request.first; i < end; i++) {
        if (!active() || !await links.admits(line, account, offer.meeting?.info.room)) return;
        final current = store._spaces[offer.channel.seed]?.files[offer.file.id];
        final path = current == null ? null : store.cached(current);
        if (path == null) {
          _expire(offer);
          return;
        }
        final Uint8List? sealed;
        try {
          sealed = await core.irohFilePiece(
            file: offer.descriptor, path: path, number: i,
            expected: Uint8List.sublistView(hashes, i * _limits.digest, (i + 1) * _limits.digest),
          );
        } catch (_) {
          _expire(offer);
          return;
        }
        if (sealed == null) {
          _expire(offer);
          return;
        }
        for (var offset = 0; offset < sealed.length; offset += _limits.frame) {
          final frame = Uint8List.sublistView(sealed, offset, (offset + _limits.frame).clamp(0, sealed.length));
          await offer.wait(frame.length);
          if (!active() || !await links.admits(line, account, offer.meeting?.info.room) || !active()) return;
          await line.add(frame).timeout(_idle);
        }
      }
    } finally {
      offer.lines.remove(line);
    }
  }
}

class _DirectOffer {
  _DirectOffer(this.channel, this.file, this.node, this.id, this.grant, this.includeMembers)
      : descriptor = file.encoded(includeThumb: false);

  final VoiceChannel channel;
  final SpaceFile file;
  final DirectNode node;
  final core.IrohFileGrant grant;
  final bool includeMembers;
  _FileMeeting? meeting;
  bool meets(P2pStream line, String account) {
    final room = meeting;
    return room != null && room.active(account) && node.files.ticketOf(line.nodeId, room.info.room)?.account == account;
  }
  final (String, String) id;
  final String descriptor;
  Uint8List? hashes;
  final lines = <P2pStream>{};
  late final Timer timer;
  final _clock = Stopwatch()..start();
  final _waiters = <Timer, Completer<void>>{};
  int _next = 0;
  bool get expired => !timer.isActive || !core.irohFileActive(grant, _clock.elapsedMicroseconds);

  /// Reserve a frame against one clock per offer, even for concurrent readers.
  Future<void> wait(int size) async {
    final pace = core.irohFilePace(grant: grant, elapsed: _clock.elapsedMicroseconds, next: _next, bytes: size);
    if (pace == null) throw const FormatException();
    _next = pace.next;
    if (pace.wait == 0) return;
    final ready = Completer<void>();
    final timer = Timer(Duration(microseconds: pace.wait), () => ready.complete());
    _waiters[timer] = ready;
    await ready.future;
    _waiters.remove(timer);
  }

  void close() {
    timer.cancel();
    meeting?.close();
    hashes = null;
    for (final line in lines) {
      line.close().ignore();
    }
    for (final entry in _waiters.entries) {
      entry.key.cancel();
      if (!entry.value.isCompleted) entry.value.complete();
    }
    _waiters.clear();
  }
}

/// A temporary introduction for one file. Both parties explicitly choose to
/// join. Never publish a node address to a room or install a contact card.
class _FileMeeting {
  _FileMeeting._(this.offers, this.channel, this.file, this.links, this.provider, this.info, this.route)
      : _inbox = provider == null ? NetKeys.generate() : null;

  static _FileMeeting? create(_DirectOffers offers, VoiceChannel c, SpaceFile f, DirectFileLinks links, _DirectOffer? provider) {
    final route = offers.meetingRoute;
    if (route == null || !links.mayMeet || offers.members(c).isEmpty) return null;
    final info = core.irohFileMeeting(key: f.sealed.key, room: FileSeal.filesRoom(c.seed), blob: f.id);
    return info == null ? null : _FileMeeting._(offers, c, f, links, provider, info, route);
  }

  final _DirectOffers offers;
  final VoiceChannel channel;
  final SpaceFile file;
  final DirectFileLinks links;
  final _DirectOffer? provider;
  final core.IrohFileMeeting info;
  final VoiceRoute route;
  final NetKeys? _inbox;
  static final _wait = Duration(milliseconds: DirectFileLinks.limits.dialMs);
  StreamSubscription<RoomEvent>? _events;
  StreamSubscription<({String room, String from, Uint8List bytes})>? _packets;
  final _awaiting = <String>{};
  final _receiving = <String>{};
  final _gone = <String>{};
  final _found = Completer<void>();
  final tickets = <core.IrohFileTicket>[];
  bool _closed = false;
  bool _joined = false;

  bool active(String account) => !_closed && !_gone.contains(account) &&
      links.mayMeet && route.me == links.me && identical(offers.node?.files, links) &&
      offers._current(channel, file) && (provider == null || offers._live(provider!)) &&
      offers.members(channel).contains(account);

  void _event(RoomEvent event) {
    if (_closed || event.room != info.room) return;
    if (event.putOut || event.replaced) return close();
    if (event.closed && provider != null && route is HubVoiceRoute) {
      // The hub automatically rejoins. Require fresh introductions afterwards.
      links.withdraw(info.room);
      _gone.clear();
      return;
    }
    if (event.closed) return close();
    if (event.came case final account?) _gone.remove(account);
    if (event.went case final account?) {
      if (provider != null) links.withdraw(info.room, account);
      _gone.add(account);
      _answered(account);
    }
  }

  void _answered(String account) {
    if (_awaiting.remove(account) && _awaiting.isEmpty && !_found.isCompleted) _found.complete();
  }

  void _send(String to, Uint8List bytes) {
    final one = route as OneRoute;
    if (one.takesOne && active(to)) one.sendTo(info.room, to, bytes);
  }

  Future<void> _receive(String from, Uint8List packet) async {
    if (_inbox != null && !_awaiting.contains(from)) return;
    if (_receiving.length >= 16 || !active(from) || !_receiving.add(from)) return;
    try {
      final ticket = await links.readMessage(info, from, packet, _inbox?.scalar);
      if (ticket == null || !active(from)) return;
      if (_inbox != null) {
        tickets.add(ticket);
        _answered(from);
      } else {
        final reply = await links.message(info, from, ticket.inbox, offering: true);
        if (reply == null || !active(from) || !links.admitMember(ticket)) return;
        _send(from, reply);
      }
    } finally {
      _receiving.remove(from);
    }
  }

  Future<void> join() async {
    try {
      await links.wake().timeout(_wait);
      if (_closed || !links.mayMeet) return;
      links.watching(this, close);
      _events = route.events.listen(_event);
      _packets = route.packets.listen((p) {
        if (p.room == info.room && !_closed) _receive(p.from, p.bytes).ignore();
      });
      _joined = true;
      final others = await route.join(info.room, info.token).timeout(_wait);
      if (_closed || _inbox == null) return;
      _awaiting.addAll(others.where(active).take(16));
      if (_awaiting.isEmpty) return;
      for (final id in _awaiting.toList()) {
        _ask(id, _inbox.public).ignore();
      }
      await _found.future.timeout(_wait, onTimeout: () {});
    } catch (_) {
      // An older relay, offline room or unavailable signer leaves the
      // existing paired, proved friend and Files relay paths intact.
      close();
    }
  }

  Future<void> _ask(String id, Uint8List inbox) async {
    final packet = await links.message(info, id, inbox, offering: false);
    if (packet != null) _send(id, packet);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    links.left(this);
    if (!_found.isCompleted) _found.complete();
    _events?.cancel().ignore();
    _packets?.cancel().ignore();
    if (provider != null) links.withdraw(info.room);
    if (_joined) route.leave(info.room);
    _inbox?.scalar.fillRange(0, _inbox.scalar.length, 0);
  }
}
