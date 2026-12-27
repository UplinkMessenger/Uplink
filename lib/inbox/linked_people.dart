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
  bool hasContact(String chatId) => chatId != myServiceId && (people[chatId]?.contact ?? false);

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
  InboxContact? directContact(InboxChat chat) {
    if (chat.id == myServiceId) return null;
    final it = people[chat.id];
    return InboxContact(network: id, id: chat.id, name: chat.title, avatar: chat.avatar, number: orNull(it?.phone ?? ''), handle: orNull(it?.handle ?? ''));
  }

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    if (state != .ready || !acceptsLookup(query)) return const [];
    final me = myServiceId, hidden = hiddenFromDirectory;
    final end = went(await does((core, on, number) => core.linkedLookUp(network: on, number: number, query: query)), gone: 'Nobody was found.');
    if (state != .ready || me != myServiceId) return const [];
    return [
      for (final it in end.people)
        if (!hidden.contains(it.id))
          InboxContact(network: id, id: it.id, name: it.name, handle: orNull(it.handle), number: orNull(it.phone), fromLookup: true),
    ];
  }

  /// The chat with someone, which is in the list from the first message sent.
  @override
  Future<String?> chatWith(InboxContact contact) async {
    if (state != .ready || contact.network != id || hiddenFromDirectory.contains(contact.id)) return null;
    final end = await does((core, on, number) => core.linkedOpenDirect(network: on, number: number, who: contact.id, name: contact.name));
    return end.refusal == null && !hiddenFromDirectory.contains(end.chat) ? end.chat : null;
  }

  // --- profiles ------------------------------------------------------------------------------------------------------

  @override
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) async {
    if (!hasProfiles || (user.isEmpty && username.isEmpty) || state != .ready) return null;
    final end = await does((core, on, number) => core.linkedProfile(network: on, number: number, workspace: '', who: user, username: username));
    final it = end.people.firstOrNull;
    return it == null ? null : profile(it);
  }

  InboxProfile profile(LinkedPerson it) => InboxProfile(
    network: id,
    id: it.id,
    name: it.name == it.phone ? '' : it.name,
    username: it.handle.startsWith('@') ? it.handle.substring(1) : it.handle,
    bio: it.status,
    status: it.statusEmoji,
    avatar: it.picture ?? faceOf(it.id),
    number: it.phone,
    bot: it.bot,
    seen: it.bot ? '' : (presenceOf(it.id)?.words() ?? ''),
  );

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
    if (!canBlock || state != .ready) return;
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
    if (state != .ready) throw StateError(notThere);
    if (change.isEmpty) return groupDetails(chatId);
    final what = (
      title: change.title,
      description: change.description,
      picture: change.photo,
      timer: change.timer,
      add: change.add,
      remove: change.remove,
      admin: change.admin,
      unadmin: change.unadmin,
      adminsWrite: change.announcementsOnly,
      adminsEdit: change.editInfoAdminsOnly,
      adminsAdd: change.addPeopleAdminsOnly,
      leave: change.leave,
    );
    final end = went(await does((core, on, number) => core.linkedChangeGroup(network: on, number: number, chat: chatId, change: what)));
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
