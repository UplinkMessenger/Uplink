import 'package:uplink_core/uplink_core.dart' as core;

/// One message in a conversation.
class ChatRow {
  ChatRow({required this.id, required this.body, required this.at, required this.out, required this.state, this.notice, this.mid, this.kept});
  final int id;
  final String body;

  /// When it was written or came in, in milliseconds.
  final int at;

  /// Whether it is ours.
  final bool out;

  /// 'sending', 'sent', 'delivered' or 'failed' for ours; 'received' for theirs.
  String state;

  /// A line about the conversation rather than a message: `call` for a call's (GMFB-28).
  final String? notice;

  /// The message's own name: its envelope's id, the same on every device of the account, so its copy or a handover of
  /// it is known for the message that is here, whenever each device holds it (`UsernameChats.textOut`, `textIn`,
  /// `keepHistory`). Null for one kept by a build from before names, or handed over by one, until it is handed over
  /// with its name; and for one that was handed over cut short, which is not the whole message.
  String? mid;

  /// When this device kept it, by its own clock in milliseconds, never the same for two rows of one store
  /// (`UsernameChats._keptNow`): what a device catching up is answered by (`UsernameChats.history`), which [at] can't
  /// be, since a message may reach a device long after it was written. Null for a row from before kept times: when it
  /// was written stands for it.
  int? kept;

  /// When it was kept, for what is asked by that: for a row from before kept times, when it was written.
  int get keptAt => kept ?? at;

  /// Whether it is a message another device of the account is handed (`UsernameChats.history`): not a line about a
  /// call, nor one that never went or is still on its way.
  bool get handed => notice == null && state != 'failed' && state != 'sending' && body.isNotEmpty;

  /// `m` and `k` are written only where there is one, and read where they are: a file from before has neither, and a
  /// build from before reads everything else of a file that has them.
  Map<String, Object?> toJson() => {'i': id, 'b': body, 't': at, 'o': out, 's': state, 'n': ?notice, 'm': ?mid, 'k': ?kept};

  factory ChatRow.fromJson(Map j) => ChatRow(
        id: (j['i'] as num).toInt(),
        body: '${j['b']}',
        at: (j['t'] as num).toInt(),
        out: j['o'] == true,
        state: internChatRowState(j['s']),
        notice: _internChatRowNotice(j['n']),
        mid: j['m'] as String?,
        kept: (j['k'] as num?)?.toInt(),
      );

  /// One the core read.
  factory ChatRow.of(core.HistoryRow r) => ChatRow(
        id: r.id,
        body: r.body,
        at: r.at,
        out: r.out,
        state: internChatRowState(r.state),
        notice: _internChatRowNotice(r.notice),
        mid: r.mid,
        kept: r.kept,
      );
}

/// Interns the small closed set of message states so 100k rows do not retain 100k separate `'received'`/`'sent'` strings.
String internChatRowState(Object? value) => switch (value) {
      'received' => 'received',
      'sent' => 'sent',
      'delivered' => 'delivered',
      'failed' => 'failed',
      'sending' => 'sending',
      final other => '$other',
    };

/// Interns the common `'call'` notice value.
String? _internChatRowNotice(Object? value) {
  if (value == null) return null;
  if (value is! String) throw const FormatException('Invalid row notice');
  return value == 'call' ? 'call' : value;
}
