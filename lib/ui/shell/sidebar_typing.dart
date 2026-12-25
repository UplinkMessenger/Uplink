import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../friends/groups.dart';
import '../../inbox/inbox.dart';
import '../../inbox/workspaces.dart';
import '../../sms.dart';
import '../../chat/typing.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';

/// The composer's quill, without displacing the last message or unread badge.
class SidebarTyping extends StatelessWidget {
  const SidebarTyping._(this.changes, this.names);
  final Listenable changes;
  final List<String> Function() names;

  static Widget? conversation(Conversation c) {
    if (c.blocked) return null;
    final group = Groups.instance.ofThread(c.id);
    final id = group?.id ?? c.groupId;
    if (id != null) {
      if (group?.gone == true) return null;
      final chat = Typing.groupChat(id);
      return SidebarTyping._(
        Typing.instance,
        () => [for (final who in Typing.instance.inChat(chat)) group?.member(who)?.label ?? 'Someone'],
      );
    }
    if (c.people.length != 1) return null;
    final friend = c.people.single;
    final chat = Typing.friendChat(friend.address);
    return SidebarTyping._(Typing.instance, () => [if (Typing.instance.inChat(chat).isNotEmpty) friend.label]);
  }

  static Widget space(VoiceChannel channel) {
    final voice = Voice.instance;
    final chat = voice.heldHangout(channel)?.typingChat ?? Typing.roomChat(channel.chatRoom);
    return SidebarTyping._(Typing.instance, () => Typing.instance.inChat(chat).map(voice.nameOf).toList());
  }

  static Widget? workspace(InboxNetwork network, String chat) {
    final workspace = workspacesOf(network);
    if (workspace == null) return null;
    return SidebarTyping._(network.changesFor(chat), () => workspace.typingIn(chat));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changes,
    builder: (context, _) {
      final words = typingWords(names());
      if (words.isEmpty) return const SizedBox.shrink();
      return Semantics(
        label: words,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: TypingQuill(color: context.tokens.color('app-ink-2')),
        ),
      );
    },
  );
}
