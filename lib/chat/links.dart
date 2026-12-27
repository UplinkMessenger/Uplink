import 'package:uplink_core/uplink_core.dart' as core;

/// A web link and the range of words it occupies.
class MessageLink {
  const MessageLink(this.start, this.end, this.address);
  final int start, end;
  final String address;

  static List<MessageLink> find(String text) => [for (final l in core.webLinks(text)) MessageLink(l.start, l.end, l.address)];

  static String? openable(String written) => core.webAddress(written);
}
