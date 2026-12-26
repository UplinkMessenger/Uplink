import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../net/net.dart';
import '../sms.dart';
import 'friends.dart';
import 'friends_host.dart';

/// One member of a group: who they are to the routes ([id], the name of their [key]), the number the group lists them
/// under, and who they are to this phone: the address they are shown under and the contact it is.
class GroupMember {
  const GroupMember({required this.id, required this.key, this.address = '', String? shown, this.name, this.photo, this.admin = false, this.me = false}) : shown = shown ?? address;
  final String id;
  final String key;

  /// The address the group's record lists them under: its admin's word, which goes back into the record as it is
  /// changed ([Group.state]). Never what they are shown as.
  final String address;

  /// The address they are shown under (android Groups.shownAddress): this phone's own record for their key, else the
  /// listed one where it is nobody's here, else one that is nobody's ("Someone"). Never a number this phone holds a
  /// record for, nor an @name, unless it is theirs: a stranger may be listed under Mom's number. [name] and
  /// [photo] are the contact this one is.
  final String shown;
  final String? name;
  final String? photo;

  /// Whether they are an admin of the group, and whether this member is this phone.
  final bool admin;
  final bool me;

  /// What they are called in a line about the group.
  String get label => me ? 'You' : (name ?? (shown.isEmpty ? 'Someone' : shown));

  /// Shown under a stand-in that is nobody's (android Groups.memberAddress): no address of theirs is known here.
  bool get standIn => shown.endsWith('@member.ghost-sms.com');

  /// As the screens draw a person: under the address they are shown by, never the listed one.
  Person get person => Person(address: shown, name: name, photo: photo);

  /// A member as the phone gives one (android Groups.view).
  factory GroupMember.from(Map m) => GroupMember(
        id: m['id'] as String,
        key: (m['key'] as String?) ?? '',
        address: (m['address'] as String?) ?? '',
        shown: m['shown'] as String?,
        name: m['name'] as String?,
        photo: m['photo'] as String?,
        admin: m['admin'] == true,
        me: m['me'] == true,
      );
}

/// A group of friends as this phone holds it (android Groups.view).
class Group {
  const Group({required this.id, required this.name, required this.v, required this.thread, required this.members, this.gone = false});
  final String id;
  final String name;

  /// How many times it has been changed: a later state is one with a higher count.
  final int v;

  /// Its conversation on this phone.
  final int thread;
  final List<GroupMember> members;

  /// This phone left it or was taken out: its conversation is kept, and nothing more is written in it.
  final bool gone;

  /// The member with [id]; this phone's own; everyone else; and whether this phone may change the group.
  GroupMember? member(String id) => members.where((m) => m.id == id).firstOrNull;
  GroupMember? get mine => members.where((m) => m.me).firstOrNull;
  List<GroupMember> get others => members.where((m) => !m.me).toList();
  bool get amAdmin => !gone && (mine?.admin ?? false);

  /// What it goes by: its name, or its people where it has none.
  String get title => name.isNotEmpty ? name : Conversation.peopleTitle([for (final m in others) m.person]);

  factory Group.from(Map m) => Group(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? '',
        v: (m['v'] as num?)?.toInt() ?? 1,
        thread: (m['thread'] as num?)?.toInt() ?? -1,
        gone: m['gone'] == true,
        members: [for (final x in (m['members'] as List? ?? const [])) GroupMember.from(x as Map)],
      );
}

/// What [Groups] stands on: the friends they are made of, and the phone. The app's own is [_AppPort]; a test gives several
/// of its own.
abstract class GroupsPort {
  /// The core they run in, which [Friends] are started in first: whose routes they go by, and who is a friend.
  AppCore get seat;

  /// This phone's name to the routes; null until they are set up.
  String? get me;

  /// The records (android Groups.kt): read, a new one of this phone's making, a person as a member, kept. A group is kept as
  /// it is told: `{id, name, v, members: [{i, k, a}], admins: [i]}`, and `gone` where this phone is in it no more.
  Future<List<Group>> groups();
  Future<Map<String, dynamic>> draft(String id, String name, List<String> addresses);
  Future<Map<String, dynamic>> member(String address);
  Future<Group> save(Map<String, dynamic> state);

  /// What members are still owed, as it was last kept; and keeping it.
  Future<String?> owed();
  Future<void> keepOwed(String owed);

  /// What is written in a group, kept in its conversation.
  Future<int> storeOut(String id, String words);
  Future<void> rowState(int row, String state);
  Future<void> storeIn(String id, String from, String words, int at);
  Future<void> note(String id, String words);
}

/// Groups of friends: a name, members and admins, held on each member's phone and changed only by an admin. It is not a
/// group text: what is written in it goes to each member by the app's routes (lib/net), sealed with that pair's key, and
/// never as an MMS; its conversation on the phone is its own (android Groups.kt).
///
/// The core has the rules of it (native/core/src/friends/groups.rs): how a group is told and changed, and what a member was
/// not handed and is owed. This tells it what the person does, and has the groups as the phone holds them, for the screens.
class Groups extends ChangeNotifier {
  Groups(this.port);

  static Groups? _instance;
  static Groups get instance => _instance ??= Groups(_AppPort());

  /// A stand-in for the app's own, for a test of a screen; null puts the app's own back.
  @visibleForTesting
  static set instance(Groups? g) => _instance = g;

  final GroupsPort port;
  final Map<String, Group> _by = {};
  AppCore? _seat;
  core.CorePart? _part;

  static const _owed = 'groups_owed';

  /// Starts the groups in the core, after friends: it reads them from the phone. Once.
  Future<void> start() async {
    if (_seat != null) return;
    final seat = _seat = port.seat..groups = this;
    String? owed;
    try {
      owed = await port.owed();
    } catch (_) {}
    if (_seat == null) return;
    final read = _read = Completer<void>();
    seat.running.add(
      _part = core.CorePart(
        kept: {_owed: owed ?? ''},
        keep: (_, value) => port.keepOwed(value).ignore(),
        begin: (core) {
          if (port.me case final me?) core.signedIn(me).ignore();
          core.groupsBegin().ignore();
        },
      ),
    );
    await read.future;
  }

  /// Done once the phone's groups were read.
  Completer<void>? _read;

  Future<void> shutdown() async {
    final seat = _seat;
    if (seat == null) return;
    _seat = null;
    if (identical(seat.groups, this)) seat.groups = null;
    _by.clear();
    if (_part case final part?) {
      seat.running.remove(part);
      await seat.running.groupsEnd().catchError((_) {});
    }
    _part = null;
  }

  // --- what the core asks of the phone's records -----------------------------------------------------------------------

  Future<List<core.GroupRecord>> records() async {
    try {
      final all = await port.groups();
      _by
        ..clear()
        ..addEntries(all.map((g) => MapEntry(g.id, g)));
    } finally {
      notifyListeners();
      if (_read case final read? when !read.isCompleted) read.complete();
    }
    return [for (final g in _by.values) _record(g)];
  }

  Future<core.GroupRecord> save(core.GroupRecord it) async {
    final group = await port.save({
      'id': it.id,
      'name': it.name,
      'v': it.v,
      'members': [for (final m in it.members) {'i': m.id, 'k': m.key, 'a': m.address}],
      'admins': [for (final m in it.members) if (m.admin) m.id],
      if (it.gone) 'gone': true,
    });
    _by[group.id] = group;
    notifyListeners();
    return _record(group);
  }

  static core.GroupRecord _record(Group g) => (
    id: g.id,
    name: g.name,
    v: g.v,
    gone: g.gone,
    members: [for (final m in g.members) (id: m.id, key: m.key, address: m.address, name: m.name ?? m.shown, admin: m.admin, me: m.me)],
  );

  /// A group, and a member, as the phone gives one that is not kept yet.
  core.GroupRecord read(Map<String, dynamic> state) {
    final admins = state['admins'] as List;
    return (
      id: state['id'] as String,
      name: state['name'] as String,
      v: (state['v'] as num).toInt(),
      gone: false,
      members: [for (final m in state['members'] as List) readMember(m as Map, admin: admins.contains(m['i']))],
    );
  }

  core.GroupMember readMember(Map m, {bool admin = false}) =>
      (id: m['i'] as String, key: m['k'] as String, address: (m['a'] as String?) ?? '', name: '', admin: admin, me: m['i'] == port.me);

  // --- what the screens ask -------------------------------------------------------------------------------------------

  /// Every group held, left or not; the one with [id]; and the one whose conversation is [thread].
  List<Group> get all => _by.values.toList();
  Group? of(String id) => _by[id];
  Group? ofThread(int thread) => _by.values.where((g) => g.thread == thread).firstOrNull;

  /// Whether what is written in a group can go now.
  bool get online => _seat?.friends?.online ?? false;

  // --- making and changing --------------------------------------------------------------------------------------------

  /// Has the core do something a person asked for. Throws what it says where that is not to be.
  Future<String?> _do(Future<void> Function(core.Core core, int ticket) what) async {
    final Did(:went, :said) = await _seat?.doing(what) ?? (went: false, said: null);
    if (!went) throw said == null ? const core.CoreRefusal('the group') : StateError(said);
    return said;
  }

  /// Makes a group called [name] out of friends at [addresses]. This phone is its admin.
  Future<Group> create(String name, List<String> addresses) async => _by[await _do((core, ticket) => core.groupMake(ticket: ticket, name: name, addresses: addresses))]!;

  /// Names the group for everyone in it.
  Future<void> rename(String id, String name) => _do((core, ticket) => core.groupRename(ticket: ticket, id: id, name: name));

  /// Adds a friend at [address] to the group, and takes a member out of it.
  Future<void> add(String id, String address) => _do((core, ticket) => core.groupAdd(ticket: ticket, id: id, address: address));
  Future<void> remove(String id, String member) => _do((core, ticket) => core.groupRemove(ticket: ticket, id: id, member: member));

  /// Makes a member an admin, or no longer one.
  Future<void> setAdmin(String id, String member, bool admin) => _do((core, ticket) => core.groupSetAdmin(ticket: ticket, id: id, member: member, admin: admin));

  /// Leaves the group. Its conversation is kept.
  Future<void> leave(String id) => _do((core, ticket) => core.groupLeave(ticket, id));

  // --- what goes -----------------------------------------------------------------------------------------------------

  /// Tells the members of group [id] who are using the app now that this device is typing there ([on]) or stopped
  /// (lib/chat/typing.dart): no answer asked, nothing kept, nobody away sent it (Friends.hereNow says why).
  Future<void> sendTyping(String id, bool on) async => _seat?.running.groupTypes(id, on).ignore();

  /// Sends [words] to a group. False, with nothing kept, where this phone is not in it or no route that costs
  /// nothing is up: the caller says so. True once they are kept in its conversation: sent where a route took them
  /// for at least one member (or there is nobody else in it), failed where none did.
  Future<bool> sendText(String id, String words) async => (await _seat?.doing((core, ticket) => core.groupSend(ticket: ticket, id: id, words: words)))?.went ?? false;
}

/// The app's own: the routes as the app holds them and the phone.
class _AppPort implements GroupsPort {
  @override
  AppCore get seat => Friends.instance.port.seat;
  @override
  String? get me => Net.instance.id;

  @override
  Future<List<Group>> groups() async => [for (final m in await Sms.instance.groups()) Group.from(m)];
  @override
  Future<Map<String, dynamic>> draft(String id, String name, List<String> addresses) async => (jsonDecode(await Sms.instance.groupDraft(id, name, addresses)) as Map).cast<String, dynamic>();
  @override
  Future<Map<String, dynamic>> member(String address) async => (jsonDecode(await Sms.instance.groupMember(address)) as Map).cast<String, dynamic>();

  @override
  Future<Group> save(Map<String, dynamic> state) async {
    final group = Group.from(await Sms.instance.groupSave(jsonEncode(state)));
    // Its members are people the routes reach from now on: read before anything is sent to one.
    await Net.instance.refresh();
    return group;
  }

  @override
  Future<String?> owed() async => (await Sms.instance.prefs())['groups_owed'];
  @override
  Future<void> keepOwed(String owed) => Sms.instance.setPref('groups_owed', owed);

  @override
  Future<int> storeOut(String id, String words) => Sms.instance.groupTextOut(id, words);
  @override
  Future<void> rowState(int row, String state) => Sms.instance.groupTextState(row, state);
  @override
  Future<void> storeIn(String id, String from, String words, int at) => Sms.instance.groupTextIn(id, from, words, at);
  @override
  Future<void> note(String id, String words) => Sms.instance.groupNote(id, words);
}
