import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

/// An account's name for the rest of the world (GMFB-33): a `did:key` made from its P-256 public key, the key the
/// network already knows it by (packages/crypto/lib/crypto.dart, NetKeys). Nothing is looked up anywhere to read one: the key is
/// written inside it.
///
/// How it is written (the W3C did:key method): `did:key:z` then, in base58btc, the multicodec for a P-256 public key
/// (0x1200, as the varint bytes 0x80 0x24) followed by the 33-byte compressed key. Every P-256 one starts `did:key:zDn`.
class Did {
  static const prefix = 'did:key:z';
  static String ofKey(List<int> publicKey) => core.profileDid(Uint8List.fromList(publicKey)) ?? (throw ArgumentError('not a compressed P-256 key'));
  static Uint8List? keyOf(String did) => core.profileDidKey(did);

  /// [did] cut short for a row: the start and the end, the middle as an ellipsis.
  static String short(String did) => did.length <= 28 ? did : '${did.substring(0, 18)}…${did.substring(did.length - 6)}';
}

/// Base58 with Bitcoin's alphabet (base58btc), as did:key writes its bytes.
class Base58 {
  static const alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

  static String encode(List<int> bytes) => core.profileBase58(Uint8List.fromList(bytes));
  static Uint8List? decode(String text) => core.profileUnbase58(text);
}

/// What a pasted proof turned out to be ([Proof.check]).
class ProofCheck {
  const ProofCheck._({required this.good, this.did = '', this.key, this.statement = '', this.signed, this.problem = ''});

  /// Whether the signature is the account's over these words and this time.
  final bool good;

  /// The account it names, its key, the words, and when it says it was signed. Filled in as far as it could be read.
  final String did;
  final Uint8List? key;
  final String statement;
  final DateTime? signed;

  /// Why it doesn't check out, in words to show; '' where it does.
  final String problem;
}

/// A statement signed with the account's key, to paste anywhere (GMFB-33: "Sign a short statement with the account key
/// so people can prove an account is theirs elsewhere"). docs/security/proofs.md is the format for anyone checking one with
/// standard tools, and tool/vectors/check-proof.mjs checks one with nothing but Node.
///
///     -----BEGIN GHOST PROOF-----
///     Account: did:key:zDn…
///     Signed: 2026-11-23T10:15:00Z
///     Signature: (r then s, 64 bytes, base64url without padding)
///
///     I am @matt on Uplink
///     -----END GHOST PROOF-----
///
/// The signature is ECDSA on P-256 with SHA-256 over the UTF-8 of `ghost-proof v1`, a newline, the DID, a newline, the
/// time as written, a newline, and the statement. The statement is tidied the same way before signing and checking
/// (line ends made `\n`, each line trimmed, blank lines at either end dropped), so a site that changes line ends or
/// spaces round a line doesn't break it.
class Proof {
  static const begin = '-----BEGIN GHOST PROOF-----';
  static const end = '-----END GHOST PROOF-----';
  static const words = 'ghost-proof v1\n';

  /// The most a statement may be, in characters.
  static const most = 280;

  /// The most a block (from BEGIN to END) may be: anything longer is not one of ours. What is around it is not counted.
  static String tidy(String text) => core.profileStatement(text);

  /// A time as a proof writes it: UTC, to the second.
  static String timeOf(DateTime at) => core.profileTime(at.millisecondsSinceEpoch);

  /// What is signed.
  static Uint8List signedBytes(String did, String time, String statement) => Uint8List.fromList(utf8.encode('$words$did\n$time\n$statement'));

  /// Why [statement] can't be signed, in words to show; null where it can.
  static String? refuse(String statement) => switch (core.profileRefusal(statement)) {
    null => null,
    'Empty' => 'Write what you want to say first.',
    'Long' => 'That is ${tidy(statement).runes.length} characters. A statement is $most at most.',
    _ => "A statement can't hold the lines that start and end a proof.",
  };

  static Future<String> make(String statement, {required List<int> publicKey, required Future<Uint8List> Function(List<int> message) sign, DateTime? now}) async {
    final why = refuse(statement);
    if (why != null) throw ArgumentError(why);
    final key = Uint8List.fromList(publicKey), at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (core.profileDid(key) == null) throw ArgumentError('not a compressed P-256 key');
    final words = core.profileToSign(text: statement, key: key, at: at)!;
    final signature = await sign(utf8.encode(words));
    return core.profileProof(text: statement, key: key, at: at, signature: signature)!;
  }

  static ProofCheck check(String pasted) {
    final got = core.profileCheck(pasted);
    final problem = switch (got.problem) {
      'Changed' when got.badLine != null => "The proof's lines were changed: \"${got.badLine}\" isn't one of them.",
      null => '',
      'NoProof' => 'No proof found. Paste the whole block, from its BEGIN line to its END line.',
      'Long' => 'That is too long to be a proof.',
      'Account' => "The account it names isn't one this app can read.",
      'Signature' => "The signature doesn't match: the words, the time or the account were changed, or it was never signed by that account.",
      _ => 'Part of the proof is missing or was changed.',
    };
    return ProofCheck._(
      good: got.problem == null,
      problem: problem,
      did: got.did,
      key: got.key,
      statement: got.words,
      signed: switch (got.at) {
        final at? => DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
        null => null,
      },
    );
  }
}
