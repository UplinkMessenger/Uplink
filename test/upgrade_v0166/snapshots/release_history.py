"""Regenerate the offline profile and large writer's digest from tag v0.16.6.
Run from the repository root. Only the release's serializers are used.
"""
import hashlib
from pathlib import Path
import subprocess
import tempfile


def release(path):
    return subprocess.check_output(['git', 'show', 'v0.16.6:lib/' + path + '.dart'], text=True)


def writer(source, name):
    start = source.index('class ' + name + ' {')
    stop = source.index('\n', source.index(' toJson() =>', start))
    return source[start:stop] + '\n}\n'


def generate(folder):
    (folder / 'chat_row.dart').write_text(release('standalone/chat_row'))
    codec = release('standalone/history_codec')
    # Select the Dart path. Native page reading isn't needed for writing.
    codec = codec.replace("import 'package:flutter/foundation.dart' show kIsWeb;", '')
    codec = codec.replace("import '../compute/native_compute.dart' show HistoryRead, nativeHistoryPage;", '')
    codec += '\nconst kIsWeb = false;\ntypedef HistoryRead = ({int total, List<ChatRow> rows});\n'
    codec = codec[:codec.index('    final result = nativeHistoryPage(')] + codec[codec.index('    final decoded = _jsonUtf8Decoder.convert(rawBytes())'):]
    (folder / 'history_codec.dart').write_text(codec)
    friends = release('friends/friends')
    out = writer(friends, '_Out')
    out = '\n'.join(line for line in out.splitlines() if 'Envelope get envelope' not in line)
    dm = release('claude/claude_dm')
    record = """import 'dart:convert';
import 'chat_row.dart';
import 'history_codec.dart';
"""
    record += out + '\n' + writer(friends, '_Copy')
    record += dm[dm.index('enum ClaudeBy'):dm.index('/// One message in the chat:')]
    record += writer(dm, 'ClaudeMessage')
    record += dm[dm.index('enum ClaudeTaskStatus'):dm.index('/// What is known of one task:')]
    record += writer(dm, 'ClaudeTaskState')
    record += r"""
void main() {
  const first = 9007199254740993, at = 1763200000000;
  final message = _Out(id:'origin',address:'@river',to:'desk',words:'first',
    row:first,first:DateTime.fromMillisecondsSinceEpoch(at),next:DateTime.fromMillisecondsSinceEpoch(at+30000));
  final copy = _Copy(id:'copy',body:{'a':'@river','t':'first','i':'origin','at':at,'o':true},
    first:at,next:at+30000,tries:1,taken:at+100);
  final messages = [
    const ClaudeMessage(id:'question',by:ClaudeBy.me,text:'first',at:at),
    const ClaudeMessage(id:'answer',by:ClaudeBy.claude,text:'second',root:'question',at:at+12),
  ];
  final state = const ClaudeTaskState(task:'question',status:ClaudeTaskStatus.done,at:at+13,heard:at);
  final thread = jsonEncode({'m':[for(final m in messages) m.toJson()],'s':[state.toJson()],'a':[]});
  // Opaque public metadata only. No secret record or key material.
  final prefs = {
    'friends_out':jsonEncode([message.toJson()]),
    'copies_out':jsonEncode([copy.toJson()]),
    'friends_in':['seen-a','seen-b','seen-c'].join(','),
    'fs_old':jsonEncode({'1'.padLeft(32,'0'):{'':at}}),
    'fs_peers':'{}',
    'fs_passed':jsonEncode({'2'.padLeft(32,'0'):2}),
    for(final app in ['claude','codex','local']) '${app}_dm':thread,
    'profile_name':'Jo\ud801 Desk\udc00',
  };
  for (final n in [1,20000]) {
    final rows = [
      ChatRow(id:first, body:'first', at:at, out:true, state:'sent', mid:'origin', kept:at),
      for(var i=1;i<n;i++) ChatRow(id:first+i,body:'row $i',at:at+i,out:false,state:'received',mid:'mid-$i',kept:at+i)
    ];
    final packed = packRowsIfLarge(rows);
    final snapshot = ThreadWriteSnapshot(id:first+50000,address:'@river',made:at,unread:true,readAt:at,
      archived:false,pinned:true,muted:false,draft:'unsent',pages:packed.pages,tail:packed.tail);
    writeStandaloneStateToFile('$n.json',prefs,'[]',null,
      HistoryWriteSnapshot(nextRow:first+n,threads:[snapshot]));
  }
}
"""
    (folder / 'write.dart').write_text(record)
    subprocess.run(['dart', 'write.dart'], cwd=folder, check=True)


if __name__ == '__main__':
    here = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as directory:
        folder = Path(directory)
        generate(folder)
        (here / 'queued.json').write_bytes((folder / '1.json').read_bytes())
        digest = hashlib.sha256((folder / '20000.json').read_bytes()).hexdigest()
        (here / 'large.sha256').write_text(digest + '\n')
