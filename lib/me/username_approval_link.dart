import 'package:uplink_core/uplink_core.dart' as core;

/// A hint for an authenticated lookup, never authority to spend or claim.
/// Keep the name and expiry in the fragment, away from HTTP request logs.
/// The portal's #reserve= prefill has no expiry and cannot open this path.
final class UsernameApprovalLink {
  const UsernameApprovalLink._(this.name, this.expires);

  static const _origin = 'https://uplinkmessenger.com/app/#';
  static const _lifetime = Duration(minutes: 10);
  static final _shape = RegExp(r'^hold=([a-z0-9._]{3,20})&until=([1-9][0-9]{12})$');

  final String name;
  final int expires;

  String get url => '${_origin}hold=$name&until=$expires';
  bool get expired => expires <= DateTime.now().millisecondsSinceEpoch;

  static UsernameApprovalLink? fromHold(String name, int expires) {
    final remaining = expires - DateTime.now().millisecondsSinceEpoch;
    if (remaining <= 0 || remaining > _lifetime.inMilliseconds || name.length > 20 || name.contains('#')) return null;
    final checked = core.collectibleName(name);
    if (checked == null || checked.protected || checked.name != name) return null;
    return UsernameApprovalLink._(name, expires);
  }

  static UsernameApprovalLink? fromFragment(String fragment) {
    if (fragment.length > 45) return null;
    final parts = _shape.firstMatch(fragment);
    if (parts == null || parts.end != fragment.length) return null;
    return fromHold(parts[1]!, int.parse(parts[2]!));
  }

  static UsernameApprovalLink? parse(String url) {
    if (!url.startsWith(_origin)) return null;
    return fromFragment(url.substring(_origin.length));
  }

  /// The signed-in directory returns "held" only to the reserving identity.
  /// A new reservation of the same name has a different expiry.
  bool matches(core.CollectibleStatus result) => !expired && result.name == name && result.status == 'held' && result.expires == expires;
}
