/// A short mark lets a phone answer an unchanged list without sending its contents again.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

String deskStamp(Object? answer) => core.pairStamp(jsonEncode(answer))!;

Map<String, Object?> stampedFor(Object? has, Map<String, Object?> answer) {
  final packed = core.pairStamped(has is String ? has : null, jsonEncode(answer))!;
  return (jsonDecode(packed) as Map).cast<String, Object?>();
}
