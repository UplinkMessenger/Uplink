// Three installations on one loopback relay. Only the timing of joining and
// comparing views crosses the runner. The invite itself comes from the hub.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/files/chat_uploads.dart';
import 'package:ghost_messaging/files/files_api.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/invites/invite_relay.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart' hide Peer;

import 'peer.dart';
import 'rooms_api.dart';

const _names = {'a': 'Ana', 'b': 'Ben', 'c': 'Cleo'};
const _club = 'Friday club';
const _word = 'friday-club';
const _root = 'Meet at the café?';
const _first = 'Yes, by the window.';
const _second = 'See you at seven.';
const _attachment = 'Our map 雪';
const _caughtUp = 'I have the map and both replies.';
const _after = 'The table is booked.';
const _response = 'I’ll be there.';
const _file = 'map.bin';

Future<void> _until(bool Function() ready, String reason) async {
  final wait = Stopwatch()..start();
  while (!ready()) {
    if (wait.elapsed > const Duration(seconds: 30)) fail('Circle timed out waiting for $reason');
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

Future<void> rooms(Peer p) async {
  final name = _names[p.role]!;
  final signer = KeysSigner(NetKeys.generate());
  final previous = HubCarrier.device;
  HubCarrier.device = p.role * 16;
  final hub = HubCarrier(url: p.url, signer: signer);
  final route = HubVoiceRoute(hub);
  final circles = Circles.forTest(signer: signer, route: route, name: name);
  final words = InviteWords(ask: (what) => askHub(hub, what));
  final files = FilesStore.forTest(base: FilesApi.baseFor(p.url), signer: signer, data: Directory('${p.home.path}/files'), route: route, name: name);
  HangoutRoom? opened;
  try {
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, 'the local hub');
    late final String seed;
    Circle held() => circles.bySeed(seed)!;
    if (p.role == 'a') {
      final made = await circles.make(
        name: _club,
        spaces: [CircleSpace.make('Plans', kind: SpaceKind.text)],
      );
      seed = made!.seed;
      await _until(() => roomJoined(circles, held()), 'the owner to join');
      await circles.setInviteWord(held(), _word, words: words);
      await p.put('word-ready');
    } else {
      await p.get(p.role == 'b' ? 'word-ready' : 'history-ready');
      final link = await roomLink(circles, words, _word);
      expect(link, isNotNull, reason: 'The invite word did not resolve on the local hub');
      final circle = await roomInvite(circles, link!);
      expect(circle, isNotNull, reason: 'The invitation could not be accepted');
      seed = circle!.seed;
    }
    await _until(() => roomJoined(circles, held()) && held().manifest.isSigned && held().inviteWord == _word, 'the signed list of spaces');
    expect(held().name, _club);
    expect(held().mine, p.role == 'a');
    expect(circles.inviteFor(seed), isNull);
    final channel = held().channels.singleWhere((c) => c.name == 'Plans');
    expect(channel.kind, SpaceKind.text);
    p.record('circle', [held().name, held().inviteWord, held().mine, channel.name, channel.kind.name]);

    final chat = HangoutRoom(channel: channel, route: route, name: name, signer: signer, store: roomStore(circles), bare: true)
      ..circleKeys = circles.keys;
    opened = chat;
    roomPolicy(circles, chat);
    files.circleKeys = circles.keys;
    await files.start();
    await chat.open();
    await _until(() => chat.reached && !chat.waitingForKey, 'the space');
    expect(chat.mayWrite, isTrue);
    expect(chat.me, signer.id);
    Future<HangoutMessage> hear(String text) async {
      await _until(() => chat.messages.any((m) => m.text == text), text);
      return chat.messages.singleWhere((m) => m.text == text);
    }

    // Each answer is made only once its writer actually has the preceding post.
    if (p.role == 'b') await p.put('member-in');
    if (p.role == 'a') {
      await p.get('member-in');
      expect(await Future<bool>.sync(() => chat.send(_root)), isTrue);
    }
    final root = await hear(_root);
    expect(root.from, held().manifest.ownerId);
    if (p.role == 'b') expect(await Future<bool>.sync(() => chat.send(_first, thread: root.id)), isTrue);
    final first = await hear(_first);
    final member = first.from;
    expect(member, isNot(root.from));
    if (p.role == 'b') expect(member, signer.id);
    if (p.role == 'a') {
      expect(await Future<bool>.sync(() => chat.send(_second, thread: root.id)), isTrue);
      expect(await chat.setPin(root.id), isTrue);
    }
    await hear(_second);
    await _until(() => chat.pinned == root.id, 'the pinned post');

    if (p.role == 'a') {
      final editor = CircleRole.make('Editor', perms: {CirclePerm.spaces});
      expect(await circles.saveRole(held(), editor), isTrue);
      expect(await circles.setRolesOf(held(), member, [editor.id]), isTrue);
    }
    await _until(() => held().manifest.rolesOf(member).any((r) => r.name == 'Editor'), 'the editor assignment');
    if (p.role == 'b') {
      expect(circles.can(held(), CirclePerm.spaces), isTrue);
      expect(await circles.addSpace(held(), 'Places', kind: SpaceKind.text), isNotNull);
    }
    await _until(() => held().spaces.any((s) => s.name == 'Places'), 'the space created by the editor');
    final spaces = held().spaces.map((s) => s.name).toList();
    final roles = held().manifest.rolesOf(member).map((r) => r.name).toList();
    expect(spaces, ['Plans', 'Places']);
    expect(roles, ['Editor']);
    expect(held().manifest.granted(member), isTrue);
    p.record('assignment', [roles, spaces, circles.can(held(), CirclePerm.spaces)]);

    // Use the chat upload path. Neither the blob ID nor its descriptor is passed by the runner.
    final data = Uint8List.fromList(List<int>.generate(600013, (i) => (i * 13 + i ~/ 257) & 255));
    if (p.role == 'b') {
      final source = await File('${p.home.path}/$_file').writeAsBytes(data);
      final local = OutgoingFile(path: source.path, name: _file, size: data.length, mime: 'application/octet-stream');
      final uploaded = await files.uploadForChat(channel, local, byName: name, thumbMost: 0, moved: () {});
      expect(local.progress, 1);
      expect(await Future<bool>.sync(() => chat.sendWith(text: _attachment, files: [uploaded])), isTrue);
    }
    final message = await hear(_attachment);
    final file = message.files.single;
    expect(file.by, member);
    expect(file.name, _file);
    expect(file.size, data.length);
    final bytes = await File(await files.fetch(channel, file)).readAsBytes();
    expect(listEquals(bytes, data), isTrue, reason: 'The received attachment differs from its sender’s file');
    p.record('file', [file.name, file.size, file.mime, bytes.length, file.sha]);
    if (p.role == 'a') await p.put('history-ready');

    // Cleo has only just opened the invite. She must reconstruct this same
    // view from history, including the two other writers and their thread.
    await _until(() => !chat.loadingHistory, 'the end of initial history');
    _checkHistory(p, chat, root, member);
    await p.barrier('same-history');
    if (p.role == 'c') expect(await Future<bool>.sync(() => chat.send(_caughtUp)), isTrue);
    final receipt = await hear(_caughtUp);
    expect(receipt.name, _names['c']);
    expect({root.from, member, receipt.from}, hasLength(3));
    if (p.role == 'c') expect(receipt.from, signer.id);
    expect(chat.timeline.map((m) => m.text), [_root, _attachment, _caughtUp]);
    expect(chat.messages, hasLength(5));
    p.record('received', [receipt.name, receipt.text, chat.messages.length, chat.timeline.length]);
    await p.barrier('all-read');
    if (p.role == 'a') expect(await chat.setPin(''), isTrue);
    await _until(() => chat.pinned == null, 'the pin to clear');
    final before = roomEpoch(circles, seed);
    await p.barrier('unpinned');

    if (p.role == 'a') expect(await circles.removeMember(held(), member), isTrue);
    if (p.role == 'b') {
      await _until(() => circles.bySeed(seed) == null && circles.removedFrom.value == _club, 'the member to leave');
      expect(circles.removed(seed), isTrue);
      p.record('ban', [circles.removedFrom.value, circles.all.length]);
      await chat.close();
    } else {
      await _until(() => held().manifest.removed.contains(member) && roomEpoch(circles, seed) > before, 'the updated membership');
      expect(held().manifest.granted(member), isFalse);
      p.record('ban', [held().manifest.removed.length, held().manifest.granted(member), roomEpoch(circles, seed) - before]);
    }
    await p.barrier('membership');
    if (p.role == 'b') return;
    if (p.role == 'a') expect(await Future<bool>.sync(() => chat.send(_after)), isTrue);
    expect((await hear(_after)).from, root.from);
    if (p.role == 'c') expect(await Future<bool>.sync(() => chat.send(_response)), isTrue);
    expect((await hear(_response)).from, receipt.from);
    expect(chat.messages, hasLength(7));
    final last = chat.timeline.map((m) => m.text).toList();
    expect(last, [_root, _attachment, _caughtUp, _after, _response]);
    p.record('after', [last, chat.messages.length, chat.pinned]);
    // The release sends asynchronously. Keep Cleo connected until Ana has her answer.
    if (p.role == 'a') {
      await p.put('answer-received');
    } else {
      await p.get('answer-received');
    }
  } finally {
    await opened?.close();
    opened?.dispose();
    await files.clear();
    await circles.clear();
    await closeRoomHub(hub);
    HubCarrier.device = previous;
  }
}

void _checkHistory(Peer p, HangoutRoom chat, HangoutMessage root, String member) {
  final text = chat.messages.map((m) => m.text).toList();
  final authors = chat.messages.map((m) => m.name).toList();
  final timeline = chat.timeline.map((m) => m.text).toList();
  final thread = chat.threadOf(root.id);
  final replies = thread.map((m) => m.text).toList();
  expect(chat.messages.map((m) => m.id).toSet(), hasLength(4));
  expect(text, [_root, _first, _second, _attachment]);
  expect(authors, ['Ana', 'Ben', 'Ana', 'Ben']);
  expect(chat.messages.map((m) => m.from), [root.from, member, root.from, member]);
  expect(timeline, [_root, _attachment]);
  expect(replies, [_first, _second]);
  expect(chat.threads[root.id]!.count, 2);
  for (final reply in thread) {
    expect(reply.reply?.id, root.id);
    expect(reply.reply?.text, root.text);
  }
  expect(chat.pinned, root.id);
  p.record('history', [text, authors, timeline, replies, chat.threads[root.id]!.count, root.text]);
}
