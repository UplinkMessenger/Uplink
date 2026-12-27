import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as rust;
import '../hub_carrier.dart' show NetSigner;
import 'node.dart' show isNodeId;

/// A device card (docs/network/open-network.md, section 1): an account's word that a node id is one of its devices.
///
///     {"v":1, "a": account name, "k": account public key (33 bytes, base64), "d": device, "n": node id,
///      "t": made (ms), "x": good until (ms), "s": signature (r then s, base64)}
///
/// signed by the account's key over `"ghost-p2p card v1\n"` then `a (16) | d (16) | n (32) | t (8) | x (8)`, the two
/// times as whole numbers with their highest byte first.
///
/// Anyone can check one with nothing but the card ([fromJson]): the name is the key's, the signature is the key's, and
/// it has not run out. Whether the account is one this device links with is the direct network's to say (p2p.dart): a
/// card is taken only from a sealed envelope whose sender is the account it names.
///
/// A card is the account's word for the node, not the node's for the account: an account could name a node that is
/// not its own. So a card alone lets nothing through; the device at the other end of a stream proves whose it is
/// there (p2p_carrier.dart).
@immutable
class DeviceCard {
  const DeviceCard._({required this.account, required this.key, required this.device, required this.nodeId, required this.made, required this.until, required this.signature});

  static const version = 1;
  static final _rules = rust.directRules();
  static final goodFor = Duration(milliseconds: _rules.cardMs);
  static final renewWith = Duration(milliseconds: _rules.renewMs);
  static final ahead = Duration(milliseconds: _rules.aheadMs);
  static final mostFields = _rules.fields;

  /// The account's name: NetCrypto.idOf its key, 32 hex digits.
  final String account;

  /// The account's public key, 33 bytes.
  final Uint8List key;

  /// Which of the account's devices this is (`hub_device`), 32 hex digits.
  final String device;

  /// The device's node id on the direct network, 64 hex digits.
  final String nodeId;

  /// When it was made and until when it is good, in milliseconds.
  final int made;
  final int until;

  /// The account's signature over [signedBytes]: r then s, 64 bytes.
  final Uint8List signature;

  /// What the account's key signs.
  static Uint8List signedBytes({required String account, required String device, required String nodeId, required int made, required int until}) =>
      rust.deviceCardWords(account: account, device: device, node: nodeId, made: made, until: until)!;

  static Future<DeviceCard> make(NetSigner signer, {required String device, required String nodeId, required DateTime now}) async {
    if (!rust.directDevice(device)) throw ArgumentError('a device is named by 32 hex digits');
    if (!isNodeId(nodeId)) throw ArgumentError('a node id is 64 hex digits');
    final made = now.millisecondsSinceEpoch, until = made + goodFor.inMilliseconds;
    final account = signer.id;
    final signature = await signer.sign(signedBytes(account: account, device: device, nodeId: nodeId, made: made, until: until));
    final card = DeviceCard._(
      account: account,
      key: Uint8List.fromList(signer.publicKey),
      device: device,
      nodeId: nodeId,
      made: made,
      until: until,
      signature: Uint8List.fromList(signature),
    );
    // What was just signed is checked as anyone else's would be: a signer that answers with something else is found
    // out here, not by every friend in turn.
    if (fromJson(card.toJson(), now: made) == null) throw StateError('the card could not be signed');
    return card;
  }

  rust.DirectCard get _value => (account: account, key: key, device: device, node: nodeId, made: made, until: until, signature: signature);
  Map<String, dynamic> toJson() => jsonDecode(rust.directCardText(_value)) as Map<String, dynamic>;

  /// Debug-only observation of full card checks by the Rust reader. Sealed reads do not verify signatures.
  @visibleForTesting
  static void Function(bool accepted)? debugCardChecked;

  /// The card [j] is, checked whole, or null: it comes from someone else's device. Every field is of its kind and its
  /// length, the name is the key's, the times are a card's (made before it runs out, good for no longer than
  /// [goodFor], not made further ahead than [ahead], not run out at [now]), and the signature is the key's.
  ///
  /// [known]: this device checked the signature when the card came and has kept the card since under a seal only it
  /// can make (P2p's kept cards): everything is checked again but the signature, which is arithmetic of some
  /// milliseconds that would otherwise be done for every card held at every start.
  static DeviceCard? fromJson(Object? j, {required int now, bool known = false}) {
    try {
      return _read(jsonEncode(j), now, known);
    } catch (_) {
      return null;
    }
  }

  static DeviceCard? kept(String raw, int now) => _read(raw, now, true);

  static DeviceCard? _read(String raw, int now, bool known) {
    try {
      final card = rust.directCard(raw: raw, now: now, known: known);
      assert(() {
        if (!known) debugCardChecked?.call(card != null);
        return true;
      }());
      if (card == null) return null;
      return DeviceCard._(account: card.account, key: card.key, device: card.device, nodeId: card.node, made: card.made, until: card.until, signature: card.signature);
    } catch (_) {
      return null;
    }
  }

  bool expired(int now) => rust.directCardExpired(until, now);

  /// Whether a device holding this card should make itself a new one at [now]: a week or less is left, or its node id
  /// is no longer [nodeId] (or the card is another device's or another account's).
  bool due(int now, {required String nodeId, String? device, String? account}) => rust.directCardDue(card: _value, now: now, node: nodeId, device: device, account: account);

  /// A short name for this very card: which card a friend was told is kept by it.
  String get tag => rust.directCardTag(signature);

  @override
  bool operator ==(Object other) =>
      other is DeviceCard &&
      other.account == account &&
      other.device == device &&
      other.nodeId == nodeId &&
      other.made == made &&
      other.until == until &&
      listEquals(other.key, key) &&
      listEquals(other.signature, signature);

  @override
  int get hashCode => Object.hash(account, device, nodeId, made, until);

  @override
  String toString() => 'DeviceCard(${account.substring(0, 6)} device ${device.substring(0, 6)} node ${nodeId.substring(0, 6)})';
}
