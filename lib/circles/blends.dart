/// The app's copy of the blends shown by the core, and links to voice rooms and friends.
part of 'circles.dart';

class CircleBlends {
  CircleBlends._(this._c);
  final Circles _c;
  final _rosters = <String, BlendRoster>{};
  final _notes = <String, List<CircleSystemNote>>{};
  final _speaking = <String, core.BlendSpeaker>{};
  final _places = <String, List<BlendMember>>{};
  Set<String> _outside = {};
  String? _offered;

  @visibleForTesting
  NetSigner? get testSigner => _c.signer;

  /// Blend invites offered to this device and not yet answered, the newest first: a friend's ([sendInvite]) and links
  /// opened from outside the app, until each is taken up by one of this device's circles ([accept]) or dismissed.
  List<BlendOffer> offers = [];

  /// Told when a circle comes into a blend this device may manage, as it does: the frame says so.
  void Function(String seed, String circle, String space)? onCame;

  /// For a test: how an invite is handed to a friend, in place of the network.
  @visibleForTesting
  Future<bool> Function(Buddy friend, Map<String, Object?> body)? sendOverride;

  BlendKeys get keys => BlendKeys.app;

  void _take(core.BlendView view) {
    if (_c._given) return;
    final data = jsonDecode(view.text) as Map;
    _rosters.clear();
    for (final e in (data['r'] as Map).entries) {
      if (BlendRoster.fromJson(e.value) case final list?) _rosters[e.key as String] = list;
    }
    _notes.clear();
    for (final e in (data['n'] as Map).entries) {
      _notes[e.key as String] = [for (final n in e.value as List) ?CircleSystemNote.fromJson(n)];
    }
    offers = [
      for (final o in data['o'] as List)
        if (BlendOffer.fromJson(o) case final it?) it.copyWith(fresh: view.fresh.contains(it.id)),
    ];
    _offered = view.offered;
    _outside = view.outside.toSet();
    _speaking.clear();
    _places.clear();
    for (final s in view.speaking) {
      _speaking[s.seed] = s;
      _places[s.seed] = [for (final m in jsonDecode(s.members) as List) ?BlendMember.fromJson(m)];
    }
    keys.onSettled = (seed) => _c._ask((it) => it.blendSettled(seed));
    keys.show(data['k'], {for (final s in view.speaking) s.seed: s.newestAt});
    for (final s in view.speaking) {
      final c = _c.bySeed(s.circle), space = c?.space(s.seed);
      if (c == null || space == null) continue;
      final channel = c.channelOf(space), room = Voice.instance.heldHangout(channel);
      if (room != null && room.channel.circle != channel.circle) room.updateChannel(channel);
    }
    for (final arrival in view.came) {
      onCame?.call(arrival.seed, arrival.circle, arrival.space);
    }
    _c._tell();
  }

  // --- what a space is in a blend -----------------------------------------------------------------------------------

  /// The circle of this device's that hosts the blend [seed], with its record; null where none does.
  ({Circle circle, CircleSpace space, BlendHost host})? hostOf(String seed) {
    for (final c in _c.all) {
      final s = c.space(seed);
      final h = s?.blendHost;
      if (s != null && h != null) return (circle: c, space: s, host: h);
    }
    return null;
  }

  /// The circles of this device's that are guests in the blend [seed], with their records.
  List<({Circle circle, CircleSpace space, BlendGuest guest})> guestsOf(String seed) => [
        for (final c in _c.all)
          if (c.space(seed) case final s? when s.blendGuest != null) (circle: c, space: s, guest: s.blendGuest!),
      ];

  /// The host circle's owner key for [seed]: whose list to believe. Empty where this device isn't in it.
  String hostOwnerOf(String seed) => hostOf(seed)?.circle.owner ?? guestsOf(seed).firstOrNull?.guest.hostOwner ?? '';

  /// The list this device holds for [seed].
  BlendRoster? rosterOf(String seed) => _rosters[seed];

  /// The circles in the blend [seed], the host first: as the list says, or, on a host device before any list, as its
  /// record does.
  List<BlendMember> membersOf(String seed) => _places[seed] ?? const [];
  bool blended(String seed) => _speaking[seed]?.blended ?? false;

  /// What the blend [seed]'s chat is told of its circles coming and going, oldest first.
  List<CircleSystemNote> notesIn(String seed) => List.unmodifiable(_notes[seed] ?? const <CircleSystemNote>[]);

  // --- which circle this device speaks from --------------------------------------------------------------------------

  /// The circles of this device's that are in the blend [seed], the host first.
  List<Circle> circlesHere(String seed) => [for (final id in _speaking[seed]?.here ?? const <String>[]) ?_c.bySeed(id)];
  Circle? speaksFrom(String seed) => _c.bySeed(_speaking[seed]?.circle ?? '');

  /// [space] as the circle this device speaks from there has it: what its room is held with (Voice.hangoutFor), so the
  /// tag on what is written and the roles that bind it are that circle's, whichever circle's list asked for the room.
  VoiceChannel channelAs(VoiceChannel space) {
    if (!space.blend) return space;
    final from = speaksFrom(space.seed);
    final s = from?.space(space.seed);
    return from == null || s == null ? space : from.channelOf(s);
  }

  /// The blend [seed] is spoken from [c] from now on: chosen beside the composer by someone in more than one of its
  /// circles. Its room, where it is held, turns to that circle.
  void speakFrom(Circle c, String seed) => _c._ask((it) => it.blendSpeak(seed, c.seed));

  /// [space] was opened from its circle's list: in a blend, that is the circle spoken from.
  void cameBy(VoiceChannel space) {
    final c = space.blend ? _c.circleOf(space) : null;
    if (c != null) speakFrom(c, space.seed);
  }

  /// The circle this device speaks from in [space], a blend: the one it came in by ([VoiceChannel.circle]).
  BlendTag? tagFor(VoiceChannel space) {
    final c = _c.circleOf(space);
    final s = c?.space(space.seed);
    if (c == null || s == null) return null;
    if (s.blendHost != null) return BlendTag(id: blendHostId, name: c.name, hue: c.hue);
    final g = s.blendGuest;
    return g == null ? null : BlendTag(id: g.id, name: c.name, hue: c.hue);
  }

  /// How [said] is drawn in the blend [seed]: as the list names its circle where it names it, else as it was said.
  BlendTag shown(String seed, BlendTag said) => membersOf(seed).where((m) => m.id == said.id).firstOrNull?.tag ?? said;

  /// Whether this device's circle was taken out of the blend [seed] (or the blend ended): a list newer than any key
  /// held names no box for it.
  bool outOf(String seed) => _outside.contains(seed);

  // --- changing a blend ---------------------------------------------------------------------------------------------

  /// Makes [seed], a space of [c], a blend: its first key, said in its room. Whoever may manage [c]'s spaces.
  /// Exclusive `human` or `agents` spaces must be changed to `mixed` before becoming a multi-circle blend.
  Future<bool> enable(Circle c, String seed) async {
    if (c.space(seed)?.isBlend ?? true) return false;
    final ok = await _c._change((it, work) => it.circleBlend(work: work, seed: c.seed, space: seed, on: true));
    await _c.settled;
    return ok;
  }

  /// Ends the blend [seed] of [c]: every guest circle taken out (a last list with no box for any), then the space is
  /// [c]'s alone again, sealed as its other spaces are.
  Future<bool> disable(Circle c, String seed) async {
    if (hostOf(seed)?.circle.seed != c.seed) return false;
    final ok = await _c._change((it, work) => it.circleBlend(work: work, seed: c.seed, space: seed, on: false));
    await _c.settled;
    return ok;
  }

  /// An invite for one more circle into the blend [seed] of [c]: a secret made for it, kept in [c]'s record, its box in
  /// the list said at once (so the circle reads the blend as soon as it accepts, whether or not a host admin is about
  /// then). Null where there is no room for more ([blendCirclesMax]) or this device may not.
  ///
  /// [to] says who it is for, as the host's admins will see it among the invites waiting: a friend's name, a circle's,
  /// or nothing for a link.
  Future<BlendInvite?> invite(Circle c, String seed, {String to = ''}) async {
    final (did: _, :said) = await _c._do((it, work) => it.circleBlendInvite(work: work, seed: c.seed, space: seed, to: to));
    await _c.settled;
    return BlendInvite.parse(said);
  }

  /// The invite already made for the circle [id] of the blend [seed], to give again; null where there is none.
  BlendInvite? inviteOf(String seed, String id) {
    final h = hostOf(seed);
    final g = h?.host.byId(id);
    if (h == null || g == null) return null;
    return BlendInvite(seed: seed, secret: g.secret, hostOwner: h.circle.owner, hostName: h.circle.name, hostHue: h.circle.hue, name: h.space.name, kind: h.space.kind, made: g.made);
  }

  /// Takes the circle [id] out of the blend [seed], or its invite back. [unsent]: nobody was ever given that, so it needs
  /// no new key.
  Future<bool> removeCircle(Circle c, String seed, String id, {bool unsent = false}) async {
    if (hostOf(seed)?.host.byId(id) == null) return false;
    final ok = await _c._change((it, work) => it.circleBlendRemove(work: work, seed: c.seed, space: seed, id: id, unsent: unsent));
    await _c.settled;
    return ok;
  }

  /// Sends [friend] an invite of their own into the blend [seed] of [c], in the app: it reaches their device as an offer
  /// ([BlendOffer]) to bring one of their circles in, as a circle's invite reaches it. Gives it back, so the drawer can
  /// call it back by its id; null where they could not be reached, or there was no room left.
  Future<BlendInvite?> sendInvite(Circle c, String seed, Buddy friend) async {
    if (sendOverride == null && Net.instance.byId(friend.id) == null) return null;
    final inv = await invite(c, seed, to: friend.shown);
    if (inv == null) return null;
    final by = Me.instance.shownName.isEmpty ? 'Someone' : Me.instance.shownName;
    if (await _sendTo(friend, {'t': 'blend-invite', 'l': inv.link, 'by': by})) return inv;
    await removeCircle(c, seed, inv.id, unsent: true);
    return null;
  }

  Future<bool> _sendTo(Buddy f, Map<String, Object?> body) async {
    final o = sendOverride;
    if (o != null) return o(f, body);
    final peer = Net.instance.byId(f.id);
    if (peer == null) return false;
    try {
      return (await Net.instance.send(peer, Envelope(kind: 'voice', body: body))).sent;
    } catch (_) {
      return false;
    }
  }

  /// Brings [guest], another circle of this device's whose spaces it may manage, into the blend [seed] that [c] hosts,
  /// at once: the invite made and taken up here, with no code to pass on. False where either circle may not be changed
  /// from here, or there is no room.
  Future<bool> bringIn(Circle c, String seed, Circle guest) async {
    final ok = await _c._change((it, work) => it.blendBring(work: work, circle: c.seed, seed: seed, guest: guest.seed));
    if (ok) Analytics.instance.capture(UsageEvent.circleJoined, {'via': 'blend'});
    return ok;
  }

  /// Invites nobody took up in [blendInviteLasts] are taken back from the blends this device may manage, and a new key
  /// made for each blend that had one: whoever holds a lapsed invite could have read the blend with it.
  ///
  /// [only]: the one blend to look at. A blend's room has to have been heard first (a circle saying it came in, kept by
  /// the hub, makes its invite no longer one), so the sweep that follows a room opening is of that room's blend alone.
  Future<void> sweepLapsed({String? only}) async {
    await _c._core.blendsSweep(only);
    await _c.settled;
  }

  // --- invites offered to this device ----------------------------------------------------------------------------------

  /// The newest offer that came since the app started and wasn't answered: the banner over everything says it.
  BlendOffer? get offerNow => _offered == null ? null : offerOf(_offered!);
  BlendOffer? offerOf(String id) => offers.where((o) => o.id == id).firstOrNull;

  Future<BlendOffer?> offer(String link, {String from = ''}) async {
    final id = await _c._core.blendOffer(link, from);
    if (id == null) return null;
    await _c.settled;
    return offerOf(id);
  }

  void laterOffer(String id) => _c._ask((it) => it.blendAnswer(id, core.InviteAnswer.later));
  void dismissOffer(String id) => _c._ask((it) => it.blendAnswer(id, core.InviteAnswer.dismiss));
  void seenOffer(String id) => _c._ask((it) => it.blendAnswer(id, core.InviteAnswer.seen));

  void _received(Received r) {
    if (r.envelope.kind != 'voice' || r.envelope.body['t'] != 'blend-invite') return;
    final friend = Buddies.instance.byId(r.peer.id);
    _c._ask((it) => it.blendIncoming(friend: friend?.state == 'yes', by: friend?.shown ?? '', envelope: jsonEncode(r.envelope.body)));
  }

  /// Why [guest] can't take [inv] up, in words; null where it can.
  String? whyNot(Circle guest, BlendInvite inv) => switch (core.blendWhy(
    record: _c._now(guest).manifest.said, me: _c.signer?.id ?? '', link: inv.link, now: DateTime.now().millisecondsSinceEpoch,
  )) {
    core.BlendRefusal.lapsed => 'This invite has lapsed. Ask ${inv.hostName} for a new one.',
    core.BlendRefusal.host => '${guest.name} hosts this blend.',
    core.BlendRefusal.joined => '${inv.name} is already in ${guest.name}.',
    core.BlendRefusal.rights => "Only people who can manage ${guest.name}'s spaces can add a blend to it.",
    null => null,
  };

  /// [guest] (whose spaces this device may manage) takes [inv] up: the blend is listed among its spaces, and the host
  /// told it has come in.
  Future<bool> accept(Circle guest, BlendInvite inv, {String? section}) async {
    if (whyNot(guest, inv) != null) return false;
    Analytics.instance.capture(UsageEvent.circleJoined, {'via': 'blend'});
    final ok = await _c._change((it, work) => it.circleBlendJoin(work: work, seed: guest.seed, link: inv.link, grouping: section));
    if (ok) await _c.settled;
    return ok;
  }

  /// [guest] leaves the blend [seed]: the host told (so it makes a new key the circle won't have), and the space taken
  /// out of [guest]'s list.
  Future<bool> leave(Circle guest, String seed) async {
    if (guest.space(seed) case final space?) Voice.instance.hangoutFor(guest.channelOf(space));
    return _c._change((it, work) => it.blendLeave(work: work, circle: guest.seed, seed: seed));
  }

  /// A room on a separate core hands over its words. Rooms on the same core consume them directly.
  Future<void> heard(HangoutRoom room, String from, Map<String, dynamic> m) async {
    final seed = room.channel.seed;
    switch (m['t']) {
      case 'blend':
        await _c._core.blendList(seed, jsonEncode(m['r']));
      case 'blend-hi' || 'blend-bye':
        if (m case {'i': final String id, 'b': final String sealed}) {
          await _c._core.circleBlendHeard(space: seed, id: id, what: '${m['t']}'.substring(6), sealed: sealed);
        }
    }
    await _c.settled;
  }

  void askFor(HangoutRoom room) => _c._ask((it) => it.blendAsk(room.channel.seed));

  void wire(HangoutRoom room) {
    room.onBlend = (from, m) => unawaited(heard(room, from, m));
    room.onBlendKeyMissing = () => askFor(room);
  }

  void opened(HangoutRoom room) {
    if (room.channel.blend) _c._ask((it) => it.blendOpened(room.channel.seed));
  }

  void _clear() {
    _rosters.clear();
    _notes.clear();
    _speaking.clear();
    _places.clear();
    _outside.clear();
    _offered = null;
    offers = [];
    keys.onSettled = null;
    keys.clear();
  }
}
