// A made-up group chat, "Film club", for tests of group conversations.
// It keeps what was sent and typed in lists, and sends nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/groups.dart';

class _Port extends Fake implements GroupsPort {}

/// A single group held on the phone, with no online peers.
class ChatGroup extends Groups {
  ChatGroup(int thread) : super(_Port()) {
    group = Group(
      id: 'demo-group',
      name: 'Film club',
      v: 1,
      thread: thread,
      members: const [
        GroupMember(id: 'local', key: '', name: 'Me', me: true),
        GroupMember(id: 'demo-maya', key: '', address: '+15550100199', name: 'Maya'),
      ],
    );
    Groups.instance = this;
    addTearDown(() {
      Groups.instance = null;
      dispose();
    });
  }
  late final Group group;
  final typing = <(String, bool)>[];
  final sent = <(String, String)>[];
  bool connected = true;
  @override
  Group? of(String id) => id == group.id ? group : null;
  @override
  Group? ofThread(int thread) => thread == group.thread ? group : null;
  @override
  Future<void> sendTyping(String id, bool on) async => typing.add((id, on));
  @override
  Future<bool> sendText(String id, String words) async {
    sent.add((id, words));
    return connected;
  }
}
