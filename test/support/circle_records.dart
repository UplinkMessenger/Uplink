/// Circles written and signed by hand, as another build of the app or a hostile one may, for what is then read of them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, NetSigner;
import 'package:ghost_messaging/net/move_statement.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';

import 'vouch_world.dart';

/// A circle as it is kept and given to another device.
Circle? circleOf(Object? j) {
  if (j is! Map || CircleManifest.read(jsonEncode(j['m'])) == null) return null;
  return Circle(seed: j['s'] as String, owner: j['o'] as String, manifest: CircleManifest.read(jsonEncode(j['m']))!, mine: j['mine'] == 1);
}

CircleManifest? recordOf(Object? j) => CircleManifest.read(jsonEncode(j));

/// What the owner signs to make [id] an admin, as builds before a list of them had a number did; and what they sign for
/// a list of admins.
/// What a whole picture says of the small one that stands in for it: a few bytes of its hash.
String markOf(String picture) => NetCrypto.hex(NetCrypto.sha256(utf8.encode(picture)).sublist(0, 6));

/// A space as it is read from a circle's record.
CircleSpace spaceOf(Object? json) => recordOf({'b': jsonEncode({'o': '', 'v': 1, 'n': 'Circle', 'sp': [json]})})!.spaces.single;

List<int> grantMessage(String owner, String id) => utf8.encode('ghost-circle admin|$owner|$id');
List<int> grantsMessage(String owner, int number, Map<String, String> grants) => utf8.encode('ghost-circle grants|$owner|$number|${jsonEncode(_sorted(grants))}');

Map<String, V> _sorted<V>(Map<String, V> all) => Map.fromEntries(all.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));

extension CircleByHand on Circle {
  List<int> get _seed => NetCrypto.unhex(seed);
  String get token => NetCrypto.hex(NetCrypto.derive(_seed, 'circle token'));
  Uint8List get key => NetCrypto.derive(_seed, 'circle key');
  Circle copyWith({CircleManifest? manifest, bool? mine}) => Circle(seed: seed, owner: owner, manifest: manifest ?? this.manifest, mine: mine ?? this.mine);
}

extension SpaceByHand on CircleSpace {
  CircleSpace copyWith({String? name, SpaceKind? kind, int? order, String? section, Map<String, Object?>? extra}) =>
      CircleSpace(seed: seed, name: name ?? this.name, kind: kind ?? this.kind, order: order ?? this.order, section: section ?? this.section, extra: extra ?? this.extra);
  CircleSpace withBlendHost(BlendHost? host) => copyWith(extra: {for (final e in extra.entries) if (e.key != 'bl') e.key: e.value, 'bl': ?host?.toJson()});
  CircleSpace withBlendGuest(BlendGuest? guest) => copyWith(extra: {for (final e in extra.entries) if (e.key != 'bg') e.key: e.value, 'bg': ?guest?.toJson()});
}

/// The fields of a record, and those of the record that comes after it.
extension RecordByHand on CircleManifest {
  static const _own = {'o', 'v', 'n', 'h', 'i', 'p', 'sp', 'g', 'gv', 'gs'};
  Map<String, Object?> get _body => jsonDecode(body) as Map<String, Object?>;

  Map<String, Object?> toJson() => jsonDecode(said) as Map<String, Object?>;
  Map<String, Object?> get extra => _body..removeWhere((key, _) => _own.contains(key));
  Map<String, String> get adminGrants => (_body['g'] as Map? ?? const {}).cast<String, String>();
  int get grantsVersion => _body['gv'] as int? ?? 0;
  String? get grantsSig => _body['gs'] as String?;

  CircleManifest next({
    String? name,
    String? hue,
    String? icon,
    String? picture,
    List<CircleSpace>? spaces,
    Map<String, String>? adminGrants,
    int? grantsVersion,
    String? grantsSig,
    bool restart = false,
    Map<String, Object?>? extra,
  }) => CircleManifest(
    owner: owner,
    version: restart ? 1 : version + 1,
    name: name ?? this.name,
    hue: hue ?? this.hue,
    icon: icon ?? this.icon,
    picture: picture ?? this.picture,
    spaces: spaces ?? this.spaces,
    adminGrants: adminGrants ?? this.adminGrants,
    grantsVersion: grantsVersion ?? this.grantsVersion,
    grantsSig: grantsVersion == null ? this.grantsSig : grantsSig,
    extra: extra ?? this.extra,
  );

  Future<CircleManifest> signedBy(String id, Uint8List publicKey, Future<Uint8List> Function(List<int>) sign) async {
    final key = NetCrypto.hex(publicKey), words = body;
    final sig = await sign(utf8.encode('ghost-circle manifest|$words|$id|$key'));
    return CircleManifest.read(jsonEncode({'b': words, 'by': id, 'k': key, 's': NetCrypto.hex(sig)}))!;
  }

  Map<String, Object?> _with(String key, Object? value) => {for (final e in extra.entries) if (e.key != key) e.key: e.value, key: ?value};

  Map<String, Object?> withRoles({List<CircleRole>? roles, Map<String, List<String>>? assignments, Set<CirclePerm>? everyone}) =>
      {...extra, ...CircleManifest.roleWords(roles: roles, assignments: assignments, everyone: everyone)};
  Map<String, Object?> withOverrides(Map<String, Map<String, CircleOverride>> all) => {..._with('po', null), ...CircleManifest.roleWords(overrides: all)};
  Map<String, Object?> withPlugin(String id, {required bool on, Map<String, Object?> choices = const {}}) =>
      _with('pl', _sorted({...plugins, id: {...?plugins[id], ...choices, 'on': on}}));
  Map<String, Object?> withKicked(String id, int at) => _with('kk', _sorted({...?extra['kk'] as Map<String, Object?>?, id: at}));
  Map<String, Object?> withRemoved(String id, {bool back = false}) => _with('rm', [...removed.difference({if (back) id}), if (!back) id]..sort());
  Map<String, Object?> withComped(String id) => _with('pc', [...comped, id]..sort());
  Map<String, Object?> withPay(CirclePay? pay) => _with('pay', pay == null ? null : jsonDecode(pay.text));
  Map<String, Object?> withWelcome({required String text, required String? space}) => _with('wl', {if (text.isNotEmpty) 't': text, 's': ?space});
  Map<String, Object?> withGreetSpace(String? space) => _with('gr', space ?? 'none');
  Map<String, Object?> withSystemSpace(String? space) => _with('sy', space);
}

extension PayByHand on CirclePay {
  /// These terms as a circle's [owner] signs them.
  CirclePay signedBy(NetKeys owner) =>
      CirclePay.read(jsonEncode({...jsonDecode(text) as Map, 'g': NetCrypto.hex(NetCrypto.sign(owner, utf8.encode('Uplink circle pay $text')))}))!;
}

/// A blend's record with a new key, and a circle's place in it that waits to be taken up.
BlendHost newBlend([List<BlendCircle> circles = const []]) => BlendHost(epoch: 1, key: NetCrypto.hex(NetCrypto.randomBytes(32)), circles: circles);
BlendCircle blendPlace({String name = '', String hue = 'indigo', int joined = 0, List<String> mods = const [], int made = 0, String to = ''}) =>
    BlendCircle(secret: NetCrypto.hex(NetCrypto.randomBytes(32)), name: name, hue: hue, joined: joined, mods: mods, made: made, to: to);

/// The words by which [now] says that they were another in a circle: the other's key signs them.
List<int> wasMessage(String seed, String now) => utf8.encode('ghost-circle was|$seed|$now');

/// A circle's room for whoever has its link: what they say there, and what they hear that its link alone opens.
class RoomByHand {
  RoomByHand(this.circle, this.route);
  final Circle circle;
  final VoiceRoute route;
  final heard = <Map<String, Object?>>[];
  StreamSubscription<Object?>? _packets;

  Future<void> open() async {
    _packets = route.packets.where((p) => p.room == circle.room).listen((p) {
      if (NetCrypto.open(circle.key, p.bytes) case final clear?) heard.add(jsonDecode(utf8.decode(clear)) as Map<String, Object?>);
    });
    await route.join(circle.room, circle.token);
  }

  void say(Map<String, Object?> what, {bool keep = false}) {
    final sealed = NetCrypto.seal(circle.key, utf8.encode(jsonEncode(what))), route = this.route;
    keep && route is HubVoiceRoute ? route.sendKept(circle.room, sealed) : route.send(circle.room, sealed);
  }

  void sayRecord(CircleManifest m) => say({'t': 'circle', 'm': m.toJson()}, keep: true);
  void sayJoined(String name, int at) => say({'t': 'joined', 'n': name, 'at': at}, keep: true);

  /// The circle as the others there say it: the newest record that is signed by whoever may change it. They are listened
  /// to for [listen] after the first that answers.
  Future<Circle> read({Duration listen = const Duration(seconds: 5)}) async {
    say({'t': 'sync?', 'v': 0, 'gv': 0, 'o': circle.owner, 'ke': 0});
    Iterable<Map<String, Object?>> records() => heard.where((what) => what['t'] == 'circle');
    for (var i = 0; i < 120 && records().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await Future<void>.delayed(listen);
    final reader = Circles.forTest(signer: KeysSigner(NetKeys.generate())), held = await reader.join(circle);
    for (final what in records()) {
      await reader.heard(held, route.me, what);
    }
    await reader.settled;
    return reader.bySeed(circle.seed) ?? circle;
  }

  Future<void> close() async {
    route.leave(circle.room);
    await _packets?.cancel();
  }
}

extension CirclesByHand on Circles {
  /// [from] says this in the circle's room, under the key that its link gives.
  Future<void> heard(Circle c, String from, Map<String, Object?> what) =>
      running.circleHeard(seed: c.seed, from: from, sealed: NetCrypto.seal(c.key, utf8.encode(jsonEncode(what))));
  Future<void> heardJoined(Circle c, String id, String name, int at) => heard(c, id, {'t': 'joined', 'n': name, 'at': at});

  /// [id] shows that it once had the key [old].
  Future<void> heardWas(Circle c, NetSigner old, String id, {MoveStatement? move}) async =>
      heard(c, id, {'t': 'was', 'mv': ?move?.toJson(), 'k': NetCrypto.hex(old.publicKey), 'sig': NetCrypto.hex(await old.sign(wasMessage(c.seed, id)))});

  /// The number of a circle's newest key, 0 where this device lacks it or there is none.
  int keyOf(Circle c) => keys.lacking(c.seed) ? 0 : keys.known(c.seed);

  /// A friend, [from], sends an invite to [c]; or, where [link], the person opens the circle's link.
  Future<CircleInvite?> offer(Circle c, {String from = 'Maya', bool link = false}) async {
    if (link) {
      await offerLink(c.link, from: from);
    } else {
      final phone = await (_phones[seat] ??= _phone(seat));
      // The switchboard waits for both the friend list and the local circle identity.
      // A fixture with no explicit user is the receiving phone, just as in the app.
      if (signer == null) signerOverride = phone.signer;
      await settled;
      // The carrier broadcasts asynchronously. Wait for delivery before putting
      // the settled turn behind the switchboard's routeCame turn.
      final sender = _friend(from);
      final arrived = phone.hub.arrived.firstWhere((packet) => packet.from == sender.id);
      phone.given(sender, Envelope(kind: 'voice', body: _invite(c)));
      await arrived;
    }
    await settled;
    return inviteFor(c.seed);
  }

  static const _friends = ['Maya', 'Maya Chen', 'Theo', 'Ada', 'Rae', 'Mallory', 'A friend', 'Owner'];

  /// The person's friends on the network, by the core that they are in.
  static final _phones = Expando<Future<VouchPort>>();
  static NetKeys _friend(String name) => NetKeys.fromScalar(NetCrypto.sha256(utf8.encode(name)));
  static Future<VouchPort> _phone(AppCore seat) async {
    final phone = VouchPort(VouchWorld(), 'me', core: seat);
    phone.list = jsonEncode([for (final name in _friends) Buddy(username: name.toLowerCase().replaceAll(' ', ''), name: name, id: _friend(name).id, key: base64Encode(_friend(name).public), state: 'yes', at: 1).toJson()]);
    // The packet enters through the carrier below. Load its address book
    // without opening a connection or starting a second phone session.
    await seat.running.peopleBegin((id: phone.id, key: phone.key), phone.list);
    return phone;
  }

  static Map<String, Object?> _invite(Circle c) => {'t': 'circle', 's': c.seed, 'o': c.owner, 'n': c.name, 'm': c.manifest.toJson()};

  /// Has the person in [c] just as it is here, whoever signed it.
  Future<Circle> join(Circle c) async {
    if (c.manifest.isSigned || c.awaitingManifest) {
      await offer(c);
      await acceptInvite(c.seed);
    } else {
      await fromAccount([c.toJson()]);
    }
    return bySeed(c.seed)!;
  }
}
