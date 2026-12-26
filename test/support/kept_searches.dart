import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:ghost_messaging/app_state.dart';

/// What the app keeps of someone's searches (native/core/src/search/saved.rs), to begin with or to look at.
class KeptSearches {
  /// Those of [account], or without one of the phone's own messages.
  KeptSearches(this.app, [String account = '']) : name = 'local_search_v1_${_id(['|$account'])}';
  final AppState app;
  final String name;

  static String _id(List<Object?> parts) => base64Url.encode(sha256.convert(utf8.encode(jsonEncode(parts))).bytes);

  /// What a message of a conversation with [address] goes by, which says [text].
  static ({String ref, String place}) message(String chat, String address, String text, DateTime at) {
    final place = _id([chat, '', null, address]);
    return (ref: _id([place, 'message', text, at.millisecondsSinceEpoch]), place: place);
  }

  String get raw => app.choice(name, '');
  Map<String, dynamic> get _said => raw.isEmpty ? const {} : jsonDecode(raw) as Map<String, dynamic>;
  List<Map<String, dynamic>> get searches => [...?(_said['searches'] as List?)?.cast()];
  Map<String, int> get reminders => {...?(_said['reminders'] as Map?)?.cast()};
  List<String> get digest => [...?(_said['digest'] as List?)?.cast()];

  void keep({
    List<Map<String, Object?>> searches = const [],
    Map<String, List<String>> tags = const {},
    Map<String, String> threads = const {},
    Map<String, int> reminders = const {},
  }) => app.keep(name, jsonEncode({'searches': searches, 'tags': tags, 'threads': threads, 'reminders': reminders, 'digest': []}));

  /// A saved search. It runs on its own from [since] on.
  static Map<String, Object?> search(
    String name,
    String text, {
    String kind = 'all',
    String? scope,
    String trigger = 'manual',
    String? effect,
    int? since,
  }) => {
    'name': name,
    'spec': {'q': text, 'f': [], 'k': kind, 'd': false, 's': scope},
    'trigger': trigger,
    'effect': effect,
    'since': since,
    'last': null,
    'seen': {},
  };
}
