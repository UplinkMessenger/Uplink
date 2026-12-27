// Version adapter for the two-process Friends and account rounds.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/sms.dart' show E2eState;
import 'package:uplink_crypto/stores.dart';
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:uplink_core/uplink_core.dart' as core;

import 'peer.dart' as harness;

part 'friends_hub.dart';
part 'friends_case.dart';

class FriendInstall extends _Phone {
  FriendInstall(super.p, {required super.name, super.keys, super.device, super.mine, super.devices});

  late final seat = AppCore(now: clock);

  @override
  Iterable<Peer> get people => [for (final b in buddies.all) ?byId(b.id)];

  Future<void> start({bool claim = true}) async {
    buddies = Buddies(_Contacts(this), seat: seat);
    contact = Friends(_Port(this));
    chats = UsernameChats(buddies: () => buddies.all, seat: seat);
    Buddies.instance = buddies;
    Friends.instance = contact;
    hub = HubCarrier(url: p.url, signer: KeysSigner(keys), dial: dial, core: seat, kept: {...choices}, keep: prefs.keep);
    board = Switchboard(
      me: id,
      peers: this,
      carriers: [hub],
      core: seat,
      device: device,
      secrets: secrets,
      kept: {...choices},
      keep: prefs.keep,
    );
    if (mine != null) own = OwnRoom(hub: hub, key: mine!, device: device);
    await board.unlock();
    await chats.open(record: history);
    seat.onNotice = (thread, words, {score}) {};
    buddies.addListener(() {
      board.know();
      chats.directoryChanged();
    });
    await buddies.start();
    await contact.start(prefs);
    await connect(claim: claim);
    await contact.look();
  }

  Future<List<Map<String, Object?>>> rows(String address) async => (await chats.messages(await chats.threadWith(address), 0)).reversed.toList();

  Future<void> read(String address) async => chats.markRead(await chats.threadWith(address));
  int readAt(String address) => chats.all.where((chat) => chat.address == address).firstOrNull?.readAt ?? 0;
  Future<void> seed(String address, String words, int at, String id) async {
    await seat.running.chatIn(address: address, body: words, at: at, fresh: true, mid: id);
  }

  Future<void> remove(int id) async {
    expect(await chats.deleteRow(id), isTrue);
  }

  @override
  Future<Uint8List> exportHistory() async {
    await chats.settled();
    return chats.oldForm();
  }

  Future<void> stop() async {
    await hub.stop();
    await contact.shutdown();
    await save();
    buddies.dispose();
    await chats.close();
    own?.dispose();
    await board.dispose();
    await hub.dispose();
    await seat.running.end();
    Buddies.instance = null;
    Friends.instance = null;
    HubCarrier.device = previousDevice;
  }
}

class _Contacts extends _Directory implements BuddiesPort {
  _Contacts(super.phone);
}

class _Port extends _Device implements FriendsPort {
  _Port(super.phone);

  @override
  AppCore get seat => phone.seat;
  @override
  List<String> get listed => [for (final buddy in phone.buddies.all) buddy.id];
  @override
  List<String> get blocked => phone.buddies.blockedAddresses;
  @override
  Future<List<E2eState>> states() async => phone.chats.friends.states().map(E2eState.from).toList();
  @override
  void wake(String id, String address) {}

  // Android-only storage. Username messages go straight into UsernameChats.
  @override
  Future<int> storeOut(String address, String words, {int? at, String? id}) => throw UnsupportedError('Phone numbers');
  @override
  Future<void> rowState(int id, String state) => throw UnsupportedError('Phone numbers');
  @override
  Future<void> dropRow(int id) => throw UnsupportedError('Phone numbers');
  @override
  Future<void> storeIn(String address, String words, int at, {String? id, String? score}) => throw UnsupportedError('Phone numbers');
}

String _answer(String to, String words) => core.answerText(to, words);
String _correction(String words) => core.correctionText(words);
String _reaction(Map<String, Object?> to, bool remove) =>
    core.reactionText(emoji: '👍', to: to['body'] as String, video: false, removed: remove);
