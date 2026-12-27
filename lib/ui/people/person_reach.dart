import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';

import '../../art/app_icon.dart';
import '../../friends/friends.dart';
import '../../inbox/inbox.dart';
import '../../inbox/people.dart';
import '../../sms.dart';
import 'blocking.dart';
import '../common/common.dart';
import '../inbox/inbox_ui.dart' show inboxMark, openInboxChat;
import '../shell/shell.dart';
import '../chat/notes_screen.dart';

/// A new chat with the person a conversation is with, the other ways they can be reached: from a texts
/// conversation their Telegram or Signal, from a Telegram chat their number or their Signal, and so on. They are found
/// as Contacts finds them (lib/inbox/people.dart): the same number, or the same full name nobody else has.

/// Every way to reach [who] but the one their conversation is on.
Future<List<Reach>> otherReaches(BlockTarget who) async {
  final contacts = [for (final n in Inbox.instance.ready) ...n.contacts];
  final network = who.network;
  String? number;
  InboxContact? here;
  if (network == null) {
    number = who.id;
  } else {
    final listed = network.contacts;
    final index = core.screenPersonIndex([for (final c in listed) c.id], who.id);
    here = index == null ? null : listed[index];
    number = here?.number;
  }
  // A network's contact with no number: the phone's contact of the same name gives one, where there is just one.
  final phone = <PhoneContact>[];
  final reach = core.screenReach(number: number, remote: Sms.remote, search: Sms.can('searchContacts'));
  if (reach.number case final known?) {
    phone.add(PhoneContact(address: known, name: who.name));
  } else if (reach.lookup) {
    try {
      final found = await Sms.instance.searchContacts(who.name);
      final number = core.contactNumber(who.name, [for (final c in found) (name: c['name'] ?? '', address: c['address'] ?? '')]);
      if (number != null) phone.add(PhoneContact(address: number, name: who.name));
    } catch (_) {}
  }
  final people = gather(phone, contacts);
  final other = core.contactOthers(
    network: network?.id,
    id: who.id,
    name: who.name,
    listed: here != null,
    all: [
      for (final s in people) (name: s.name, reaches: [for (final r in s.reaches) (network: r.contact?.network, id: r.contact?.id ?? r.address!)]),
    ],
  );
  if (other == null) return const [];
  return [for (final i in other.reaches) people[other.person].reaches[i]];
}

/// The menu's lines for [reaches]: one a way, each opening a chat with them there.
List<Choice> reachChoices(BuildContext context, String name, List<Reach> reaches) {
  final friends = core.screenReachFriends([for (final r in reaches) r.address], [for (final f in Friends.instance.friends) f.address]);
  return [
    for (final (i, r) in reaches.indexed)
      if (r.contact == null)
        friends[i]
            ? Choice('New chat on Uplink', Lucide.userCheck, () => openReach(context, name, r), hint: '${r.address} · over the internet')
            : Choice('New text message', Lucide.messageSquare, () => openReach(context, name, r), hint: r.address)
      else
        Choice(
          'New chat on ${Inbox.instance.named(r.contact!.network)?.name ?? r.contact!.network}',
          Lucide.messageSquare,
          () => openReach(context, name, r),
          mark: Inbox.instance.named(r.contact!.network) == null ? null : inboxMark(Inbox.instance.named(r.contact!.network)!, size: 20),
          hint: r.contact!.handle ?? r.contact!.number ?? r.contact!.name,
        ),
  ];
}

/// Opens the chat with [name] by [r]: a conversation of texts, or a chat on the network, made there where there is
/// none yet. In the app's frame it takes the pane; on its own it opens over the page.
Future<void> openReach(BuildContext context, String name, Reach r) async {
  try {
    final c = r.contact;
    if (c == null) {
      final person = Person(address: r.address!, name: name);
      final thread = await Sms.instance.threadFor([person.address]);
      if (!context.mounted) return;
      final shell = AppShell.maybeOf(context);
      if (shell != null) return shell.openThread(thread, [person]);
      push<void>(context, (_) => conversationPage(thread: thread, people: [person]));
      return;
    }
    final network = Inbox.instance.named(c.network);
    if (network == null) return toast(context, 'That network is no longer connected.');
    final account = network.account;
    final chat = await network.chatWith(c);
    if (!context.mounted) return;
    if (!core.screenContactCurrent(identical(network, Inbox.instance.named(c.network)), account == network.account)) {
      toast(context, 'The account changed. Choose the contact again.');
      return;
    }
    if (chat == null) {
      toast(context, 'Couldn\'t start a chat with $name on ${network.name}');
      return;
    }
    final chats = network.chats;
    final index = core.screenPersonIndex([for (final x in chats) x.id], chat);
    openInboxChat(context, network, index == null ? InboxChat(network: network.id, id: chat, title: c.name, date: DateTime.now(), avatar: c.avatar) : chats[index]);
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t start that chat: ${plainError(e)}');
  }
}
