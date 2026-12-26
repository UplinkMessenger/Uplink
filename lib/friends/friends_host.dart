import 'dart:async';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' hide GroupMember;
import 'package:uplink_core/uplink_core.dart' as core show GroupMember;
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

import '../app/sounds.dart';
import '../chat/here.dart';
import '../chat/typing.dart';
import '../net/switchboard.dart';
import 'friends.dart';
import 'groups.dart';

/// What came of something a person asked for: whether it went, and why it did not, or which group it made.
typedef Did = ({bool went, String? said});

/// What the core asks for the messages of [Friends] and [Groups], answered by what those stand on.
mixin FriendsHost implements Host {
  /// Those that run in this core. A question that comes when they no longer do is not answered.
  Friends? friends;
  Groups? groups;

  Core get running;

  /// A friend by username wrote in a conversation kept here ([thread]); and one was read on another device of the account.
  void Function(int thread, String words, {Object? score})? onNotice;
  void Function(int thread)? onNoticeGone;

  Friends get _friends => friends ?? (throw const CoreRefusal('Friends are not started'));
  FriendsPort get _port => _friends.port;
  Groups get _groups => groups ?? (throw const CoreRefusal('Groups are not started'));
  GroupsPort get _phone => _groups.port;

  // --- what a person did ---------------------------------------------------------------------------------------------

  final _doing = <int, ({Completer<Did> done, bool kept})>{};
  int _tickets = 0;

  /// Has the core do [what], and gives what came of it. Where the core had to begin again meanwhile, it did not go; but with
  /// [keeps] it did once the core had taken it, as it goes on with that from what it kept.
  Future<Did> doing(Future<void> Function(Core core, int ticket) what, {bool keeps = false}) {
    friends?.lookAtRoutes();
    final ticket = ++_tickets, done = Completer<Did>();
    _doing[ticket] = (done: done, kept: false);
    what(running, ticket).then((_) {
      if (_doing.containsKey(ticket)) _doing[ticket] = (done: done, kept: keeps);
    }, onError: (_) => friendsDid(ticket: ticket, went: false));
    return done.future;
  }

  @override
  void friendsDid({required int ticket, required bool went, String? said}) => _doing.remove(ticket)?.done.complete((went: went, said: said));

  /// Nobody will say any more what came of what was asked so far.
  void letGo() {
    for (final (:done, :kept) in _doing.values) {
      done.complete((went: kept, said: null));
    }
    _doing.clear();
  }

  // --- the routes ----------------------------------------------------------------------------------------------------

  static const _unknown = (known: false, sent: false, held: false, acked: false, waits: false, why: <String>[]);

  /// What became of what was given to the routes. Where they fail, none has taken it.
  static Future<NetSent> _sent(Envelope envelope, Future<Delivery> Function() send, {bool Function()? waits}) async {
    Delivery it;
    try {
      it = await send();
    } catch (_) {
      it = Delivery(envelope.id);
    }
    return (known: true, sent: it.sent, held: it.handed == Handed.held, acked: it.acked, waits: waits?.call() ?? false, why: it.tried);
  }

  @override
  Future<NetSent> netSend({required String to, required Uint8List envelope, required bool metered}) async {
    final peer = _port.peer(to), said = Envelope.decode(envelope);
    if (peer == null || said == null) return _unknown;
    return _sent(said, () => _port.send(peer, said, metered: metered), waits: () => _port.waitingAtRelay(to));
  }

  @override
  void netSendNow(String to, Uint8List envelope) {
    if (Friends.hereNow(to)) netSend(to: to, envelope: envelope, metered: false).ignore();
  }

  @override
  Future<NetSent> netSendOwn({required Uint8List envelope, required bool hub, String? room, required bool relay}) async {
    final said = Envelope.decode(envelope);
    return said == null ? _unknown : _sent(said, () => _port.sendMine(said, hubOnly: hub, room: room, relay: relay));
  }

  @override
  void friendWake(String id, String address) {
    final peer = _port.peer(id);
    if (peer == null) return;
    // To the number of the record, whatever address the routes have for them.
    final to = Peer(id: id, key: peer.key, address: address, name: peer.name);
    _port.send(to, Envelope(kind: 'wake', ack: false), metered: true, sealed: false, only: {'sms'}).ignore();
  }

  @override
  Future<bool> relayAnswers() => _port.probe();

  @override
  void friendsHearAgain() => friends?.hearAgain();

  // --- who is who ----------------------------------------------------------------------------------------------------

  @override
  Future<FriendRecords> friendRecords() => _friends.records();
  @override
  void friendSet(String address, Stands stands) => _port.setFriend(address, Friends.nameOf(stands)).ignore();
  @override
  Future<bool> friendOfferKeys(String address) => _friends.offerKeys(address);

  @override
  Future<String?> deviceVouch(String device, String hub) => _port.vouch(device, hub);
  @override
  Future<List<String>?> devicesListed() => _port.listedDevices();
  @override
  void historySent(String name) => _friends.historySent(name);

  @override
  Future<List<SpaceRead>> spacesReadMarks() async => [for (final MapEntry(:key, :value) in (Friends.spaceMarks?.call() ?? const {}).entries) (seed: key, at: value)];
  @override
  Future<bool> spaceRead(String seed, int at) async => Friends.spaceRead?.call(seed, at) ?? false;

  // --- what is kept with the phone's messages, and what is shown ---------------------------------------------------------

  /// What the phone is keeping or has kept of late, by its name. The core asks again where it heard nothing for a minute, or
  /// had to begin again, and the phone keeps a text as often as it is told to.
  final _keeping = <String, Future<Object?>>{};

  Future<Object?> _once(String id, Future<Object?> Function() keep) async {
    if (_keeping.length > 1000) _keeping.remove(_keeping.keys.first);
    try {
      return await (_keeping[id] ??= keep());
    } catch (_) {
      _keeping.remove(id)?.ignore();
      rethrow;
    }
  }

  @override
  Future<int> phoneTextOut({required String address, required String words, required int at, required String id}) async =>
      await _once(id, () => _port.storeOut(address, words, at: at, id: id)) as int;
  @override
  void phoneTextState(int row, ChatState state) => _port.rowState(row, state.name).ignore();
  @override
  void phoneTextDrop(int row) => _port.dropRow(row).ignore();
  @override
  Future<bool> phoneTextIn({required String address, required String words, required int at, required String id, String? tune}) async {
    try {
      await _once(id, () => _port.storeIn(address, words, at, id: id, score: tune));
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void friendNotice({required int thread, required String words, String? tune}) => onNotice?.call(thread, words, score: tune);
  @override
  void friendNoticeGone(int thread) => onNoticeGone?.call(thread);
  @override
  void friendSound() => Sounds.instance.play(UiSound.notification);

  @override
  void friendTyping({required String address, required String id, required bool on, bool? here, required int at}) {
    final chat = Typing.friendChat(address);
    Typing.instance.heard(chat, id, on: on, at: at);
    if (here != null) Here.open.heard(chat, id, on: here, at: at);
  }

  // --- groups --------------------------------------------------------------------------------------------------------

  @override
  Future<List<GroupRecord>> groupsKept() => _groups.records();
  @override
  Future<GroupRecord> groupSave(GroupRecord group) => _groups.save(group);
  @override
  Future<GroupRecord> groupDraft({required String id, required String name, required List<String> addresses}) async => _groups.read(await _phone.draft(id, name, addresses));
  @override
  Future<core.GroupMember> groupMember(String address) async => _groups.readMember(await _phone.member(address));

  @override
  Future<int> groupTextOut({required String group, required String words, required String id}) async => await _once(id, () => _phone.storeOut(group, words)) as int;
  @override
  void groupTextState(int row, ChatState state) => _phone.rowState(row, state.name).ignore();
  @override
  void groupTextIn({required String group, required String from, required String words, required int at}) => _phone.storeIn(group, from, words, at).ignore();
  @override
  void groupNote(String group, String words) => _phone.note(group, words).ignore();
  @override
  void groupTyping({required String group, required String id, required bool on, required int at}) =>
      Typing.instance.heard(Typing.groupChat(group), id, on: on, at: at);
}
