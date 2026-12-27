import 'package:uplink_core/uplink_core.dart';

import 'inbox_network.dart';
import 'linked_account.dart';

/// The people and the groups of a network whose account has contacts of its own: Signal's, WhatsApp's, Matrix's and
/// Telegram's.
mixin LinkedPeople on LinkedAccount {
  // --- people --------------------------------------------------------------------------------------------------------

  /// What someone is called whom nothing names.
  String get nameless => untitled(isGroup: false);
  String get someone => 'Someone on $name';

  @override
  bool hasContact(String chatId) => linkedHasContact(id: chatId, me: myServiceId, contact: people[chatId]?.contact ?? false);

  @override
  List<InboxContact> get contacts {
    assert(() {
      InboxNetwork.debugContactLists++;
      return true;
    }());
    final ids = linkedContacts(
      rows: [for (final p in people.values) (id: p.id, name: p.name, contact: p.contact)],
      me: myServiceId,
      nameless: nameless,
    );
    return [for (final id in ids) contactOf(people[id]!)];
  }

  InboxContact contactOf(LinkedFace it) => InboxContact(
    network: id,
    id: it.id,
    name: it.name.isEmpty ? nameless : it.name,
    number: orNull(it.phone),
    avatar: faceOf(it.id),
    handle: orNull(it.handle),
  );

  @override
  InboxContact? directContact(InboxChat chat) => directContactFor(chat, chat.id);

  /// Some services name the person separately from the chat.
  InboxContact? directContactFor(InboxChat chat, String who) {
    if (!linkedOtherPerson(who, myServiceId)) return null;
    final it = people[who];
    return InboxContact(network: id, id: who, name: chat.title, avatar: chat.avatar, number: orNull(it?.phone ?? ''), handle: orNull(it?.handle ?? ''));
  }

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    if (!linkedQueryAllowed(state, acceptsLookup(query))) return const [];
    final me = myServiceId;
    final end = went(await does((core, on, number) => core.linkedLookUp(network: on, number: number, query: query)), gone: 'Nobody was found.');
    final visible = linkedLookupReply((
      view: state, before: me, current: myServiceId, hidden: hiddenFromDirectory.toList(), people: [for (final p in end.people) p.id],
    ));
    return [for (final i in visible) _lookupContact(end.people[i])];
  }

  /// The chat with someone, which is in the list from the first message sent.
  InboxContact _lookupContact(LinkedPerson it) =>
      InboxContact(network: id, id: it.id, name: it.name, handle: orNull(it.handle), number: orNull(it.phone), fromLookup: true);

  @override
  Future<String?> chatWith(InboxContact contact) async {
    if (!mayOpenContact(contact)) return null;
    final end = await does((core, on, number) => core.linkedOpenDirect(network: on, number: number, who: contact.id, name: contact.name));
    return linkedDirectResult(chat: end.chat, refused: end.refusal != null, hidden: hiddenFromDirectory.contains(end.chat));
  }

  // --- profiles ------------------------------------------------------------------------------------------------------

  @override
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) async {
    if (!linkedProfileAllowed(supported: hasProfiles, view: state, user: user, username: username)) return null;
    final end = await does((core, on, number) => core.linkedProfile(network: on, number: number, workspace: '', who: user, username: username));
    final it = end.people.firstOrNull;
    return it == null ? null : profile(it);
  }

  InboxProfile profile(LinkedPerson it) {
    final identity = linkedIdentity(name: it.name, phone: it.phone, handle: it.handle);
    return InboxProfile(
      network: id,
      id: it.id,
      name: identity.name,
      username: identity.username,
      bio: it.status,
      status: it.statusEmoji,
      avatar: it.picture ?? faceOf(it.id),
      number: it.phone,
      bot: it.bot,
      seen: it.bot ? '' : (presenceOf(it.id)?.words() ?? ''),
    );
  }

  /// This account's own profile, as its other devices have it.
  @override
  Future<InboxProfile?> ownProfile() async => switch (myServiceId) {
      final me? when me.isNotEmpty => profileOf(user: me),
      _ => null,
  };

  // --- blocking ------------------------------------------------------------------------------------------------------

  /// Blocked at the network itself, then in Uplink's list. The chat with someone has the person's own id.
  @override
  Future<void> block(String chatId, {required String name, bool on = true}) async {
      if (canBlock) went(await does((core, to, number) => core.linkedBlock(network: to, number: number, who: chatId, on: on)), gone: 'Only a person can be blocked');
      await super.block(chatId, name: name, on: on);
  }

  @override
  Future<void> refreshBlocked() async {
      if (!linkedQueryAllowed(state, canBlock)) return;
      final end = await does((core, on, number) => core.linkedBlocked(on, number));
      if (end.refusal != null) return;
      // Where there are more than were given, those that are missing may still be blocked.
      takeBlocked({for (final it in end.people) it.id: it.name.isEmpty ? it.phone : it.name}, whole: end.next.isEmpty);
  }

  // --- groups --------------------------------------------------------------------------------------------------------

  @override
  Future<GroupDetails?> groupDetails(String chatId) async {
      final end = await does((core, on, number) => core.linkedGroup(network: on, number: number, chat: chatId));
      return switch (end.refusal) {
        .away || .chatGone => null,
        _ => _detailsOf(went(end).group),
      };
  }

  /// Changes a group at the network, so that everyone in it sees it. Gives none where this account is no longer in it.
  @override
  Future<GroupDetails?> changeGroup(String chatId, GroupChange change) async {
      if (!linkedQueryAllowed(state, true)) throw StateError(notThere);
      if (change.isEmpty) return groupDetails(chatId);
      final end = went(await does((core, on, number) => core.linkedChangeGroup(network: on, number: number, chat: chatId, change: change.value)));
      return _detailsOf(end.group);
  }

  GroupDetails? _detailsOf(LinkedGroup? it) {
      if (it == null) return null;
      List<GroupPerson> all(List<LinkedPerson> of) => [
        for (final p in of)
          GroupPerson(
            id: p.id,
            name: p.name.isNotEmpty ? p.name : (p.id == it.me ? 'You' : someone),
            number: orNull(p.phone),
            admin: p.admin,
            owner: p.owner,
            me: p.id == it.me,
          ),
      ];
      return GroupDetails(
        title: it.title.isEmpty ? untitled(isGroup: true) : it.title,
        description: it.description,
        photo: it.picture,
        timer: it.timer,
        people: all(it.people),
        pending: all(it.pending),
        requesting: all(it.requesting),
        admin: it.admin,
        editInfoAdminsOnly: it.adminsEdit,
        addPeopleAdminsOnly: it.adminsAdd,
        announcementsOnly: it.adminsWrite,
        inviteLink: it.inviteLink,
        supports: switch (it.changes) {
          .nothing => const {},
          .leaving => const {GroupFeature.leave},
          .all => GroupFeature.values.toSet(),
        },
        canEditInfo: it.canEdit,
        canAddPeople: it.canAdd,
        canRemovePeople: it.canRemove,
        canSetAdmins: it.canSetAdmins,
        canChangeRules: it.canSetRules,
        memberCount: it.members,
    );
  }
}
