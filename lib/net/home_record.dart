import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'hub_carrier.dart' show NetSigner;

/// A home record: where an account lives, signed by the account (docs/network/open-network.md, section 1). It is what lets
/// two people whose apps use different relays be friends: each relay passes a packet on to the relay the other's
/// record names, and believes nothing else
/// about where anyone lives. An account makes its own, gives it to its relay as it signs in, and tells its friends;
/// moving to another relay is signing one with the next count.
///
///     {"v":1, "a": account name, "k": public key (33 bytes, base64), "h": [1 to 3 relay addresses],
///      "n": a count that only goes up, "t": made (ms), "s": signature (r then s, base64)}
///
/// What is signed ([signedBytes]): the words `ghost-home v1` and a newline, then the name (16 bytes), the count (4
/// bytes, big end first), the time (8 bytes), how many addresses (1 byte), and each address as its length (1 byte)
/// and its bytes. The relay checks the same bytes (services/relay/lib/home_record.dart), and both are held to
/// test/home_record_vectors.json.
class HomeRecord {
  HomeRecord._(this.a, this.k, this.h, this.n, this.t, this.s);

  /// The account's name (NetCrypto.idOf its key).
  final String a;

  /// The account's public key, 33 bytes.
  final Uint8List k;

  /// Where it lives, as it wrote them: a hub's address (`wss://host/hub`), or a relay hosted from an app's
  /// (`ghost-relay://<relay name>?n=<node id>&via=<the public relay it stays linked to>`).
  final List<String> h;

  /// The count: of two records for one account the higher is the one believed.
  final int n;

  /// When it was made, in milliseconds.
  final int t;

  /// The account's signature over [signedBytes]: r then s, 64 bytes.
  final Uint8List s;

  static const words = 'ghost-home v1\n';
  static const maxAddresses = 3;
  static const maxAddress = 200;
  static const maxCount = 0xffffffff;

  /// The furthest ahead of this device's clock a record's time may be.
  static const ahead = Duration(minutes: 5);

  /// How long a record is good for, from its time: after it, it says nothing, so a relay someone left can't speak for
  /// them by an old record they signed (services/relay/lib/home_record.dart, the same). An account makes a new one well before
  /// (lib/net/homes.dart).
  static const goodFor = Duration(days: 30);

  /// When it stops being good, in milliseconds.
  int get ends => t + goodFor.inMilliseconds;

  /// Which of two records for one account is believed: above nothing where it is [x]. The higher count; of two with
  /// one count, the later made; of two made at the same moment too, the greater signature, byte by byte. The relay
  /// orders them the same (services/relay/lib/home_record.dart), and both are held to test/home_record_vectors.json.
  static int order(HomeRecord x, HomeRecord y) {
    if (x.n != y.n) return x.n.compareTo(y.n);
    if (x.t != y.t) return x.t.compareTo(y.t);
    for (var i = 0; i < x.s.length && i < y.s.length; i++) {
      if (x.s[i] != y.s[i]) return x.s[i].compareTo(y.s[i]);
    }
    return x.s.length.compareTo(y.s.length);
  }

  /// Whether this is believed over [other], a record for the same account.
  bool newerThan(HomeRecord other) => order(this, other) > 0;

  static final _hex32 = RegExp(r'^[0-9a-f]{32}$');

  /// Whether [s] could be an address in a record: not empty, no longer than [maxAddress], printable ASCII with no
  /// space in it.
  static bool _plain(String s) => s.isNotEmpty && s.length <= maxAddress && s.codeUnits.every((c) => c > 0x20 && c < 0x7f);

  /// What an account signs to say it lives at [h], as record number [n], made at [t].
  static Uint8List signedBytes({required String a, required int n, required int t, required List<String> h}) {
    final out = BytesBuilder()
      ..add(utf8.encode(words))
      ..add(NetCrypto.unhex(a))
      ..add([(n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff])
      // Eight bytes, big end first, without 64-bit arithmetic (a browser has none): a time is below 2^53, so the first
      // byte is always nothing.
      ..add([0, (t ~/ 0x1000000000000) & 0xff, (t ~/ 0x10000000000) & 0xff, (t ~/ 0x100000000) & 0xff, (t ~/ 0x1000000) & 0xff, (t ~/ 0x10000) & 0xff, (t ~/ 0x100) & 0xff, t & 0xff])
      ..addByte(h.length);
    for (final address in h) {
      final bytes = ascii.encode(address);
      out
        ..addByte(bytes.length)
        ..add(bytes);
    }
    return out.toBytes();
  }

  /// A record saying [signer]'s account lives at [addresses], as its record number [count], signed with its key.
  static Future<HomeRecord> make(NetSigner signer, {required List<String> addresses, required int count, DateTime? now}) async {
    if (addresses.isEmpty || addresses.length > maxAddresses || !addresses.every(_plain)) throw ArgumentError('not addresses a home record can hold');
    if (count < 1 || count > maxCount) throw ArgumentError('not a count a home record can hold');
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final h = List<String>.unmodifiable(addresses);
    final s = await signer.sign(signedBytes(a: signer.id, n: count, t: t, h: h));
    return HomeRecord._(signer.id, signer.publicKey, h, count, t, s);
  }

  /// The record [json] is, where every part of it is as the plan lays it out, it is still good, and the signature is
  /// the account's own; null where it is not. [forId] and [forKey] (base64) hold it to one account: a friend's record
  /// must be that friend's.
  static HomeRecord? check(Object? json, {DateTime? now, String? forId, String? forKey}) {
    if (json is! Map || json['v'] != 1) return null;
    final a = json['a'], k = json['k'], h = json['h'], n = json['n'], t = json['t'], s = json['s'];
    if (a is! String || k is! String || h is! List || s is! String || k.length > 64 || s.length > 128) return null;
    if (forId != null && a != forId) return null;
    final Uint8List key, sig;
    try {
      key = base64Decode(k);
      sig = base64Decode(s);
    } catch (_) {
      return null;
    }
    if (!_hex32.hasMatch(a) || key.length != 33 || sig.length != 64 || NetCrypto.idOf(key) != a) return null;
    if (forKey != null && base64Encode(key) != forKey) return null;
    if (h.isEmpty || h.length > maxAddresses || !h.every((x) => x is String && _plain(x))) return null;
    if (n is! int || n < 1 || n > maxCount) return null;
    if (t is! int || t < 0 || t > 0x1fffffffffffff) return null;
    final at = now ?? DateTime.now();
    if (t > at.add(ahead).millisecondsSinceEpoch) return null;
    if (at.millisecondsSinceEpoch >= t + goodFor.inMilliseconds) return null;
    final addresses = List<String>.unmodifiable(h.cast<String>());
    if (!NetCrypto.verify(key, signedBytes(a: a, n: n, t: t, h: addresses), sig)) return null;
    return HomeRecord._(a, key, addresses, n, t, sig);
  }

  Map<String, Object> toJson() => {'v': 1, 'a': a, 'k': base64Encode(k), 'h': h, 'n': n, 't': t, 's': base64Encode(s)};

  /// Whether it names [address] (a hub's, as [canonicalHub] writes it, or a hosted relay's as it was written).
  bool names(String address) => h.any((x) => x == address || canonicalHub(x) == address);

  /// The relay it names first, as a person reads it: the host of a hub's address (`relay.example.com`), or for a relay
  /// hosted from an app the public relay it is reached through. Empty where it names nothing readable.
  String get relayHost => h.map(hostOfHome).firstWhere((x) => x.isNotEmpty, orElse: () => '');
}

/// A hub's address in the one way it is kept and compared; null where [address] is not a hub's address. The relay writes
/// the same (services/relay/lib/home_record.dart).
String? canonicalHub(String address) => core.relayHub(address);

/// The address of a relay hosted from an app, named [relay], that stays linked to the public relay at [via].
String hostedAddress(String relay, String via) => 'ghost-relay://$relay?via=${Uri.encodeQueryComponent(via)}';

/// The host a home record's address is read as: a hub's own (with its port where it is not the usual one), or for a
/// hosted relay's the host of the relay it stays linked to. Empty where it has neither.
String hostOfHome(String address) => core.relayHostOfHome(address) ?? '';

/// A username as it is added: `maya`, or `maya@relay.example` for someone on another relay, with or without an `@` in
/// front. The name in lower case, and the relay's host where one was written.
({String name, String? relay}) splitUsername(String typed) => core.usernameSplit(typed);

/// Whether [host] could be a relay's host as it is written after a username's `@`: a name with a dot in it, and a
/// port where it has one.
bool goodRelayHost(String host) => core.relayHostFits(host);

/// The hub's address a relay's [host] names: `wss://relay.example/hub`.
String? hubOfHost(String host) => core.relayHubOfHost(host);

/// Whether [host] (as written after a username's `@`) is one this app will dial to ask a name of. The relay holds what
/// it dials to the same rules (services/relay/lib/fed_dial.dart). Typed or pasted text is someone else's choice:
/// `x@192.168.1.1:22` is not dialled.
bool dialableRelayHost(String host) => core.relayHostMayBeAsked(host);
