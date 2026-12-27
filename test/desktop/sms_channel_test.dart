import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';

class _Provider implements SmsCalls {
  final asked = <String>[];
  final args = <Object?>[];
  final replies = <String, Object?>{};
  bool fails = false;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    asked.add(method);
    args.add(arguments);
    if (fails) throw StateError(method);
    final reply = replies[method];
    return (reply is Future ? await reply : reply) as T?;
  }
}

class _Phone extends _Provider implements PhoneSide {}

class _Overlay extends _Phone implements CapableCalls {
  @override
  Set<String> get caps => throw StateError('local overlays have no paired capabilities');
}

class _Link extends _Provider implements CapableCalls {
  @override
  final caps = {'sendVoice'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sms = Sms.instance;
  setUp(() {
    final previous = Sms.calls, client = NativeClient.overrideForTest, alone = Sms.standalone, texts = Sms.phoneTexts;
    addTearDown(() {
      Sms.calls = previous;
      NativeClient.overrideForTest = client;
      Sms.standalone = alone;
      Sms.phoneTexts = texts;
    });
    NativeClient.overrideForTest = NativeClient.android;
    Sms.standalone = false;
    Sms.phoneTexts = false;
  });

  test('only a linked provider needs to advertise its extra methods', () {
    Sms.calls = _Overlay();
    expect(Sms.can('sendVoice'), isTrue);
    Sms.calls = _Provider();
    expect(Sms.can('sendVoice'), isFalse);
    Sms.calls = _Link();
    expect(Sms.can('sendVoice'), isTrue);
    expect(Sms.can('deleteMessage'), isFalse);
  });

  test('group receipts confirm the exact destination or return the group error without retrying', () async {
    final phone = _Phone();
    Sms.calls = phone;
    final rejected = throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'group'));
    await expectLater(sms.sendGmGroup(42, '  ', 'body'), rejected);
    await expectLater(sms.send(['123', 'group@rcs.google.com'], 'body'), rejected);
    expect(phone.asked, isEmpty);
    for (final reply in [42, 42.0]) {
      phone.replies['sendGmGroup'] = reply;
      await sms.sendGmGroup(42, ' group ', '🌗', attachments: ['a', 'b']);
    }
    expect(phone.args.first, {
      'thread': 42, 'conv': ' group ', 'body': '🌗', 'attachments': ['a', 'b'],
    });
    final failed = <Object?>[null, false, '42', 42.3, 43, double.nan, double.infinity, {1: 42}];
    for (final reply in failed) {
      phone.replies['sendGmGroup'] = reply;
      await expectLater(sms.sendGmGroup(42, 'id', 'body'), rejected, reason: '$reply');
    }
    expect(phone.asked, List.filled(2 + failed.length, 'sendGmGroup'));
    phone.fails = true;
    await expectLater(sms.sendGmGroup(42, 'id', 'body'), throwsStateError);
  });

  test('resend, active thread and model commands preserve null, zero and explicit choices', () async {
    final phone = _Phone();
    Sms.calls = phone;
    await sms.resendMms(17);
    await sms.resendMms(17, body: '');
    await sms.setOpenThread(null);
    await sms.setOpenThread(0);
    await sms.translateModel('fr');
    await sms.translateModel('de', delete: true, wifiOnly: false);
    expect(phone.asked, ['resendMms', 'resendMms', 'setOpenThread', 'setOpenThread', 'translateModel', 'translateModel']);
    expect(phone.args, [
      {'id': 17, 'body': null},
      {'id': 17, 'body': ''},
      {'thread': -1},
      {'thread': 0},
      {'tag': 'fr', 'action': 'fetch', 'wifiOnly': true},
      {'tag': 'de', 'action': 'delete', 'wifiOnly': false},
    ]);
  });

  test('restart waits for prior preferences to settle, including failures, without waiting for later writes', () async {
    final phone = _Phone();
    Sms.calls = phone;
    final first = Completer<void>(), second = Completer<void>(), later = Completer<void>();
    phone.replies['setPref'] = first.future;
    final rejected = expectLater(sms.setPref('1', ''), throwsStateError);
    phone.replies['setPref'] = second.future;
    final written = sms.setPref('2', '');
    phone.replies['restartApp'] = true;
    final restart = sms.restartApp();
    phone.replies['setPref'] = later.future;
    final afterwards = sms.setPref('3', '');
    second.complete();
    await written;
    await Future<void>.delayed(Duration.zero);
    expect(phone.asked, ['setPref', 'setPref', 'setPref']);
    first.completeError(StateError('write failed'));
    await rejected;
    await Future<void>.delayed(Duration.zero);
    expect(phone.asked, ['setPref', 'setPref', 'setPref', 'restartApp']);
    later.complete();
    await afterwards;
    expect(await restart, isTrue);
  });

  test('a pairing preview reads only the name and scans distinguish cancellation from denial', () async {
    final phone = _Phone();
    Sms.calls = phone;
    phone.replies['deskPeek'] = {'name': 'phone', 'mode': 7, 'since': 'old'};
    expect(await sms.pairingCodeName('code'), 'phone');
    phone.replies['deskPeek'] = {'name': null};
    expect(await sms.pairingCodeName('code'), 'A computer');
    phone.replies['deskPeek'] = {'name': 7};
    await expectLater(sms.pairingCodeName('code'), throwsA(isA<TypeError>()));
    phone.replies['deskScan'] = {'denied': 1};
    expect(await sms.scanPairingCode(), (text: null, denied: false));
    phone.replies['deskScan'] = {'text': 'desk', 'denied': true};
    expect(await sms.scanPairingCode(), (text: 'desk', denied: true));
    phone.replies['deskScan'] = {'text': 1};
    await expectLater(sms.scanPairingCode(), throwsA(isA<TypeError>()));
  });

  test('suggestions ignore non-text rows, addresses keep labels and uploads require full metadata', () async {
    final phone = _Phone();
    Sms.calls = phone;
    final rows = ['a', 2, null, true, 1.8, '', 'a'];
    phone.replies['smartReplies'] = rows;
    expect(await sms.smartReplies([]), ['a', '', 'a']);
    phone.replies['deskAddresses'] = rows;
    expect(await sms.phoneAddresses(), ['a', '2', 'null', 'true', '1.8', '', 'a']);
    phone.replies['keepFile'] = {'name': 'f', 'size': 4.8, 'path': '/local'};
    expect(await sms.keepFile('uri'), (name: 'f', size: 4, path: '/local'));
    phone.replies['keepFile'] = {'name': 'f', 'path': '/local'};
    await expectLater(sms.keepFile('uri'), throwsA(isA<TypeError>()));
  });

  test('a linked phone translates even where the local model is absent', () async {
    final link = _Provider();
    Sms.calls = link;
    Sms.standalone = true;
    expect(await sms.translate('hi', to: 'fr'), {'state': 'unavailable'});
    expect(await sms.summaryStatus(), 'unavailable');
    expect(await sms.hasScreen(), isTrue);
    expect(link.asked, isEmpty);
    Sms.phoneTexts = true;
    expect(await sms.translate('hi', to: 'fr'), {'state': 'failed'});
    link.replies['translate'] = {'state': 'ok', 'text': 'bonjour'};
    expect(await sms.translate('hi', to: 'fr'), {'state': 'ok', 'text': 'bonjour'});
    expect(await sms.summaryPrepare(), 'unavailable');
    expect(await sms.smartReplies([]), isEmpty);
    expect(link.asked, ['translate', 'translate']);
  });

  test('an optional plugin may be absent, a failed send is still an error', () async {
    final phone = _Phone()..fails = true;
    Sms.calls = phone;
    expect(await sms.hasScreen(), isTrue);
    expect(await sms.openMap('street'), isFalse);
    expect(await sms.summaryPrepare(), 'unavailable');
    expect(await sms.summarize('text'), isNull);
    expect(await sms.smartReplies([]), isEmpty);
    expect(await sms.translate('text', to: 'fr'), {'state': 'failed'});
    expect(await sms.translateLanguages(), isEmpty);
    expect(await sms.translateModel('en'), isFalse);
    expect(await sms.hiddenLists(), isEmpty);
    expect(await sms.addHiddenLists({}, []), isFalse);
    await expectLater(sms.send(['1234'], 'hello'), throwsStateError);
    expect(phone.asked, [
      'screen', 'openMap', 'summaryPrepare', 'summarize', 'smartReplies', 'translate',
      'translateLanguages', 'translateModel', 'hiddenLists', 'addHiddenLists', 'send',
    ]);
    phone.fails = false;
    phone.replies['screen'] = false;
    expect(await sms.hasScreen(), isFalse);
  });

  test('media probes and malformed language rows fall back while voice levels propagate errors', () async {
    final phone = _Phone()..fails = true;
    Sms.calls = phone;
    const clip = Attachment(id: 81341, type: 'video/mp4');
    expect(await sms.voiceLength(81340), Duration.zero);
    await expectLater(sms.voiceLevel(), throwsStateError);
    expect((await sms.videoPreview(clip)).empty, isTrue);
    phone.fails = false;
    phone.replies['translateLanguages'] = [1];
    expect(await sms.translateLanguages(), isEmpty);
    phone.replies['voiceLength'] = double.nan;
    expect(await sms.voiceLength(81342), Duration.zero);
    phone.replies['videoPreview'] = {'picture': 'not bytes'};
    expect((await sms.videoPreview(clip)).empty, isTrue);
    phone.replies['videoPreview'] = {'millis': 700};
    expect((await sms.videoPreview(clip)).length, const Duration(milliseconds: 700));
    expect(phone.asked.where((name) => name == 'videoPreview'), hasLength(3));
  });

  test('a late empty video preview preserves the replacement for the same id', () async {
    final phone = _Phone(), earlier = Completer<Map?>();
    Sms.calls = phone;
    const clip = Attachment(id: 81343, type: 'video/mp4');
    phone.replies['videoPreview'] = earlier.future;
    final pending = sms.videoPreview(clip);
    final replacement = Future.value(const VideoPreview(length: Duration(seconds: 1)));
    sms.holdVideoPreview(clip.id, replacement);
    earlier.complete(null);
    expect((await pending).empty, isTrue);
    expect(sms.videoPreview(clip), same(replacement));
  });

  test('a refused recording ignores the limit, an accepted recording still requires a number', () async {
    final phone = _Phone();
    Sms.calls = phone;
    phone.replies['voiceStart'] = {'ok': false, 'seconds': 'unknown'};
    expect(await sms.startVoice(), isNull);
    phone.replies['voiceStart'] = {'ok': true, 'seconds': 'unknown'};
    await expectLater(sms.startVoice(), throwsA(isA<TypeError>()));
    phone.replies['voiceStart'] = {'ok': true};
    expect(await sms.startVoice(), 60);
  });

  test('empty provider rows retry and an older result cannot displace a replacement', () async {
    final first = _Provider(), next = _Provider();
    Sms.calls = first;
    first.replies['part'] = Uint8List(0);
    expect(await sms.part(13), isNull);
    final earlier = Completer<Uint8List?>();
    first.replies['part'] = earlier.future;
    final pending = sms.part(13);
    expect(sms.part(13), same(pending));
    Sms.calls = next;
    next.replies['part'] = Uint8List.fromList([1, 2]);
    final current = sms.part(13);
    expect(await current, [1, 2]);
    earlier.complete(null);
    expect(await pending, isNull);
    expect(sms.part(13), same(current));
    expect(first.asked, ['part', 'part']);
    expect(next.asked, ['part']);
  });

  test('paired and standalone replies keep different zero-date and missing-field defaults', () {
    final computer = Computer.from({'since': 0, 'seen': -33});
    expect((computer.name, computer.mode, computer.since, computer.seen?.millisecondsSinceEpoch), ('A computer', 'both', null, -33));
    final pairing = PairingState.from({'name': '', 'mode': ''});
    expect((pairing.phase, pairing.name, pairing.mode, pairing.offered), ('none', '', '', 'both'));
    final previous = Arriving.from({'oldInstalled': true, 'oldHasRcs': true, 'lastReceived': 0});
    expect((previous.rcsLikely, previous.lastReceived?.millisecondsSinceEpoch), (true, 0));
    final update = UpdateState.from({'progress': .5, 'required': '3'});
    expect((update.phase, update.auto, update.canInstall, update.progress, update.required), ('idle', true, true, .5, '3'));
    final playing = VoicePlayback.from({'duration': 2.4});
    expect((playing.part, playing.length.inMilliseconds, playing.playing), (-1, 2, false));
  });

  test('picture-message reports distinguish missing fields from malformed replies', () {
    final empty = MmsStatus.from({});
    expect((empty.sim, empty.dataOn, empty.waiting), (true, null, 0));
    final status = MmsStatus.from({'sim': false, 'waiting': 4.8, 'lastSend': {'at': -10, 'ok': true}});
    expect((status.sim, status.waiting, status.lastSend?.at.millisecondsSinceEpoch, status.lastSend?.detail), (false, 4, -10, ''));
    expect(() => MmsStatus.from({'waiting': '2'}), throwsA(isA<TypeError>()));
    expect(() => MmsStatus.from({'lastSend': {'ok': true}}), throwsA(isA<TypeError>()));
    final permissions = SmsStatus.from({'battery': 'on', 'bubbles': true, 'isDefault': 'true'});
    expect((permissions.battery, permissions.bubbles, permissions.isDefault), (null, null, false));
  });
}
