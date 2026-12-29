/// Encrypted hosted delivery. The job can sign its own cards and encrypt to
/// the mailbox public key. The Space seed, room token and mailbox private key
/// never go to the job service.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

import '../../agents/agent.dart';
import '../../site.dart';

typedef BotCall = Future<Map<String, dynamic>> Function(String action, Map<String, Object> body);

class BotNetwork {
  static Future<Map<String, dynamic>> call(String action, Map<String, Object> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    Future<Map<String, dynamic>> request() async {
      final req = await client.postUrl(Uri.https(backendHost, '/bots/v1/$action'));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      final data = utf8.encode(jsonEncode(body));
      req.contentLength = data.length;
      req.add(data);
      final response = await req.close();
      if (response.statusCode != 200) throw HttpException('Bot service returned ${response.statusCode}');
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 160 * 1024) throw const FormatException();
        bytes.add(chunk);
      }
      return jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String, dynamic>;
    }

    try {
      return await request().timeout(const Duration(seconds: 14));
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>> command(
    NetSigner owner,
    String action,
    Map<String, Object> args, {
    BotCall send = call,
    DateTime? now,
  }) async {
    final raw = jsonEncode({
      'provider': 'oldschoolrunescape',
      'action': action,
      'owner': NetCrypto.hex(owner.publicKey),
      'at': (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
      'nonce': NetCrypto.hex(NetCrypto.randomBytes(16)),
      ...args,
    });
    final sig = await owner.sign(utf8.encode('uplink hosted job v1\n$raw'));
    return send(action, {'request': raw, 'sig': NetCrypto.hex(sig)});
  }
}

class BotMailbox {
  BotMailbox._(this.grant, this._recipient, this.room, this.epoch);
  static const lease = Duration(days: 30);
  static const prefix = 'uplink.bot.mail.v1\n';
  static const _box = 'uplink hosted card v1\n';
  final AgentDelegation grant;
  final NetKeys _recipient;
  final String room;
  final int epoch;
  String get id => grant.agentId;
  String get public => NetCrypto.hex(_recipient.public);
  int get expires => grant.expiresAt!;

  static Future<BotMailbox> issue(NetSigner owner, String agentKey, String room, String space, int epoch, {DateTime? now}) async {
    final start = now ?? DateTime.now();
    final grant = await AgentDelegation.issue(
      signer: owner,
      agentPublicKey: NetCrypto.unhex(agentKey),
      agentName: 'Old School RuneScape',
      principalName: 'Space member',
      hue: 'green',
      allCircles: false,
      spaces: [space],
      issuedAt: start.millisecondsSinceEpoch,
      expiresAt: start.add(lease).millisecondsSinceEpoch,
    );
    return BotMailbox._(grant, NetKeys.generate(), room, epoch);
  }

  Uint8List get _words => utf8.encode(prefix + jsonEncode([grant.sig, room, epoch, public]));

  /// Send only inside normal Space encryption. It is signed by the delegating
  /// member, so another participant cannot swap in a different mailbox.
  Future<Uint8List> invitation(NetSigner owner) async {
    if (owner.id != grant.principalId) throw const FormatException();
    final proof = NetCrypto.hex(await owner.sign(_words));
    return utf8.encode(prefix + jsonEncode([grant.toJson(), NetCrypto.hex(_recipient.scalar), epoch, proof]));
  }

  static BotMailbox? fromInvitation(
    Uint8List bytes, {
    required String room,
    required String space,
    required int epoch,
    required String circle,
    required int now,
  }) {
    try {
      if (bytes.length > 2048) return null;
      final text = utf8.decode(bytes);
      if (!text.startsWith(prefix)) return null;
      final values = jsonDecode(text.substring(prefix.length)) as List;
      final d = AgentDelegation.fromJson(values[0]);
      if (values.length != 4 ||
          d == null ||
          d.kind != 'custom' ||
          d.agentName != 'Old School RuneScape' ||
          d.expiresAt == null ||
          d.expiresAt! - d.issuedAt > lease.inMilliseconds ||
          d.spaces.length != 1 ||
          d.circles.isNotEmpty ||
          d.allCircles ||
          values[2] != epoch ||
          !d.verify(at: now) ||
          !d.covers(circleSeed: circle, spaceSeed: space)) {
        return null;
      }
      final box = BotMailbox._(d, NetKeys.fromScalar(NetCrypto.unhex(values[1] as String)), room, epoch);
      if (!NetCrypto.verify(NetCrypto.unhex(d.principalKey), box._words, NetCrypto.unhex(values[3] as String))) return null;
      return box;
    } catch (_) {
      return null;
    }
  }

  /// Restrict the hosted ingress to one sealed, attributed level-up message.
  /// The native room then verifies its ordinary Space seal and moderation policy.
  Map<String, dynamic>? open(int sequence, String wire, {required String circle, required String space, required int now}) {
    try {
      if (sequence < 1 || wire.length > 12288) return null;
      final bytes = base64Decode(wire);
      if (bytes.length < 62) return null;
      final secret = NetCrypto.agree(_recipient, bytes.sublist(0, 33));
      if (secret == null) return null;
      final bound = utf8.encode(_box + jsonEncode([id, room, sequence]));
      final key = NetCrypto.hkdf(salt: NetCrypto.sha256(bound), ikm: secret, info: utf8.encode(_box));
      final clear = NetCrypto.openBound(key, bound, bytes.sublist(33));
      if (clear == null) return null;
      final m = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
      const fields = {'t', 'id', 'n', 'at', 'ag', 'sl', 'x', 'w', 'em'};
      if (m.length != fields.length ||
          !fields.containsAll(m.keys) ||
          m['t'] != 'msg' ||
          m['w'] != '' ||
          m['n'] != 'Old School RuneScape (via Space member)' ||
          (m['at'] as int) > now + 120000 ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(m['id'] as String)) {
        return null;
      }
      final proof = AgentAttribution.fromJson(m['ag']);
      if (proof == null ||
          proof.delegation.sig != grant.sig ||
          !proof.verifiedFor(id, circleSeed: circle, spaceSeed: space, at: m['at'], chatRoom: room, messageId: m['id'])) {
        return null;
      }
      final seal = base64Decode(m['sl'] as String);
      if (seal.length != 97 || NetCrypto.hex(seal.take(33).toList()) != grant.agentKey) return null;
      final card = (m['em'] as List).single as Map;
      const keys = {'k', 'ti', 'c', 'ds', 'u', 'ft', 'fl', 'ac'};
      if (card.length != keys.length ||
          !keys.containsAll(card.keys) ||
          m['x'] != card['ti'] ||
          card['k'] != 'osrs.level' ||
          !RegExp(
            r'^https://secure\.runescape\.com/m=hiscore_oldschool/hiscorepersonal\?user1=[A-Za-z0-9_+-]{1,12}$',
          ).hasMatch(card['u'])) {
        return null;
      }
      final action = (card['ac'] as List).single as Map;
      if (action.length != 2 || action['u'] != card['u'] || action['l'] != 'View Hiscores') return null;
      for (final field in card['fl'] as List) {
        if (field is! Map || field.length != 2 || field['n'] is! String || field['v'] is! String) return null;
      }
      return m;
    } catch (_) {
      return null;
    }
  }
}
