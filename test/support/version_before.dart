import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/standalone/chats.dart';

/// The version of the app that kept its conversations in the record itself, `{prefs, buddies, next, threads}`: what it
/// finds in what this version leaves, and what it goes on to leave.
class VersionBefore {
  VersionBefore({Map<String, String>? prefs, this.buddies = '[]', this.revision}) : prefs = prefs ?? {};

  /// Opens [record]. Where that says the conversations are beside it they are in [history], without which it won't start.
  VersionBefore.open(String record, String? history) {
    final kept = jsonDecode(record) as Map;
    var chats = kept;
    if (kept['history'] == 1 && !kept.containsKey('threads')) {
      if (history == null) throw StateError('Missing conversation history');
      chats = jsonDecode(history) as Map;
      if (chats['threads'] is! List) throw const FormatException('Invalid conversation history');
    }
    prefs = (kept['prefs'] as Map).cast();
    buddies = kept['buddies'] as String;
    next = chats['next'] as int? ?? 1;
    threads = [for (final t in chats['threads'] as List? ?? const []) _thread(t as Map)];
  }

  /// On a computer of its own, whose record is in [dir].
  factory VersionBefore.inFolder(Directory dir) {
    final record = File('${dir.path}/standalone.json'), history = File('${record.path}.history');
    return VersionBefore.open(record.readAsStringSync(), history.existsSync() ? history.readAsStringSync() : null);
  }

  late final Map<String, String> prefs;
  late final String buddies;

  /// What the files beside its record name it by. It has none after a start from two files.
  String? revision;
  int next = 1;
  List<Map<String, Object?>> threads = [];

  static Map<String, Object?> _thread(Map j) => {
    'id': j['id'] as int,
    'a': j['a'] as String,
    'm': j['m'] as int?,
    'u': j['u'] == true,
    'ra': j['ra'] as int? ?? 0,
    'ar': j['ar'] == true,
    'p': j['p'] == true,
    'mu': j['mu'] == true,
    'd': j['d'] as String?,
    'rows': [
      for (final r in j['rows'] as List)
        {
          'i': r['i'] as int,
          'b': r['b'] as String,
          't': r['t'] as int,
          'o': r['o'] == true,
          's': r['s'] as String,
          'n': ?r['n'] as String?,
          'm': ?r['m'] as String?,
          'k': ?r['k'] as int?,
        },
    ],
  };

  /// The conversation with [address], made where there is none.
  Map<String, Object?> thread(String address) => threads.firstWhere(
    (t) => t['a'] == address,
    orElse: () {
      threads.add(_thread({'id': 2 * threads.length + 1, 'a': address, 'm': 1, 'rows': const []}));
      return threads.last;
    },
  );

  List<Map<String, Object?>> rows(String address) => (thread(address)['rows']! as List).cast();
  List<String> words(String address) => [for (final row in rows(address)) row['b']! as String];

  /// Keeps what a friend wrote, or the person ([out]).
  void say(String address, String words, int at, {bool out = false, String? mid}) {
    (thread(address)['rows']! as List).add({'i': next++, 'b': words, 't': at, 'o': out, 's': out ? 'sent' : 'received', 'm': ?mid, 'k': at});
    if (!out) thread(address)['u'] = true;
  }

  String get record => jsonEncode({'prefs': prefs, 'buddies': buddies, 'rev': ?revision, 'next': next, 'threads': threads});

  void leaveIn(Directory dir) {
    File('${dir.path}/standalone.json').writeAsStringSync(record);
    final history = File('${dir.path}/standalone.json.history');
    if (history.existsSync()) history.deleteSync();
  }
}

/// What is said in the conversation with [address], the oldest first.
Future<List<String>> wordsWith(UsernameChats chats, String address) async => [
  if (chats.withAddress(address) case final chat?)
    for (final row in (await chats.messages(chat.id, 0)).reversed) row['body']! as String,
];
