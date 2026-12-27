// Recording and rollback writer. The map builders, reader and synchronous Dart
// path of KeptWriter.putWhole are from lib/inbox at v0.16.6 (b8ed1e53).
// Both services had the same _read and _keptNow. The fixture already knows the
// sender. Omit name lookups, change notifications, background timers and helpers.
// Run dart test/upgrade_v0166/linked_release.dart to regenerate the two histories.
import 'dart:convert';
import 'dart:io';

Map<String, Object?> stringMap(Map m) => m is Map<String, Object?> ? m : m.cast<String, Object?>();

const linkedRecording = 'test/upgrade_v0166/snapshots/linked';
const epoch = 1763200000000;

Map<String, Object?> incoming(bool signal, int index, {String chat = 'river'}) => {
  'ev': 'message',
  'chat': chat,
  'from': chat,
  'name': 'Jo',
  'mine': false,
  'group': false,
  'ts': epoch + index * 1000,
  if (!signal) 'id': 'WA-$index',
  'text': 'line $index',
  'media': <Object?>[],
};

class ReleasedLinked {
  ReleasedLinked(this.file, {required this.signal}) {
    if (file.existsSync()) _read();
  }

  final File file;
  final bool signal;
  final Map<String, Map<String, Object?>> _chats = {};
  final Map<String, List<Map<String, Object?>>> _messages = {};
  final Map<String, String> _names = {};
  final Set<String> _groups = {};
  final Map<String, String> _numbers = {};

  void add(int index, {String chat = 'river'}) {
    final m = incoming(signal, index, chat: chat);
    if (signal) {
      _message(m);
    } else {
      if (_take(m)) {
        final chat = '${m['chat']}';
        if (m['mine'] != true) _chats[chat]!['unread'] = ((_chats[chat]!['unread'] as int?) ?? 0) + 1;
      }
    }
  }

  void deleteChat(String chatId) {
    _chats.remove(chatId);
    _messages.remove(chatId);
    _ids.remove(chatId);
  }

  List<Object?> lines(String chat) => [for (final row in _messages[chat] ?? const <Map<String, Object?>>[]) row['text']];

  void flush() => putWhole(file.path, _keptNow());

  void _read() {
    try {
      final all = jsonDecode(file.readAsStringSync()) as Map?;
      if (all == null) return;
      (all['chats'] as Map? ?? const {}).forEach((k, v) => _chats['$k'] = stringMap(v as Map));
      (all['messages'] as Map? ?? const {}).forEach((k, v) => _messages['$k'] = [for (final m in v as List) stringMap(m as Map)]);
      (all['names'] as Map? ?? const {}).forEach((k, v) {
        // Kept by builds that took an empty name for one: dropped, so the chat is asked about again.
        if (v is String && v.trim().isNotEmpty) _names['$k'] = v;
      });
      (all['numbers'] as Map? ?? const {}).forEach((k, v) => _numbers['$k'] = '$v');
      _groups.addAll((all['groups'] as List? ?? const []).map((g) => '$g'));
    } catch (_) {}
  }

  Map<String, Object?> _keptNow() => {'chats': _chats, 'messages': _messages, 'names': _names, 'numbers': _numbers, 'groups': _groups.toList()};

  static int putWhole(String path, Object? data) {
    final at = File(path);
    at.parent.createSync(recursive: true);
    final tmp = File('$path.tmp'), text = jsonEncode(data);
    tmp.writeAsStringSync(text);
    tmp.renameSync(path);
    return text.length;
  }

  void _message(Map<String, Object?> m) {
    final chat = '${m['chat']}';
    final group = m['group'] == true;
    if (group) _groups.add(chat);
    final from = '${m['from'] ?? ''}';
    final name = (m['name'] as String?)?.trim();
    if (!group && name != null && name.isNotEmpty && m['mine'] != true) _learnName(chat, name);
    if (group && name != null && name.isNotEmpty) _learnName(from, name);
    final list = _messages.putIfAbsent(chat, () => []);
    final ts = (m['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    // Here already? The list is in order of time, so one of the same time is at its end: looked for from there back,
    // not through the whole chat (docs/reports/performance-audit.md, finding 4).
    for (var i = list.length - 1; i >= 0 && (list[i]['ts'] as int) >= ts; i--) {
      if (list[i]['ts'] == ts && list[i]['from'] == from) return;
    }
    final inOrder = list.isEmpty || ts >= (list.last['ts'] as int);
    list.add({
      'ts': ts,
      'from': from,
      'mine': m['mine'] == true,
      'text': m['text'] ?? '',
      'media': m['media'] ?? const [],
      'state': m['mine'] == true ? 'sent' : 'received',
      if (m['durable_text'] == true) 'durable_text': true,
      if (m['quote'] is Map) 'quote': m['quote'],
      if (m['mentions'] is List && (m['mentions'] as List).isNotEmpty) 'mentions': m['mentions'],
    });
    if (!inOrder) list.sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
    final c = _chats.putIfAbsent(chat, () => {'unread': 0});
    c['last'] = ts;
    if (m['mine'] != true) c['unread'] = ((c['unread'] as int?) ?? 0) + 1;
  }

  bool _take(Map<String, Object?> m) {
    final chat = '${m['chat']}';
    final group = m['group'] == true;
    if (group) _groups.add(chat);
    final from = '${m['from'] ?? ''}';
    final name = (m['name'] as String?)?.trim();
    if (name != null && name.isNotEmpty && m['mine'] != true) _learnName(group ? from : chat, name);
    final list = _messages.putIfAbsent(chat, () => []);
    final mid = '${m['id'] ?? ''}';
    final ids = _idsOf(chat, list);
    if (mid.isNotEmpty && ids.contains(mid)) return false;
    final ts = (m['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    final inOrder = list.isEmpty || ts >= (list.last['ts'] as int);
    ids.add(mid.isEmpty ? 'in-$ts' : mid);
    list.add({
      'id': mid.isEmpty ? 'in-$ts' : mid,
      'ts': ts,
      'from': from,
      'mine': m['mine'] == true,
      'text': m['text'] ?? '',
      'media': m['media'] ?? const [],
      'state': m['mine'] == true ? 'sent' : 'received',
      if (m['durable_text'] == true) 'durable_text': true,
      if (m['quote'] is Map) 'quote': m['quote'],
      if (m['reactions'] is Map) 'reactions': m['reactions'],
    });
    // Sorted only where it came out of order (history arrives oldest first, live messages newest last): a history
    // sync of thousands sorted the whole chat for each one (docs/reports/performance-audit.md, finding 4).
    if (!inOrder) list.sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
    final c = _chats.putIfAbsent(chat, () => {'unread': 0});
    if (ts > ((c['last'] as int?) ?? 0)) c['last'] = ts;
    return true;
  }

  void _learnName(String who, String name) {
    if (!signal && _names.containsKey(who)) return;
    _names[who] = name;
  }

  final Map<String, Set<String>> _ids = {};
  Set<String> _idsOf(String chat, List<Map<String, Object?>> list) {
    final had = _ids[chat];
    if (had != null && had.length == list.length) return had;
    return _ids[chat] = {for (final x in list) '${x['id']}'};
  }
}

void main() {
  for (final signal in [true, false]) {
    final directory = Directory.systemTemp.createTempSync('linked-0166-');
    try {
      final file = File('${directory.path}/chats.json');
      ReleasedLinked(file, signal: signal)
        ..add(0)
        ..add(1, chat: 'left')
        ..flush();
      Directory(linkedRecording).createSync(recursive: true);
      file.copySync('$linkedRecording/${signal ? 'signal' : 'whatsapp'}.json');
    } finally {
      directory.deleteSync(recursive: true);
    }
  }
}
