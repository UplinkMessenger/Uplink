part of 'p2p.dart';

/// The Files channel is never public. It rides a link on which Direct has
/// already proved possession of the account key as well as the node key.
/// Only an explicit, live offer widens admission beyond the packet channel.
class DirectFileLinks {
  DirectFileLinks._(this._owner);

  final DirectNode _owner;
  final _packets = <String>{};
  final _allowed = <String>{};
  final _serving = <P2pStream>{};
  final _tickets = <(String, String), rust.IrohFileTicket>{};
  final _rooms = <Object, VoidCallback>{};
  Object? _provider;
  Future<void> Function(P2pStream)? _receive;
  VoidCallback? _ended;
  Set<String> Function()? _members;

  static final limits = rust.irohFileLimits();
  static final _wait = Duration(milliseconds: limits.dialMs);
  bool get enabled => _owner._attached && _owner._mode.wanted && _owner.on;
  bool get available => enabled && _owner.ownDevices != 0;
  String get me => _owner.me;
  List<String> get friends => _owner._now?.allowed ?? const [];
  String? get localNodeId => _owner.node.nodeId;

  bool canFind(List<String> accounts) => available || enabled && accounts.any(_owner.reaches);
  void refresh() => _changed();

  bool get mayMeet => enabled && !_owner._mode.invisible;
  Future<void> wake() => _owner.up();
  void watching(Object key, VoidCallback close) => _rooms[key] = close;
  void left(Object key) => _rooms.remove(key);

  void _leaveRooms() {
    for (final leave in _rooms.values.toList()) {
      leave();
    }
  }

  Future<Uint8List?> message(rust.IrohFileMeeting meeting, String target, Uint8List inbox, {required bool offering}) async {
    if (!mayMeet) return null;
    final hint = offering ? _owner.node.whereabouts.value?.wire : null;
    if (offering && hint == null) return null;
    final words = await _owner.core.irohFileNotice(room: meeting.room, target: target, inbox: inbox, hint: hint);
    if (words == null || !mayMeet) return null;
    final signature = await _owner.signer.sign(words);
    if (!mayMeet) return null;
    return rust.irohFileMail(meeting: meeting, words: words, signature: signature, inbox: offering ? inbox : null);
  }

  Future<rust.IrohFileTicket?> readMessage(rust.IrohFileMeeting meeting, String from, Uint8List packet, Uint8List? own) async {
    if (!mayMeet) return null;
    return _owner.core.irohFileTicket(meeting: meeting, from: from, sealed: packet, own: own);
  }

  /// A temporary introduction on a Files room does not install a packet
  /// device card, grant a packet stream, or make the node a friend.
  void _apply(String id) {
    final channels = {
      if (_packets.contains(id)) P2pChannel.packets,
      if (_allowed.contains(id)) P2pChannel.files,
      if (_tickets.values.any((t) => t.node == id)) P2pChannel.spaceFiles,
    };
    _owner.node.allow(id, channels);
    for (final line in _serving.toList()) {
      if (line.nodeId == id && !channels.contains(line.channel)) line.close().ignore();
    }
  }

  bool admitMember(rust.IrohFileTicket ticket) {
    if (!mayMeet || _provider == null || _members?.call().contains(ticket.account) != true) return false;
    final key = (ticket.room, ticket.node);
    if (_tickets.length >= 64 && !_tickets.containsKey(key)) return false;
    if (_tickets.values.any((it) => it.node == ticket.node && it.account != ticket.account)) return false;
    _tickets[key] = ticket;
    _apply(ticket.node);
    return true;
  }

  void withdraw(String room, [String? account]) {
    final nodes = <String>{};
    _tickets.removeWhere((_, t) {
      if (t.room != room || account != null && t.account != account) return false;
      nodes.add(t.node);
      return true;
    });
    nodes.forEach(_apply);
  }

  bool scoped(P2pStream line) => line.channel == P2pChannel.spaceFiles;

  rust.IrohFileTicket? ticketOf(String id, [String? room]) =>
      _tickets.values.where((t) => t.node == id && (room == null || t.room == room)).firstOrNull;

  String? reader(P2pStream line) => scoped(line) ? ticketOf(line.nodeId)?.account : accountOf(line.nodeId);

  Future<bool> valid(rust.IrohFileTicket ticket) async =>
      mayMeet && await _owner.core.irohFilePresent(ticket.account, ticket.until) && mayMeet;

  Future<bool> admits(P2pStream line, String account, [String? room]) async {
    if (!scoped(line)) return permits(line.nodeId, account: account);
    final held = ticketOf(line.nodeId, room);
    return held != null && held.account == account && await valid(held) && ticketOf(line.nodeId, room) == held;
  }

  Future<P2pStream?> openMember(rust.IrohFileTicket ticket) async {
    final hint = ticket.hint;
    if (hint == null || !await valid(ticket)) return null;
    final value = rust.nodeHint(hint);
    if (value == null) return null;
    final line = await _owner.node.open(
      ticket.node, P2pChannel.spaceFiles, timeout: _wait,
      hint: Whereabouts(helper: value.helper, addresses: value.addresses, at: value.at),
    );
    if (!line.incoming && line.channel == P2pChannel.spaceFiles && line.nodeId == ticket.node && await valid(ticket)) return line;
    line.close().ignore();
    return null;
  }

  /// Applied synchronously when a signed card arrives, expires or is removed.
  void admit(String id, bool allow) {
    if (!allow) {
      _packets.remove(id);
      _allowed.remove(id);
      _tickets.removeWhere((_, t) => t.node == id);
      _owner.node.disallow(id);
      return;
    }
    _packets.add(id);
    _apply(id);
    _changed();
  }

  /// Resolve the remote account from Direct's live packet proof. A node
  /// claiming multiple accounts is never used to select a file grant.
  String? accountOf(String id) {
    if (!enabled || !_packets.contains(id)) return null;
    String? account;
    for (final link in _owner.links) {
      if (link.node != id) continue;
      if (account != null && account != link.account) return null;
      account = link.account;
    }
    return account;
  }

  bool _canServe(String id, Set<String> members) {
    final account = accountOf(id);
    return account != null && (account == me || members.contains(account));
  }

  void _changed() {
    if (!mayMeet) _leaveRooms();
    if (!enabled && _provider != null) return _finish();
    final members = _members?.call() ?? const <String>{};
    for (final ticket in _tickets.values.toList()) {
      if (!mayMeet || _provider == null || !members.contains(ticket.account)) withdraw(ticket.room, ticket.account);
    }
    for (final id in _allowed.toList()) {
      if (_provider == null || !_canServe(id, members)) {
        _allowed.remove(id);
        _apply(id);
      }
    }
    if (_provider == null) return;
    for (final link in _owner.links) {
      if (_canServe(link.node, members) && _allowed.add(link.node)) {
        _apply(link.node);
      }
    }
  }

  bool serve(Object provider, Future<void> Function(P2pStream) receive, VoidCallback ended, {Set<String> Function()? members}) {
    if (!enabled || _provider != null && !identical(provider, _provider)) return false;
    if (_provider == null) _owner.busy(true);
    _provider = provider;
    _receive = receive;
    _ended = ended;
    _members = members;
    _changed();
    return true;
  }

  void stop(Object provider) {
    if (!identical(_provider, provider)) return;
    _provider = null;
    _receive = null;
    _ended = null;
    _members = null;
    _owner.busy(false);
    _changed();
  }

  void _finish() {
    _leaveRooms();
    final provider = _provider, ended = _ended;
    if (provider != null) stop(provider);
    ended?.call();
  }

  void _reset() {
    final previous = {..._allowed, for (final ticket in _tickets.values) ticket.node};
    _tickets.clear();
    _allowed.clear();
    previous.forEach(_apply);
    for (final line in _serving.toList()) {
      line.close().ignore();
    }
  }

  void _incoming(P2pStream line) {
    final receive = _receive;
    final allowed = scoped(line) ? ticketOf(line.nodeId) != null : _allowed.contains(line.nodeId);
    if (!line.incoming || receive == null || !allowed || _serving.length >= limits.streams) {
      line.close().ignore();
      return;
    }
    _serving.add(line);
    unawaited(_answer(line, receive));
  }

  Future<void> _answer(P2pStream line, Future<void> Function(P2pStream) receive) async {
    try {
      final who = reader(line);
      if (who != null && await admits(line, who) && (scoped(line) || _allowed.contains(line.nodeId))) await receive(line);
    } catch (_) {
      // Every refusal, including an unknown file, ends the stream without a frame.
    } finally {
      _serving.remove(line);
      line.close().ignore();
    }
  }

  /// Direct would otherwise look idle on phones during a large transfer.
  VoidCallback hold() {
    _owner.busy(true);
    return () => _owner.busy(false);
  }

  /// Recheck against the core's clock, not just the most recent watch output.
  Future<bool> permits(String id, {String? account}) async {
    final expected = account ?? me;
    return accountOf(id) == expected && await _owner.core.irohFilePermits(expected, id) && accountOf(id) == expected;
  }

  Future<List<String>> peers() async => [for (final peer in await sources(const [])) peer.node];

  /// Only the explicitly named accounts are considered. Direct applies its
  /// own friend, visibility, signed-card and card-expiry rules before dialing.
  Future<List<rust.IrohFilePeer>> sources(List<String> accounts) async {
    if (!canFind(accounts)) return const [];
    Future<List<rust.IrohFilePeer>> current(bool seek) async => [
      for (final peer in await _owner.core.irohFileSources(accounts, seek))
        if (accountOf(peer.node) == peer.account) peer,
    ];
    final held = await current(true);
    if (!canFind(accounts)) return const [];
    final wanted = {if (available) me, ...accounts.where(_owner.reaches)};
    final ready = Completer<void>();
    void changed() {
      if (ready.isCompleted) return;
      if (!enabled || wanted.every((id) => _owner.links.any((l) => l.account == id && accountOf(l.node) == id))) {
        ready.complete();
      }
    }
    _owner.addListener(changed);
    try {
      changed();
      if (ready.isCompleted && held.isNotEmpty) return held;
      await ready.future.timeout(_wait, onTimeout: () {});
      return enabled ? await current(false) : const [];
    } finally {
      _owner.removeListener(changed);
    }
  }

  Future<P2pStream?> open(String id, {String? account}) async {
    final expected = account ?? me;
    if (!await permits(id, account: expected)) return null;
    final line = await _owner.node.open(id, P2pChannel.files, timeout: _wait);
    if (line.nodeId == id && line.channel == P2pChannel.files && !line.incoming && accountOf(id) == expected) return line;
    line.close().ignore();
    return null;
  }
}
