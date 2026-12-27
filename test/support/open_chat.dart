import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/open_chat.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:uplink_core/uplink_core.dart' show ChatKind;

/// A phone with one conversation, and that open as its page has it (lib/chat/open_chat.dart).
class ChatPhone {
  ChatPhone(this.messages, {this.kind = ChatKind.texts}) {
    chat = OpenChat(9, limit: 120, inFront: () => inFront, onLook: () => looks++, onNews: (news) => told += news == null ? 0 : 1, letGo: (m) => gone.add(m.key));
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'markRead') marked++;
      if (call.method != 'messages') return null;
      final limit = (call.arguments as Map)['limit'] as int;
      asked.add(limit);
      final has = [for (final m in messages.take(limit)) _asSaid(m)];
      await answers?.call();
      return has;
    });
    addTearDown(chat.end);
  }

  /// The newest first.
  List<Message> messages;
  final ChatKind kind;
  late final OpenChat chat;
  bool inFront = true;

  /// What it waits for before it answers.
  Future<void> Function()? answers;

  /// How many messages it was asked for each time, and how often that they are read; how often the chat was looked at and
  /// told of something; and the messages on their way that were let go of.
  final asked = <int>[];
  int marked = 0, looks = 0, told = 0;
  final gone = <String>[];

  final app = AppState();
  Future<void> open() {
    chat.open(app, kind, folds: true, flat: false);
    return chat.look();
  }

  static Map<String, Object?> _asSaid(Message m) => {
    'id': m.id, 'kind': m.kind, 'address': m.address, 'body': m.body, 'date': m.date.millisecondsSinceEpoch, 'outgoing': m.outgoing,
    'state': m.state, 'read': m.read, 'edited': m.edited, 'original': m.original, 'notice': m.notice, 'why': m.why, 'reactions': m.reactions,
    'parts': [for (final a in m.attachments) {'id': a.id, 'type': a.type, 'name': a.name}],
  };
}

/// The rows a chat has of [messages], the newest first.
Future<List<ShownRow>> drawn(List<Message> messages, {ChatKind kind = ChatKind.texts}) async {
  final phone = ChatPhone(messages, kind: kind);
  await phone.open();
  return phone.chat.rows;
}
