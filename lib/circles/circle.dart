/// A circle: a group of people with a sidebar of their own spaces.
///
/// **Its identity is one seed**, 32 random bytes, as a space's is (lib/voice/voice.dart): the circle's room on the hub,
/// the token to join it and the key what is said in it is sealed with all come from it, so holding the seed is being
/// in the circle, and the hub sees only that some installs are in some room.
///
/// **What it holds is its manifest** ([CircleManifest]): its name, colour, icon and picture, and its list of spaces,
/// each with the space's own seed, name, kind, place and section. It is numbered and signed by the circle's owner (the
/// install that made it), or by an admin the owner granted, as a space's roster is (lib/voice/roles.dart), so anyone
/// may pass it on and only the owner and their admins can change it. Members keep the highest-numbered one that checks
/// out (lib/circles/circles.dart gossips it in the circle's room).
///
/// Each space of a circle is an ordinary space ([VoiceChannel]) whose owner is the circle's owner: its chat, its roles
/// and its call (a voice one's) are what any space has.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../agents/agent.dart';
import '../invites/link_relay.dart';
import '../voice/voice.dart';
import 'paid_circle.dart';

/// The colours a circle may wear: the app's own hues (lib/kit/settings_css.dart `data-hue`), which every look in
/// lib/appearance/looks.dart settles into its own page.
const circleHues = ['blue', 'purple', 'coral', 'green', 'amber', 'indigo', 'orange', 'cyan', 'rose', 'mint', 'magenta', 'slate'];

/// The largest picture a manifest carries, as base64: small enough that the manifest still fits one packet on the hub
/// (64 KB) and one invite.
const circlePictureMax = 24000;

/// The largest banner a manifest carries, as base64: a wide picture behind the top of the circle's sidebar, small
/// enough that it and a picture still go round in one packet.
const circleBannerMax = 26000;

/// What a circle's roles can give: changing the circle itself, its spaces and
/// its roles, inviting, and writing, talking and sharing files in its spaces. Kept by a letter each in the manifest.
enum CirclePerm {
  circle('c', 'Change the circle', 'Its name, picture, colour and icon'),
  spaces('s', 'Manage spaces', 'Add, rename, change, arrange and delete spaces'),
  roles('r', 'Manage roles', 'Make and change roles, and give them to people'),
  invite('i', 'Invite people', 'Bring people in, and see the invite link'),
  write('w', 'Write', 'Send messages in chat spaces'),
  voice('v', 'Talk', 'Join voice spaces and talk'),
  files('f', 'Share files', 'Add files in files spaces'),

  /// Mention @Claude for an answer, where the circle has Claude on (lib/circles/claude.dart). A build from before
  /// doesn't know the letter and keeps it as it came.
  claude('a', 'Ask Claude', 'Mention @Claude in chat for an answer, where the circle has Claude'),
  codex('x', 'Ask Codex', 'Mention @Codex in chat for an answer, where the circle has Codex'),

  /// Allow a member's delegated agents to write in mixed and agents-only spaces (lib/agents/agent.dart).
  delegate('d', 'Use delegated agents', 'Let your delegated agents write in mixed and agents-only spaces');

  const CirclePerm(this.wire, this.label, this.blurb);

  /// Its letter in the manifest, then its name and the line under it in the role editor.
  final String wire;
  final String label;
  final String blurb;

  /// Those that change the circle's manifest: whoever has one must be able to sign it, so a role with one also makes its
  /// holder an admin the owner granted (what every version of the app checks a manifest by).
  bool get signs => core.circleNeedsSignature(1 << index);

  /// As the core counts them: bits, each by its place here.
  static Set<CirclePerm> ofBits(int bits) => Set.of(_decoded[bits & ((1 << values.length) - 1)] ??= core.circleRightList(bits & ((1 << values.length) - 1)).map((p) => values[p.index]).toList(growable: false));
  static final _decoded = <int, List<CirclePerm>>{};
  static int bitsOf(Iterable<CirclePerm> perms) => core.circleRightBits([for (final p in perms) core.CircleRight.values[p.index]]);

  /// How the role editor groups them, as Discord's role page does: the circle's own, then each kind of space's.
  static const groups = [
    ('General', [circle, spaces, roles, invite]),
    ('Text', [write, claude, codex, delegate]),
    ('Voice', [voice]),
    ('Files', [files]),
  ];

  /// What a space of [kind] can be told otherwise than the circle says, per role ([CircleOverride]): writing in a
  /// chat space, talking in a voice space, adding files in a files space, and
  /// inviting in every one; and writing in the chat a voice or files space has beside it, and adding a file to a chat
  /// space's messages (lib/ui/spaces/space_chat_files.dart asks for both).
  /// Never one that [signs]: whoever may change the circle can sign a manifest without the override anyway.
  static List<CirclePerm> inSpace(SpaceKind kind) => _menus[kind] ??= List.unmodifiable(
    core.circleRightsMenu(core.SpaceKind.values.byName(kind.name)).map((p) => values[p.index]),
  );
  static final _menus = <SpaceKind, List<CirclePerm>>{};

  /// Letters for [perms], in the enum's order: how roles and overrides write a set.
  static String lettersOf(Set<CirclePerm> perms) => core.circleLetters(bitsOf(perms));
}

/// One of a space's three answers for a permission, for one role (Discord's channel overrides): taken away, as the
/// circle says, or given.
enum PermOverride {
  deny('Deny'),
  inherit('As the circle says'),
  allow('Allow');

  const PermOverride(this.label);
  final String label;
}

/// What a space says of one role (or of everyone) otherwise than the circle does: the permissions it gives there and
/// those it takes away. Written as `allow/deny` in letters ("w/f": may write, may not add files), so a circle of
/// many spaces and roles still fits its packet.
@immutable
class CircleOverride {
  const CircleOverride({this.allow = const {}, this.deny = const {}});
  final Set<CirclePerm> allow;
  final Set<CirclePerm> deny;

  static const none = CircleOverride();

  bool get isEmpty => allow.isEmpty && deny.isEmpty;

  /// Its answer for [p]: a permission written both ways is denied, as a reader can't tell which was meant.
  PermOverride of(CirclePerm p) => switch (core.circleOverrideChoice(
    allow: CirclePerm.bitsOf(allow), deny: CirclePerm.bitsOf(deny), right: core.CircleRight.values[p.index],
  )) {
    true => PermOverride.allow,
    false => PermOverride.deny,
    null => PermOverride.inherit,
  };

  String toWire() => core.circleExceptionText(CirclePerm.bitsOf(allow), CirclePerm.bitsOf(deny));

  @override
  bool operator ==(Object other) => other is CircleOverride && setEquals(other.allow, allow) && setEquals(other.deny, deny);

  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(allow), Object.hashAllUnordered(deny));
}

/// A role's hue where it gives its people's names no colour (Discord's default): any other build reads it as blue,
/// which it only writes back if it changes that role.
const circleRoleNoHue = 'none';

/// A role in a circle: its name and colour, and what it gives.
@immutable
class CircleRole {
  const CircleRole({required this.id, required this.name, this.hue = 'blue', this.perms = const {}});

  /// A new role, with a random id of its own.
  factory CircleRole.make(String name, {String hue = 'blue', Set<CirclePerm> perms = const {}}) => CircleRole(id: NetCrypto.hex(NetCrypto.randomBytes(6)), name: name, hue: hue, perms: perms);

  final String id;
  final String name;
  final String hue;
  final Set<CirclePerm> perms;

  /// Whether it gives anything that changes the circle's record ([CirclePerm.signs]): its holders need the owner's word,
  /// which only the owner gives.
  bool get signs => core.circleNeedsSignature(CirclePerm.bitsOf(perms));

  CircleRole copyWith({String? name, String? hue, Set<CirclePerm>? perms}) => CircleRole(id: id, name: name ?? this.name, hue: hue ?? this.hue, perms: perms ?? this.perms);

  core.NewCircleRole get _wire => (id: id, name: name, hue: hue, rights: CirclePerm.bitsOf(perms));
  Map<String, Object?> toJson() => jsonDecode(core.circleRoleText(_wire)) as Map<String, Object?>;

  @override
  bool operator ==(Object other) => other is CircleRole && other.id == id && other.name == name && other.hue == hue && setEquals(other.perms, perms);

  @override
  int get hashCode => Object.hash(id, name, hue, Object.hashAllUnordered(perms));
}

/// At most this many roles in a circle.
const circleRolesMax = 30;

/// One space in a circle's list: its seed, name, kind and place, and what the core reads out of the rest of it ([said]).
@immutable
class CircleSpace {
  const CircleSpace({required this.seed, required this.name, this.kind = SpaceKind.voice, this.order = 0, this.section, Map<String, Object?> extra = const {}}) : _extra = extra;

  /// A new space, with a seed of its own.
  factory CircleSpace.make(String name, {SpaceKind kind = SpaceKind.voice, int order = 0, String? section, Map<String, Object?> extra = const {}}) =>
      CircleSpace(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: name, kind: kind, order: order, section: section, extra: extra);

  /// The space's own seed (32 bytes in hex), as any space's: its rooms and key come from it.
  final String seed;
  final String name;
  final SpaceKind kind;

  /// Its place in the circle, lowest first.
  final int order;

  /// The grouping it is listed under; null for none.
  final String? section;

  /// All else its circle's record says of it, by the short names it has there.
  Map<String, Object?> get extra => _extra;
  final Map<String, Object?> _extra;

  core.CircleSpace get said => CircleManifest(owner: '', name: name, spaces: [this])._record.spaces.single;

  bool get readOnly => said.readOnly;
  bool get adminsOnly => said.adminsOnly;

  /// How many seconds lie between two messages of one person; 0 where nothing holds them.
  int get slow => said.slow;

  /// When it was opened to the web (ms since 1970), 0 once it was closed, and null where it never was.
  int? get web => said.web;
  bool get webOpen => said.webOpen;

  /// Whether it is one that can be open to the web.
  bool get webMay => said.mayBeOnWeb;

  /// Who writes there: people, agents or both.
  SpaceAgentMode get agentMode => SpaceAgentMode.values[said.writers.index];

  /// Whether a newer version made it, of a kind this one doesn't know. It is shown as a chat.
  bool get isOdd => said.odd;

  String get _text => core.circleSpaceText(
    (seed: seed, name: name, kind: core.SpaceKind.values.byName(kind.name), grouping: section, rest: jsonEncode(extra)),
    order,
  );

  Map<String, Object> toJson() => (jsonDecode(_text) as Map).cast<String, Object>();

  @override
  bool operator ==(Object other) => other is CircleSpace && other.seed == seed && other.name == name && other.kind == kind && other.order == order && other.section == section;

  @override
  int get hashCode => Object.hash(seed, name, kind, order, section);
}

class _SaidSpace extends CircleSpace {
  _SaidSpace(this.said, int order) : super(seed: said.seed, name: said.name, kind: SpaceKind.values.byName(said.kind.name), order: order, section: said.grouping);

  @override
  final core.CircleSpace said;

  @override
  late final Map<String, Object?> extra = jsonDecode(said.rest) as Map<String, Object?>;
}

/// What a circle says of itself: its look, its spaces, and what people may do. Everything is as the core read it
/// (native/core/src/circles/record.rs): of a circle this device is in, or of a record that was written by hand.
@immutable
class CircleManifest {
  CircleManifest._(this._record, this._pictures, this._me) : said = _record.said;

  /// A record as it is said to others; null where it is none. [me]: whom it is shown to.
  static CircleManifest? read(String said, {String me = ''}) => switch (core.circleRead(seed: '', owner: '', record: said, me: me)) {
        core.CircleShown(:final record?, :final pictures?) => CircleManifest._(record, pictures, me),
        _ => null,
      };

  /// One written by hand: of a circle whose name alone is known, or in a test.
  factory CircleManifest({
    required String owner,
    required String name,
    int version = 0,
    String hue = 'indigo',
    String icon = 'users',
    String? picture,
    List<CircleSpace> spaces = const [],
    Map<String, String> adminGrants = const {},
    int grantsVersion = 0,
    String? grantsSig,
    Map<String, Object?> extra = const {},
    String? by,
    String? byKey,
    String? sig,
  }) {
    return read(core.circleDraft((
      owner: owner, name: name, version: version, hue: hue, icon: icon, picture: picture,
      spaces: [for (final s in spaces) s._text],
      admins: [for (final e in adminGrants.entries) (id: e.key, grant: e.value)],
      generation: grantsVersion, grants: grantsSig, rest: jsonEncode(extra), by: by, key: byKey, signature: sig,
    )))!;
  }

  final core.CircleRecord _record;
  final core.CirclePictures _pictures;
  final String _me;

  /// The record itself, as it is said to others.
  final String said;

  /// The JSON in it that was signed.
  String get body => core.circleRecordBody(said)!;

  /// The same as [who] sees it: what they may do to others is another.
  CircleManifest shownTo(String who) => who == _me ? this : (_others[who] ??= read(said, me: who)!);
  late final Map<String, CircleManifest> _others = {};

  /// The key of its owner in hex, and their id.
  String get owner => _record.key;
  String get ownerId => _record.owner;

  /// Its number, which goes up with each change, and the id of whoever signed it.
  int get version => _record.version;
  String? get by => _record.by.isEmpty ? null : _record.by;

  /// Whether it has come: of a circle joined by a link only the name is known before.
  bool get isSigned => _record.signed;
  int? get spaceCount => _record.spaceCount;
  bool moderates(String id) => _stand(id).moderates;

  String get name => _record.name;

  /// One of [circleHues].
  String get hue => _record.hue;

  /// The name of its icon among those a circle may wear (lib/ui/circles/circle_face.dart).
  String get icon => _record.icon;

  /// Its picture and its banner, small and in base64, and where each whole one is.
  String? get picture => _pictures.picture;
  String? get banner => _pictures.banner;
  late final Map<String, Object?>? pictureFile = _map(_pictures.pictureFile);
  late final Map<String, Object?>? bannerFile = _map(_pictures.bannerFile);

  static Map<String, Object?>? _map(String? json) => json == null ? null : jsonDecode(json) as Map<String, Object?>;

  /// As they are listed.
  late final List<CircleSpace> spaces = List.unmodifiable([for (final (i, s) in _record.spaces.indexed) _SaidSpace(s, i)]);
  List<String> get groupings => _record.groupings;

  // Who may do what.

  /// The highest first.
  late final List<CircleRole> roles = List.unmodifiable([
    for (final r in _record.roles) CircleRole(id: r.id, name: r.name, hue: r.hue, perms: CirclePerm.ofBits(r.rights)),
  ]);

  /// What someone is given who has no role.
  late final Set<CirclePerm> everyone = Set.unmodifiable(CirclePerm.ofBits(_record.everyone));

  /// How [everyone] is named where a role is meant.
  static const everyoneId = '@';

  late final Map<String, core.CircleStand> _stands = {
    for (final s in _record.stands)
      for (final id in s.ids) id: s,
  };
  core.CircleStand _stand(String id) => id.isEmpty ? _record.anonymous : _stands[id] ?? _record.rest;

  /// Everyone it says anything of.
  Iterable<String> get named => _stands.keys;

  /// Whether [id] may change it: its owner, and those the owner made admins.
  bool canSign(String id) => _stand(id).admin;

  /// Whether the owner made [id] an admin.
  bool granted(String id) => _stand(id).granted;

  /// All of those.
  List<String> get admins => _record.admins;

  late final _spaceIndex = {for (final (i, space) in _record.spaces.indexed) space.seed: i};
  Set<CirclePerm> permsOf(String id) => CirclePerm.ofBits(_stand(id).rights);
  int spaceRights(String id, String space) {
    final person = _stand(id);
    final at = _spaceIndex[space];
    return at == null ? person.rights : person.inSpaces[at];
  }
  Set<CirclePerm> permsIn(String id, String space) => CirclePerm.ofBits(spaceRights(id, space));

  /// What [id] was given in [space] by name.
  Set<CirclePerm> directAccess(String id, CircleSpace space) {
    final at = _spaceIndex[space.seed];
    return at == null ? const {} : CirclePerm.ofBits(_stand(id).direct[at]);
  }

  late final _roles = {for (final r in roles) r.id: r};
  List<CircleRole> rolesOf(String id) => [for (final key in _stand(id).roles) ?_roles[key]];

  /// The roles of everyone who has any.
  late final Map<String, List<String>> roleAssignments = Map.unmodifiable({
    for (final e in _stands.entries)
      if (e.value.roles.isNotEmpty) e.key: e.value.roles,
  });

  late final _roleState = <String, core.CircleRoleState>{
    for (final r in _record.roles.reversed) r.id: (holders: r.holders, mine: r.mine),
  };
  core.CircleRoleState _roleOf(String id) => core.circleRoleState(_roleState[id], _record.mayCreateRole);
  int holdersOf(String role) => _roleOf(role).holders;

  /// Where [id] stands: the less the higher.
  int rankOf(String id) => _stand(id).rank;

  /// The colour of the name of [id], that of their highest role with one.
  String? nameHueOf(String id) => _stand(id).hue;

  /// Whether [by] may put [id] out, and change what [id] may do: from the short menu only where [quickly].
  bool mayRemove(String by, String id) => shownTo(by)._stand(id).removable;
  bool mayEdit(String by, String id, {bool quickly = false}) {
    final stand = shownTo(by)._stand(id);
    return quickly ? stand.quickly : stand.editable;
  }

  /// Whether [by] may change a role and give it. One that is not there yet is new, and may be made by whoever manages any.
  bool mayManageRole(String by, String role) => shownTo(by)._roleOf(role).mine;

  /// What a space changes for a role, or for [everyoneId].
  late final Map<String, Map<String, CircleOverride>> overrides = {
    for (final s in _record.spaces)
      if (s.exceptions.isNotEmpty) s.seed: {for (final e in s.exceptions) e.role: CircleOverride(allow: CirclePerm.ofBits(e.allow), deny: CirclePerm.ofBits(e.deny))},
  };
  CircleOverride overrideOf(String space, String role) => overrides[space]?[role] ?? CircleOverride.none;

  /// Those who are banned, and those who are out until they come in again, by when they were put out.
  late final Set<String> removed = Set.unmodifiable(_record.banned);
  late final Map<String, int> kicked = Map.unmodifiable({for (final k in _record.kicked) k.id: k.at});

  // The rest.

  /// The word it is found by.
  String? get inviteWord => _record.word;

  /// What who comes in is told, and the spaces where they land, where they are greeted, and where the circle's news is.
  String get welcomeText => _record.welcome;
  String? get welcomeSpace => _record.welcomeSpace;
  String? get greetSpace => _record.greetSpace;
  String? get systemSpace => _record.systemSpace;

  /// What its owner asks for being in it, whether anything is asked at all, and whether that can't be made out here.
  late final CirclePay? pay = payBroken ? null : CirclePay.read(_record.pay ?? '');
  bool get asksPay => _record.pay != null;
  bool get payBroken => _record.payBroken;

  /// Those let in for nothing.
  late final Set<String> comped = Set.unmodifiable(_record.comped);

  /// What the owner and their admins set of each plugin, and whether it is on.
  late final Map<String, Map<String, Object?>> plugins = Map.unmodifiable({for (final p in _record.plugins) p.id: Map<String, Object?>.unmodifiable(_map(p.choices)!)});
  Map<String, Object?>? pluginOf(String id) => plugins[id];
  late final _pluginState = {for (final p in _record.plugins.reversed) p.id: p.on};
  bool? pluginOn(String id) => _pluginState[id];

  /// The rules of its automod, as they are kept.
  late final Map<String, Object?>? automod = _map(_record.automod);

  /// What a record made by hand says of its roles, beside [extra]: who has which, what everyone may do, and what each
  /// space changes of that.
  static Map<String, Object?> roleWords({
    List<CircleRole>? roles,
    Map<String, List<String>>? assignments,
    Set<CirclePerm>? everyone,
    Map<String, Map<String, CircleOverride>>? overrides,
  }) => jsonDecode(core.circleRoleWords(
    roles: roles?.map((r) => r._wire).toList(),
    assignments: assignments?.entries.map((e) => (id: e.key, roles: e.value)).toList(),
    everyone: everyone == null ? null : CirclePerm.bitsOf(everyone),
    overrides: overrides?.entries.map((s) => (
      seed: s.key,
      changes: [for (final e in s.value.entries) (id: e.key, allow: CirclePerm.bitsOf(e.value.allow), deny: CirclePerm.bitsOf(e.value.deny))],
    )).toList(),
  )) as Map<String, Object?>;
}

/// A circle as this device holds it.
@immutable
class Circle {
  /// One made by hand: of a link, or in a test.
  Circle({required this.seed, required this.owner, required this.manifest, this.mine = false}) : _shown = null;

  Circle._(this.seed, core.CircleLine line, this.manifest) : owner = line.owner, mine = line.mine, _shown = line;

  /// Everything of a circle that the core shows, to [me].
  factory Circle.shown(core.CircleShown it, String me) => Circle._(it.seed, it.line!, CircleManifest._(it.record!, it.pictures!, me));

  /// The same with what changed of it.
  Circle withShown(core.CircleShown it, String me) {
    final m = it.record == null && it.pictures == null ? manifest : CircleManifest._(it.record ?? manifest._record, it.pictures ?? manifest._pictures, me);
    return Circle._(seed, it.line ?? line, m);
  }

  /// 32 random bytes in hex, which its room and its link come from.
  final String seed;

  /// The key of its owner in hex; empty where the link it was joined by names none.
  final String owner;
  final CircleManifest manifest;

  /// It was made by this identity.
  final bool mine;

  /// What is so of it on this device; of one made by hand, what its seed comes to.
  late final core.CircleLine line = _shown ?? core.circleRead(seed: seed, owner: owner, record: manifest.said, me: '')!.line!;
  final core.CircleLine? _shown;

  String get name => manifest.name;
  String get hue => manifest.hue;
  String get icon => manifest.icon;
  String? get picture => manifest.picture;
  Map<String, Object?>? get pictureFile => manifest.pictureFile;
  String? get banner => manifest.banner;
  String? get inviteWord => manifest.inviteWord;

  /// Only its link is known yet.
  bool get awaitingManifest => manifest._record.awaiting;

  /// As they are listed.
  List<CircleSpace> get spaces => manifest.spaces;
  List<String> get groupings => manifest.groupings;
  late final _spaceBySeed = {for (final s in spaces.reversed) s.seed: s};
  CircleSpace? space(String seed) => _spaceBySeed[seed];

  CircleSpace? spaceNow(String seed) => space(seed) ?? _previous[seed];
  late final _previous = {for (final space in spaces) for (final seed in space.said.previous) seed: space};

  /// Its own room on the relay, where its record goes round.
  String get room => line.room;

  /// What its spaces' chats are, as any space's.
  late final List<VoiceChannel> channels = List.unmodifiable([for (final s in spaces) channelOf(s)]);
  VoiceChannel channelOf(CircleSpace space) {
    final said = (this.space(space.seed) ?? space).said;
    return VoiceChannel(seed: space.seed, name: space.name, kind: space.kind, owner: said.owner.isEmpty ? owner : said.owner, circle: seed, blend: said.blend, adminsOnlyBy: said.adminsBy, web: said.web);
  }

  /// Where its whole pictures are kept.
  VoiceChannel get bannerChannel => VoiceChannel(seed: seed, name: name, kind: SpaceKind.files, owner: owner, circle: seed);

  /// The link that brings whoever opens it into the circle.
  String get link => LinkRelay.mark(line.link);

  /// The circle a link is to, or what stands after its `#`; null where it is no such link.
  static Circle? fromLink(String link) => switch (core.circleOfLink(link)) {
        final it? => Circle(seed: it.seed, owner: it.owner, manifest: CircleManifest(owner: it.owner, name: it.name, hue: it.hue)),
        _ => null,
      };

  /// As it is kept, and handed to the account's other devices.
  Map<String, Object?> toJson() => jsonDecode(core.circleAsKept(seed: seed, owner: owner, record: manifest.said, mine: mine)!) as Map<String, Object?>;
}
