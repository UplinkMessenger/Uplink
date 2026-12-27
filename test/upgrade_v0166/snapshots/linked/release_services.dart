// The pure _kept and _keptNow writers from v0.16.6 lib/inbox/account_helper.dart
// and matrix.dart for a chat without workspace overrides, media or local files.
// Run dart test/upgrade_v0166/snapshots/linked/release_services.dart to record.
import 'dart:convert';
import 'dart:io';

import '../../linked_release.dart';

class _Shared {
  _Shared(String mid) {
    final m = {'chat': 'river', 'from': 'jo', 'ts': epoch, 'mine': false, 'text': 'line $mid'};
    final ts = m['ts'] as int, from = m['from'] as String;
    final list = _messages.putIfAbsent('river', () => []);
    list.add({
      'id': mid.isEmpty ? 'in-$ts' : mid,
      'ts': ts,
      'from': from,
      'mine': m['mine'] == true,
      'text': m['text'] ?? '',
      'media': m['media'] ?? const [],
      'state': m['mine'] == true ? 'sent' : 'received',
    });
  }

  static const _mostKept = 400;
  final _chats = {
    'river': {'unread': 1, 'last': epoch},
  };
  final _messages = <String, List<Map<String, Object?>>>{};
  final _names = {'jo': 'Jo'};
  final _avatars = <String, String>{};
  final _handles = {'jo': 'river'};

  String _kept() => jsonEncode({
    'chats': _chats,
    'messages': {for (final e in _messages.entries) e.key: _newest(e.value)},
    'names': _names,
    'avatars': _avatars,
    if (_handles.isNotEmpty) 'handles': _handles,
  });

  static List<Map<String, Object?>> _newest(List<Map<String, Object?>> list) =>
      list.length > _mostKept ? list.sublist(list.length - _mostKept) : list;
}

class _Matrix {
  static const kept = 200;
  static const _me = '@reader:example.test';
  static const _account = 'Reader';
  static const _verified = false;
  static const _rooms = {
    'river': {'id': 'river', 'title': 'River', 'is_direct': false, 'unread': 1, 'ts': epoch},
  };
  static const _end = {'river': 'stop'};
  static const _messages = {
    'river': [
      {
        'id': 'first',
        'room': 'river',
        'from': '@jo:example.test',
        'mine': false,
        'ts': epoch,
        'text': 'line first',
        'media': [],
        'state': 'received',
      },
    ],
  };

  Map<String, Object?> _keptNow() => {
    'me': _me,
    'account': _account,
    'verified': _verified,
    'rooms': _rooms,
    'messages': {for (final e in _messages.entries) e.key: e.value.length > kept ? e.value.sublist(e.value.length - kept) : e.value},
    'end': _end,
  };
}

void main() {
  Directory(linkedRecording).createSync(recursive: true);
  for (final id in ['first', 'second']) {
    File('$linkedRecording/shared-$id.json').writeAsStringSync(_Shared(id)._kept());
  }
  ReleasedLinked.putWhole('$linkedRecording/matrix.json', _Matrix()._keptNow());
}
