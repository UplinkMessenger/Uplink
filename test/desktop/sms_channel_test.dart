import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';

class _Provider implements SmsCalls {
  final asked = <String>[];
  final replies = <String, Object?>{};
  bool fails = false;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    asked.add(method);
    if (fails) throw StateError(method);
    final reply = replies[method];
    return (reply is Future ? await reply : reply) as T?;
  }
}

class _Phone extends _Provider implements PhoneSide {}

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
