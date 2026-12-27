import 'package:uplink_core/uplink_core.dart' as core;

// In Unicode mode valid pairs are one scalar. Only isolated code units
// need to stay on this side of the UTF-8 bridge.
final _unpaired = RegExp(r'[\uD800-\uDFFF]', unicode: true);

/// Match the same words and quotes as searches in the core.
String fold(String text) => _unpaired.hasMatch(text)
    ? text.splitMapJoin(_unpaired, onNonMatch: core.settingsFold)
    : core.settingsFold(text);
