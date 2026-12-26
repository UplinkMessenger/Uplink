import 'dart:convert';

import 'package:ghost_messaging/net/home_record.dart';
import 'package:ghost_relay/home_record.dart' as relay;
import 'package:uplink_crypto/signer.dart';

/// A record of where the account of [signer] lives, signed as the app's core signs its own, over what the relay's rules say
/// is signed (services/relay/lib/home_record.dart).
Future<HomeRecord> homeRecord(NetSigner signer, {required List<String> addresses, required int count, DateTime? now}) async {
  final at = now ?? DateTime.now(), t = at.millisecondsSinceEpoch;
  final s = await signer.sign(relay.HomeRecord.signedBytes(a: signer.id, n: count, t: t, h: addresses));
  return HomeRecord.check({'v': 1, 'a': signer.id, 'k': base64Encode(signer.publicKey), 'h': addresses, 'n': count, 't': t, 's': base64Encode(s)}, now: at)!;
}
