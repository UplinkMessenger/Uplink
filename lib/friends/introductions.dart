part of 'buddies.dart';

/// The same account key, local store and sealed routes as username friends.
/// Only the account itself checks its DM setting. A friend never needs to
/// query another person's settings, contacts, or directory on their behalf.
abstract interface class IntroductionPort implements BuddiesSigner {
  String recall(String key);
  void remember(String key, String value);
  Future<bool> allowsIntroduction(String id);
}

enum IntroRole { asker, mutual, guest }

/// Only the first delivery of human-written text should wake a closed app.
/// Approval traffic, retries and stops still use normal sealed delivery.
class _IntroEnvelope extends Envelope {
  _IntroEnvelope(Map<String, Object> body, {required this.nobodyWrote}) : super(kind: Introductions.kind, body: body);
  @override
  final bool nobodyWrote;
}

/// One private exchange with one mutual friend. Even when a question goes to
/// several friends, each gets a different random id and no list of recipients.
class Introduction {
  Introduction._(this.id, this.at, this.role, this.question, this.friend, this.friendName, this.mine);

  final String id, question, friend, friendName, mine;
  final int at;
  final IntroRole role;
  int get until => at + Introductions.lifetime.inMilliseconds;

  // Only the mutual has both contacts. The endpoints have a request-specific
  // tag so they can reject a blocked account without getting its username.
  String _candidate = '', _candidateName = '', _tag = '', _note = '';
  String get note => _note;
  String get candidateName => _candidateName;
  bool get offered => _note.isNotEmpty;
  bool _approved = false, _connected = false;
  bool get approved => _approved;
  bool get connected => _connected;
  String _username = '', _matchedId = '';
  String get username => connected ? _username : '';
  bool get needsAnswer => !connected && (role == IntroRole.mutual ? !offered : offered && !approved);

  // Never part of the UI or a paired computer's snapshot.
  final Map<String, String> _signatures = {};
  final Set<String> _ready = {}, _delivered = {};
  String _round = '';
  int _checked = 0;
  Buddy? _verified;
  bool _checking = false;
  bool _mayForward = false, _guestReceived = false;
  int _retryAfter = 0, _attempts = 0;

  Map<String, Object> _json({bool local = false}) => {
    'id': id,
    'at': at,
    'role': role.name,
    'q': question,
    'friend': friend,
    'name': friendName,
    'mine': mine,
    if (offered) 'note': _note,
    if (_candidateName.isNotEmpty) 'candidateName': _candidateName,
    if (approved) 'approved': true,
    if (connected) 'connected': true,
    if (username.isNotEmpty) ...{'username': username, 'match': _matchedId},
    if (local) ...{
      'candidate': _candidate,
      'tag': _tag,
      'forward': _mayForward,
      'received': _guestReceived,
      'signatures': _signatures,
      'delivered': _delivered.toList(),
      'round': _round,
      'checked': _checked,
      'verified': ?_verified?.toJson(),
    },
  };

  static Introduction _read(Map j) {
    final i = Introduction._(j['id'], j['at'], IntroRole.values.byName(j['role']), j['q'], j['friend'], j['name'], j['mine']);
    i._note = j['note'] ?? '';
    i._candidate = j['candidate'] ?? '';
    i._candidateName = j['candidateName'] ?? '';
    i._tag = j['tag'] ?? '';
    i._mayForward = j['forward'] == true;
    i._guestReceived = j['received'] == true;
    i._approved = j['approved'] == true;
    i._connected = j['connected'] == true;
    i._username = j['username'] ?? '';
    i._matchedId = j['match'] ?? '';
    i._signatures.addAll(Map<String, String>.from(j['signatures'] ?? {}));
    i._delivered.addAll(List<String>.from(j['delivered'] ?? []));
    i._round = j['round'] ?? '';
    i._checked = j['checked'] ?? 0;
    i._verified = Buddy.fromJson(j['verified']);
    return i;
  }
}

/// A sealed ask can produce one offer, to two existing friends of the
/// recipient. Both people sign the specific offer independently. Once both
/// signed, the mutual asks each device to check the other's signature, current
/// directory binding and local permissions. Only two fresh acknowledgements
/// release the match. No greeting, automatic message or profile broadcast.
class Introductions {
  Introductions._(this._b);
  final Buddies _b;
  IntroductionPort? get _port => _b._port is IntroductionPort ? _b._port as IntroductionPort : null;
  static const kind = 'intro-v1';
  static const lifetime = Duration(days: 7);
  static const maxQuestion = 200, maxNote = 120, maxFriends = 8;
  static const _fresh = Duration(minutes: 3);
  static final _token = RegExp(r'^[0-9a-f]{32}$');
  static String _newId() => NetCrypto.hex(NetCrypto.randomBytes(16));
  static String _tag(String request, String id) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('uplink-intro-v1/$request/$id'))).substring(0, 32);
  static bool _text(Object? s, int limit) =>
      s is String && s.isNotEmpty && s.length <= limit && s.trim() == s && !RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(s);
  static bool _name(String s) => Me.goodUsername(s) && tidyHandle(s) == s;
  static MeError get _gone => MeError('This introduction is no longer available.');

  final _items = <String, Introduction>{};
  // A close can arrive before an ask or offer. Keep just its sender and
  // token until the original expires, including across a restart.
  final _closed = <String, int>{};
  final _stops = <String, int>{};
  String? _owner, _phoneName;
  bool _disposed = false;
  @visibleForTesting
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  String get _store => 'introductions:$_owner';
  bool _freshAt(int at) => at > 0 && now() >= at - 300000 && now() < at + lifetime.inMilliseconds;
  bool _recent(Introduction i) => i._checked > 0 && (now() - i._checked).abs() < _fresh.inMilliseconds;
  String get myName => _b._remote ? _phoneName ?? '' : _b._port.username ?? '';
  bool get available =>
      !_disposed &&
      _owner != null &&
      !_b._moves.retired(_owner!) &&
      _name(myName) &&
      (_b._remote || (_b.me?.id == _owner && (_b._port is! _AppBuddiesPort || (Net.instance.id == _owner && NameWatch.instance?.own == null))));

  List<Introduction> get items => !available
      ? []
      : [
          for (final i in _items.values.toList().reversed)
            if (_freshAt(i.at) && i.mine == myName && !(i.connected && i.role == IntroRole.mutual)) i,
        ];
  int get waiting => items.where((i) => i.needsAnswer).length;
  List<Buddy> get choices {
    final blocked = _b.blocked.map((b) => b.username.toLowerCase()).toSet();
    return [
      for (final b in _b.shownFriends)
        if (!blocked.contains(b.username) && _eligible(b)) b,
    ];
  }

  /// Resolve again when leaving the page. A removed or replaced friend
  /// must not be reached using a stale button.
  Buddy? chatPeer(String id) {
    final i = _items[id];
    if (i == null || !i.connected || i.role == IntroRole.mutual || !available || !_freshAt(i.at) || i.mine != myName) return null;
    final peer = _b.standingFor(i.username);
    if (peer == null || peer.id != i._matchedId) return null;
    return _friend(peer.id, i.username);
  }

  bool _eligible(Buddy b) =>
      b.state == 'yes' &&
      b.id != _owner &&
      !_b._moves.retired(b.id) &&
      _name(b.username) &&
      b.username != myName &&
      !_b.beyond(b) &&
      NameWatch.instance?.changeFor(b.id) == null &&
      Buddies.keyMatches((id: b.id, key: b.key), b.id);

  Buddy? _friend(String id, [String? name]) {
    final b = _b.byId(id);
    if (b == null || (name != null && b.username != name) || !_eligible(b) || _b.blockedFor(b.username) != null) return null;
    return b;
  }

  bool _conflict(Introduction i) =>
      i._tag.isNotEmpty &&
      (i._tag == _tag(i.id, _owner!) ||
          i._tag == _tag(i.id, i.friend) ||
          _b.all.any((b) => _tag(i.id, b.id) == i._tag || b.was.any((id) => _tag(i.id, id) == i._tag)));
  bool _valid(Introduction i) {
    if (!available || i.mine != myName || !_freshAt(i.at)) return false;
    if (i.connected && i.role != IntroRole.mutual) {
      final peer = i._verified;
      return peer != null && _friend(peer.id, peer.username) != null && _b.standingFor(peer.username)?.id == peer.id;
    }
    if (_friend(i.friend, i.friendName) == null) return false;
    if (i.role == IntroRole.mutual) return !i.offered || _friend(i._candidate, i._candidateName) != null;
    return !_conflict(i) && (i._verified == null || !_taken(i._verified!));
  }

  bool _taken(Buddy peer) =>
      peer.username == myName ||
      _b._moves.retired(peer.id) ||
      _b.all.any((b) => b.id == peer.id || b.was.contains(peer.id) || tidyHandle(b.username) == peer.username);

  bool _active(Introduction i) => identical(_items[i.id], i) && _valid(i);

  // Check the underlying install again after asynchronous work. A sign-out,
  // key change or a stale desktop action cannot spend an earlier approval.
  Future<void> _checkOwner([Introduction? i]) async {
    if (!available || await _b._port.me() != _b.me || !available || (i != null && !_active(i))) throw _gone;
  }

  void _load() {
    if (_port == null) return;
    _owner = _b.me!.id;
    var expired = false;
    try {
      final j = jsonDecode(_port!.recall(_store)) as Map;
      _closed.addAll(Map<String, int>.from(j['closed']));
      _stops.addAll(Map<String, int>.from(j['stops']));
      for (final raw in (j['items'] as List).take(64)) {
        final i = Introduction._read(raw);
        if (_freshAt(i.at)) {
          _items[i.id] = i;
        } else {
          expired = true;
        }
      }
    } catch (_) {
      // No state yet, or an unreadable record.
    }
    if (_b._port is _AppBuddiesPort) Me.instance.addListener(_reconcile);
    if (expired) _save();
    _reconcile();
  }

  void _save() {
    if (_owner == null || _disposed) return;
    _port!.remember(
      _store,
      jsonEncode({
        'items': [for (final i in _items.values) i._json(local: true)],
        'closed': _closed,
        'stops': _stops,
      }),
    );
    _b._introductionsChanged();
  }

  void _forget() {
    if (_owner != null) _port?.remember(_store, '');
    _owner = null;
    _items.clear();
    _stops.clear();
    _closed.clear();
    if (!_disposed) _b._introductionsChanged();
  }

  void _dispose() {
    _disposed = true;
    if (_b._port is _AppBuddiesPort) Me.instance.removeListener(_reconcile);
  }

  void _reconcile() {
    if (_owner == null || _disposed || _b._remote) return;
    // The routes can still be starting while the account is read.
    if (_b._port is _AppBuddiesPort && Net.instance.id == null) return;
    final before = _closed.length + _stops.length;
    _closed.removeWhere((_, end) => end <= now());
    _stops.removeWhere((_, end) => end <= now());
    if (before != _closed.length + _stops.length) _save();
    for (final i in _items.values.toList()) {
      if (!_valid(i)) _close(i);
    }
  }

  Future<bool> _send(String to, String op, String id, int at, [Map<String, Object> body = const {}]) async {
    try {
      await _checkOwner();
      final i = _items[id];
      if (_friend(to) == null || !_freshAt(at) || (op != 'stop' && (i == null || !_active(i)))) return false;
      final freshWords = const {'ask', 'offer', 'invite'}.contains(op) && i?._attempts == 1;
      return await _b._port.send(to, _IntroEnvelope({'op': op, 'id': id, 'at': at, ...body}, nobodyWrote: !freshWords));
    } catch (_) {
      return false;
    }
  }

  // Decline and withdrawal have the same quiet result, with no reason or
  // identity relayed. A failed send is retried independently of the UI.
  void _close(Introduction i, {String? from}) {
    if (_items.remove(i.id) == null) return;
    if (_freshAt(i.at)) {
      for (final to in [i.friend, if (i._mayForward) i._candidate]) {
        final k = '$to/${i.id}';
        _closed[k] = i.until;
        if (!i.connected && to != from && _friend(to) != null) _stops[k] = i.until;
      }
    }
    _save();
    unawaited(_flushStops());
  }

  Future<void> _flushStops() async {
    for (final e in _stops.entries.toList()) {
      final parts = e.key.split('/');
      if (_friend(parts.first) == null || await _send(parts.first, 'stop', parts.last, e.value - lifetime.inMilliseconds)) {
        _stops.remove(e.key);
        _save();
      }
    }
  }

  Future<void> ask(String question, Iterable<String> friends) async {
    final ids = friends.toSet(), q = question.trim();
    if (!_text(q, maxQuestion) || ids.isEmpty || ids.length > maxFriends) {
      throw MeError('Enter a question and choose up to $maxFriends friends.');
    }
    if (_b._remote) return _remote('ask', {'q': q, 'ids': ids.toList()});
    await _checkOwner();
    _reconcile();
    if (ids.any((id) => _friend(id) == null) || _items.length + ids.length > 64) throw _gone;
    for (final id in ids) {
      if (_items.values.any((i) => i.role == IntroRole.asker && i.question == q && i.friend == id && !i.connected)) continue;
      final i = Introduction._(_newId(), now(), IntroRole.asker, q, id, _friend(id)!.username, myName);
      _items[i.id] = i;
      _save();
      unawaited(_dispatch(i));
    }
  }

  Future<void> offer(String id, String candidate, String note) async {
    if (_b._remote) return _remote('offer', {'id': id, 'candidate': candidate, 'note': note});
    final i = _items[id];
    if (i == null || i.role != IntroRole.mutual) throw _gone;
    await _checkOwner(i);
    if (i.offered) return;
    final person = _friend(candidate);
    if (person == null || candidate == i.friend || person.username == i.friendName || !_text(note.trim(), maxNote)) throw _gone;
    i._candidate = candidate;
    i._candidateName = person.username;
    i._note = note.trim();
    _save();
    await _dispatch(i);
  }

  Future<void> accept(String id) async {
    if (_b._remote) return _remote('accept', {'id': id});
    final i = _items[id];
    if (i == null || i.role == IntroRole.mutual || !i.offered) throw _gone;
    if (i.approved) return;
    await _checkOwner(i);
    if (!await _port!.allowsIntroduction(_owner!)) throw MeError('Your messaging settings prevent this introduction.');
    await _checkOwner(i);
    final signature = await _port!.sign(_consent(i, _owner!, myName));
    await _checkOwner(i);
    if (i.approved) return;
    i._signatures[_owner!] = base64Encode(signature);
    i._approved = true;
    _save();
    await _dispatch(i);
  }

  Future<void> close(String id) async {
    if (_b._remote) return _remote('close', {'id': id});
    final i = _items[id];
    if (i != null) _close(i);
  }

  // Bind both seats, the exact text being reviewed, and this username to
  // the approval. A mutual friend cannot invent, swap or reuse a yes.
  List<int> _consent(Introduction i, String by, String name) {
    final mutual = i.role == IntroRole.mutual;
    final asking = mutual ? by == i.friend : (i.role == IntroRole.asker) == (by == _owner);
    final other = mutual
        ? _tag(i.id, asking ? i._candidate : i.friend)
        : by == _owner
        ? i._tag
        : _tag(i.id, _owner!);
    return utf8.encode(jsonEncode([kind, i.id, i.at, i.question, i.note, mutual ? _owner : i.friend, asking, by, name, other]));
  }

  bool _checks(Introduction i, Buddy by, Object? signature) {
    if (signature is! String || signature.length != 88) return false;
    try {
      return NetCrypto.verifyOnce(base64Decode(by.key), _consent(i, by.id, by.username), base64Decode(signature));
    } catch (_) {
      return false;
    }
  }

  Future<void> _dispatch(Introduction i, {bool retry = false}) async {
    if (!_active(i)) return;
    // Retry a lost packet soon, then back off while a human takes time
    // to answer. A new action always goes out immediately.
    if (!retry) i._attempts = 0;
    i._retryAfter = now() + Buddies.askEvery.inMilliseconds * (1 << i._attempts.clamp(0, 6));
    i._attempts++;
    if (i.role != IntroRole.mutual) {
      if (i.connected) {
        await _send(i.friend, 'done', i.id, i.at, {'round': i._round});
      } else if (i.approved) {
        await _send(i.friend, 'yes', i.id, i.at, {'sig': i._signatures[_owner]!});
      } else if (!i.offered) {
        await _send(i.friend, 'ask', i.id, i.at, {'q': i.question});
      }
      return;
    }
    if (!i.offered) return;
    // Never forward a question to someone its author has blocked. Ask
    // the originating device to compare one tag against its local list.
    if (!i._mayForward) {
      await _send(i.friend, 'propose', i.id, i.at, {'tag': _tag(i.id, i._candidate)});
      return;
    }
    if (i._signatures.length < 2) {
      // Wait for the guest's local block check before showing the note
      // about them to the asker. Delivery says nothing about consent.
      final to = i._guestReceived ? i.friend : i._candidate;
      final other = i._guestReceived ? i._candidate : i.friend;
      if (!i._signatures.containsKey(to)) {
        await _send(to, i._guestReceived ? 'offer' : 'invite', i.id, i.at, {'q': i.question, 'note': i.note, 'tag': _tag(i.id, other)});
      }
      return;
    }
    if (!i.connected && !_recent(i)) {
      i._round = _newId();
      i._checked = now();
      i._ready.clear();
      _save();
    }
    for (final to in [i.friend, i._candidate]) {
      if (!_active(i) || i._delivered.contains(to)) continue;
      final other = _friend(to == i.friend ? i._candidate : i.friend)!;
      if (i.connected) {
        await _send(to, 'open', i.id, i.at, {'round': i._round});
      } else {
        await _send(to, 'check', i.id, i.at, {'round': i._round, 'key': other.key, 'name': other.username, 'sig': i._signatures[other.id]!});
      }
    }
  }

  /// Piggyback on the ordinary friend request retry timer. No background
  /// directory lookup until this person has explicitly accepted.
  void retry() {
    if (!available || _b._remote) return;
    _reconcile();
    unawaited(_flushStops());
    for (final i in _items.values.toList()) {
      if (i._retryAfter > now() || (i.connected && i.role != IntroRole.mutual)) continue;
      unawaited(_dispatch(i, retry: true));
    }
  }

  void _receive(String from, Map body) {
    if (!available || _b._remote) return;
    final sender = _friend(from);
    final id = body['id'], at = body['at'], op = body['op'];
    if (sender == null || id is! String || !_token.hasMatch(id) || at is! int || !_freshAt(at) || _closed.containsKey('$from/$id')) return;
    final i = _items[id];
    if (i == null) {
      if (op == 'stop' && _closed.length < 512) {
        _closed['$from/$id'] = at + lifetime.inMilliseconds;
        _save();
        return;
      }
      if (op != 'ask' && op != 'invite') return;
      final q = body['q'];
      if (!_text(q, maxQuestion) || _items.length >= 64 || _items.values.where((x) => x.friend == from && !x.connected).length >= 8) return;
      final incoming = Introduction._(id, at, op == 'ask' ? IntroRole.mutual : IntroRole.guest, q, from, sender.username, myName);
      if (op == 'invite' && !_takeOffer(incoming, body)) return;
      if (!_valid(incoming)) {
        if (_closed.length < 512) {
          _closed['$from/$id'] = incoming.until;
          _save();
        }
        return;
      }
      _items[id] = incoming;
      _save();
      if (op == 'invite') unawaited(_send(from, 'received', id, at));
      return;
    }
    if (i.at != at || !_active(i) || (from != i.friend && from != i._candidate)) return;
    if (op == 'stop' && !i.connected) {
      _close(i, from: from);
      return;
    }
    if (op == 'invite' && i.role == IntroRole.guest && !i.connected) {
      unawaited(_send(from, 'received', id, at));
      return;
    }
    if (i.role == IntroRole.mutual) {
      if (!i.offered) return;
      if (!i._mayForward) {
        if (op == 'forward' && from == i.friend && body['tag'] == _tag(id, i._candidate)) {
          i._mayForward = true;
          _save();
          unawaited(_dispatch(i));
        }
        return;
      }
      if (op == 'received' && from == i._candidate && !i._guestReceived) {
        i._guestReceived = true;
        _save();
        unawaited(_dispatch(i));
        return;
      }
      if (op == 'yes' && !i.connected && !i._signatures.containsKey(from) && _checks(i, sender, body['sig'])) {
        final firstReceipt = from == i._candidate && !i._guestReceived;
        if (firstReceipt) i._guestReceived = true;
        i._signatures[from] = body['sig'];
        _save();
        if (firstReceipt || i._signatures.length == 2) unawaited(_dispatch(i));
      }
      if (i._round.isEmpty || body['round'] != i._round) return;
      if (op == 'ready' && !i.connected && _recent(i) && i._signatures.length == 2 && i._ready.add(from) && i._ready.length == 2) {
        i._connected = true;
        _save();
        unawaited(_dispatch(i));
      }
      if (op == 'done' && i.connected && i._delivered.add(from)) {
        if (i._delivered.length == 2) {
          _close(i);
        } else {
          _save();
        }
      }
      return;
    }
    if (op == 'propose' && i.role == IntroRole.asker && !i.offered) {
      final tag = body['tag'];
      if (tag is! String || !_token.hasMatch(tag) || (i._tag.isNotEmpty && tag != i._tag)) return;
      i._tag = tag;
      if (_conflict(i)) {
        _close(i);
      } else {
        _save();
        unawaited(_send(from, 'forward', id, at, {'tag': tag}));
      }
      return;
    }
    if (op == 'offer' && i.role == IntroRole.asker && !i.offered && i._tag == body['tag'] && _takeOffer(i, body)) {
      _save();
      return;
    }
    if (!i.approved) return;
    final round = body['round'];
    if (round is! String || !_token.hasMatch(round)) return;
    if (op == 'check' && !i.connected && !i._checking) unawaited(_prepare(i, round, body));
    if (op == 'open' && round == i._round && i._verified != null) unawaited(_connect(i));
  }

  bool _takeOffer(Introduction i, Map body) {
    final note = body['note'], tag = body['tag'];
    if (body['q'] != i.question || !_text(note, maxNote) || tag is! String || !_token.hasMatch(tag)) return false;
    i._note = note;
    i._tag = tag;
    return true;
  }

  Future<bool> _directory(Buddy peer) async {
    if (!_b._lookups.take()) throw _gone;
    final found = await _b._whoisPlain(peer.username);
    return found != null && found.id == peer.id && found.key == peer.key;
  }

  Future<void> _prepare(Introduction i, String round, Map body) async {
    final name = body['name'], key = body['key'];
    if (key is! String || key.length != 44 || name is! String || !_name(name)) return;
    i._checking = true;
    try {
      final id = NetCrypto.idOf(base64Decode(key));
      final peer = Buddy(id: id, username: name, key: key, at: now(), check: 'ok');
      if (_tag(i.id, id) != i._tag || !_checks(i, peer, body['sig'])) return;
      await _checkOwner(i);
      if (_taken(peer) || !await _directory(peer) || !await _port!.allowsIntroduction(_owner!)) {
        _close(i);
        return;
      }
      await _checkOwner(i);
      if (_taken(peer) || i.connected) return;
      i._verified = peer;
      i._round = round;
      i._checked = now();
      _save();
      // The reply can arrive before the route acknowledges our ready.
      unawaited(_send(i.friend, 'ready', i.id, i.at, {'round': round}));
    } catch (_) {
      // An unreachable directory, exhausted lookup budget or unreadable
      // proof grants nothing. A subsequent check can still succeed.
    } finally {
      i._checking = false;
    }
  }

  Future<void> _connect(Introduction i) async {
    if (i.connected) return _dispatch(i);
    if (i._checking) return;
    i._checking = true;
    try {
      final peer = i._verified!;
      await _checkOwner(i);
      if ((!_recent(i) && !await _directory(peer)) || !await _port!.allowsIntroduction(_owner!)) {
        _close(i);
        return;
      }
      await _checkOwner(i);
      if (_taken(peer)) return;
      // No Buddies.add (it can unblock), no pending friend request, and no
      // full profile in a hello. The normal chat address is now writable.
      i._connected = true;
      i._username = peer.username;
      i._matchedId = peer.id;
      _b._put(peer);
      try {
        await _b._save();
      } catch (_) {
        if (identical(_b.byId(peer.id), peer)) {
          _b.all = _b.all.where((b) => b.id != peer.id).toList();
          i._connected = false;
          _save();
        }
        return;
      }
      if (!_active(i)) return;
      NameWatch.instance?.confirmed(peer.id, peer.username);
      _save();
      await _dispatch(i);
    } catch (_) {
      // Leave the delivery unacknowledged so the mutual can retry.
    } finally {
      i._checking = false;
    }
  }

  // A desktop following a phone gets only the visible rows, never signatures
  // or the other contact's routing key. All decisions run on the phone.
  Map<String, Object>? _forComputer() => available
      ? {
          'owner': _owner!,
          'mine': myName,
          'items': [for (final i in items) i._json()],
        }
      : null;

  void _fromPhone(Object? value) {
    _items.clear();
    _owner = null;
    _phoneName = null;
    if (value is Map) {
      _owner = value['owner'];
      _phoneName = value['mine'];
      for (final j in value['items']) {
        final i = Introduction._read(j);
        _items[i.id] = i;
      }
    }
    _b._introductionsChanged();
  }

  Future<void> _remote(String action, Map<String, Object> data) async {
    await _b._ask({'op': 'introductions', 'action': action, 'owner': _owner, 'mine': myName, ...data});
  }

  Future<void> _onPhone(Map what) async {
    if (!available || what['owner'] != _owner || what['mine'] != myName) throw _gone;
    switch (what['action']) {
      case 'ask':
        await ask(what['q'], List<String>.from(what['ids']));
      case 'offer':
        await offer(what['id'], what['candidate'], what['note']);
      case 'accept':
        await accept(what['id']);
      case 'close':
        await close(what['id']);
      default:
        throw _gone;
    }
  }
}
