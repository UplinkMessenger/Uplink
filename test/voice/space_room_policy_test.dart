import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/chat_uploads.dart';
import 'package:ghost_messaging/files/files_model.dart' show SpaceFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/spotify_stand_ins.dart';

class _Uploads implements ChatUploads {
  final sizes = <int>[];
  int dropped = 0;

  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved}) async {
    sizes.add(thumbMost);
    throw StateError('offline');
  }

  @override
  void drop(OutgoingFile f) => dropped++;
}

class _UnusedAttachment extends Fake implements SpaceFile {
  @override
  Map<String, Object?> toJson() => throw StateError('read an excluded attachment');
}

class _Media extends FakeMedia implements ScreenMedia {
  @override
  bool get screenSupported => true;
  final attempts = <bool>[];
  bool starts = true;
  bool endWhileStarting = false;

  @override
  Future<bool> setScreen(bool on, {String? source, void Function()? onEnded}) async {
    attempts.add(on);
    if (endWhileStarting) onEnded?.call();
    return !on || starts;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(invocation.memberName.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a sticker excludes files and cards before either is encoded', () async {
    final room = HangoutRoom(
      channel: VoiceChannel(seed: 'f' * 64, name: 'Stickers'),
      route: FakeRoute(FakeHub(), 'anna'),
      name: 'Anna',
      bare: true,
    );
    await room.open();
    addTearDown(() async {
      await room.close();
      room.dispose();
    });
    expect(await room.sendWith(sticker: 'love-03', files: [_UnusedAttachment()], cards: [Object()]), isTrue);
    await settle();
    expect(room.messages.single.sticker, 'love-03');
    expect(room.messages.single.files, isEmpty);
    expect(room.messages.single.cards, isEmpty);
  });

  test('room drafts, timeline, polls, authorship and media before joining', () async {
    final channel = VoiceChannel(seed: 'e' * 64, name: 'Coffee');
    final route = FakeRoute(FakeHub(), 'anna');
    final room = HangoutRoom(channel: channel, route: route, name: 'Anna', bare: true);
    await room.open();
    addTearDown(() async {
      await room.close();
      room.dispose();
    });
    final result = <String, Object?>{};
    final root = '1' * 16;
    result['sent'] = [
      await room.send('  '),
      await room.sendWith(text: '  Hello!  ', id: root),
      await room.sendWith(text: 'One', thread: root, id: '2' * 16),
      await room.sendWith(text: 'Two', thread: root, id: '3' * 16),
      await room.sendWith(sticker: 'love-03', id: '4' * 16),
      await room.sendPoll('  ', const PollSpec(options: ['Tea', 'Coffee'])),
      await room.sendPoll('Drink?', const PollSpec(options: ['Tea'])),
      await room.sendPoll('Drink?', const PollSpec(options: ['Tea', 'Coffee']), countMeIn: true),
      await room.sendPoll('  Drink?  ', const PollSpec(options: ['Tea', 'Coffee'])),
    ];
    await settle();
    result['lines'] = [
      for (final line in room.messages)
        [line.text, line.thread, line.sticker, room.canEdit(line), room.canDelete(line), room.mayTip(line)],
    ];
    result['timeline'] = [for (final line in room.timeline) line.text];
    result['replies'] = [for (final line in room.threadOf(root)) line.text];
    result['threads'] = [for (final e in room.threads.entries) [e.key, e.value.count, e.value.last.text]];
    final uploads = <Object>[];
    for (final count in [1, 2, 5, 12]) {
      final host = _Uploads();
      const source = (path: 'test/voice/space_room_policy_test.dart', owned: false);
      final sending = room.sendFiles(List.filled(count, source), host, text: '  Photo  ', voice: true)!;
      await settle();
      room.retry(sending, host);
      await settle();
      room.discard(sending, host);
      uploads.add([count, sending.text, sending.voice, sending.failed, host.sizes, host.dropped]);
    }
    result['uploads'] = uploads;
    final media = _Media();
    final call = VoiceSession(channel: channel, route: route, media: media, name: 'Anna');
    final steps = <Object>[];
    void sample() => steps.add([call.muted, call.deafened, call.video, call.wantsCaptions, call.hand, media.mutedNow]);
    await call.setMuted(true);
    sample();
    call.rights(true, true);
    await call.setMuted(false);
    await call.setVideo(true);
    sample();
    call.rights(false, false);
    await call.setDeafened(true);
    await call.setMuted(false);
    await call.setVideo(true);
    sample();
    await call.setDeafened(false);
    await call.setWantsCaptions(true);
    await call.raiseHand(true);
    sample();
    result['media'] = steps;
    final shares = <Object>[];
    Future<void> share(bool on) async {
      media.attempts.clear();
      final accepted = await call.setScreen(on, sound: true);
      shares.add([accepted, call.screen, call.screenSound, [...media.attempts]]);
    }

    await share(false);
    call.videoLocked = true;
    await share(true);
    call.videoLocked = false;
    media.starts = false;
    await share(true);
    media.starts = true;
    media.endWhileStarting = true;
    await share(true);
    media.endWhileStarting = false;
    await share(true);
    await share(false);
    result['shares'] = shares;
    await call.leave();
    final fixture = File('native/core/vectors/space_room_policy_v1.json');
    expect(result, jsonDecode(fixture.readAsStringSync()));
  });
}
