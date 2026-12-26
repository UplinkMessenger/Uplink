// Whispering to one person during a call (lib/ui/calls/whispers.dart): the others, the recording and the captions must not
// get it. It compiles the real microphone filter from native/whispers with cc, so it does nothing on Windows.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction, SemanticsAction;
import 'package:flutter/services.dart' show MethodChannel, MethodCall, StandardMethodCodec;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/calls/call_layouts.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/calls/whispers.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/captions.dart';
import 'package:ghost_messaging/voice/recorder.dart' show CallRecorder;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/whisper_audio.dart';
import 'package:ghost_messaging/voice/whisper_packets.dart';
import 'package:glacier/glacier.dart';

late Directory _temp;
late DynamicLibrary _lib;

class _Audio implements WhisperAudio {
  @override
  bool needsLiveMic = true;
  final gatePtr = _lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('create_gate')();
  final set = _lib.lookupFunction<Void Function(Pointer<Void>, Int32), void Function(Pointer<Void>, int)>('set_gate');
  final capture = _lib.lookupFunction<Int32 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>('capture');
  final take = _lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Int16>), int Function(Pointer<Void>, Pointer<Int16>)>('read_gate');
  final buf = calloc<Int16>(1920);
  final heard = <int>[];
  final public = <int>[];
  bool canPlay = true, canSend = true, opened = false;
  Completer<bool>? opening;
  Completer<void>? closing;
  Completer<Uint8List>? reading;
  MicRoute mode = MicRoute.room;

  int mic(int sample) {
    final output = capture(gatePtr, sample);
    public.add(output);
    return output;
  }

  @override
  Future<bool> gate(MicRoute route) async {
    if (route == MicRoute.private && !canSend) return false;
    mode = route;
    set(gatePtr, mode.index);
    return true;
  }

  @override
  Future<Uint8List> read() async {
    if (reading != null) return reading!.future;
    return Uint8List.fromList(buf.cast<Uint8>().asTypedList(2 * take(gatePtr, buf)));
  }

  @override
  Future<bool> listen() async {
    opened = canPlay;
    return opening?.future ?? canPlay;
  }

  @override
  Future<bool> play(Uint8List pcm, double volume) async {
    expectSync(opened, isTrue);
    heard.addAll(Int16List.sublistView(pcm));
    return true;
  }

  @override
  Future<void> close() async {
    if (closing != null) await closing!.future;
    opened = false;
  }

  void dispose() {
    calloc.free(buf);
    _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free_gate')(gatePtr);
  }
}

class _Media implements VoiceMedia {
  @override
  final levels = ValueNotifier<Map<String, double>>(const {});
  bool muted = false, deafened = false;
  final room = <int>[];
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic>) onCandidate}) => _Peer();
}

class _Peer implements VoicePeer {
  @override
  Future<String> makeOffer() async => 'offer';
  @override
  Future<String> takeOffer(String sdp) async => 'answer';
  @override
  Future<void> takeAnswer(String sdp) async {}
  @override
  Future<void> addCandidate(Map<String, dynamic> candidate) async {}
  @override
  Future<void> close() async {}
}

class _Device implements VoiceRoute, OneRoute {
  _Device(this.all, this.name, {bool legacy = false}) {
    call = VoiceSession(channel: channel, route: this, media: media, name: name, whisperSigner: signer, whisperAudio: legacy ? null : audio);
  }
  final List<_Device> all;
  final String name;
  final signer = KeysSigner(NetKeys.generate());
  final audio = _Audio();
  final media = _Media();
  late final VoiceSession call;
  Whispers get w => call.whispers;
  static final channel = VoiceChannel.ofGroup('friends', 'Team');
  final eventsIn = StreamController<RoomEvent>.broadcast();
  final packetsIn = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
  final addressed = <String>[];
  final broadcasts = <String>[];
  bool drop = false;
  @override
  bool takesOne = true;
  @override
  String get me => signer.id;
  @override
  Stream<RoomEvent> get events => eventsIn.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => packetsIn.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}

  @override
  Future<List<String>> join(String room, String token) async {
    for (final d in all) {
      d.eventsIn.add(RoomEvent(room, came: me));
    }
    final ids = all.map((d) => d.me).toList();
    all.add(this);
    return ids;
  }

  @override
  void leave(String room) {
    all.remove(this);
    for (final d in all) {
      d.eventsIn.add(RoomEvent(room, went: me));
    }
  }

  @override
  void send(String room, Uint8List bytes) {
    broadcasts.add(jsonDecode(utf8.decode(NetCrypto.open(channel.key, bytes)!))['t'] as String);
    for (final d in all.where((d) => d != this)) {
      d.packetsIn.add((room: room, from: me, bytes: bytes));
    }
  }

  @override
  void sendTo(String room, String to, Uint8List bytes) {
    addressed.add(to);
    if (drop) return;
    for (final d in all.where((d) => d.me == to)) {
      d.packetsIn.add((room: room, from: me, bytes: bytes));
    }
  }

  int hold(_Device other) {
    final token = w.press(other.me)!;
    w.hold(token);
    return token;
  }

  // Simulated WebRTC fanout downstream of the real capture filter.
  void speak(int value, [int frames = 4]) {
    for (var i = 0; i < frames; i++) {
      final toRoom = audio.mic(value);
      if (!media.muted) {
        for (final d in all.where((d) => d != this && !d.media.deafened)) {
          d.media.room.add(toRoom);
        }
      }
    }
  }
}

Future<(_Device, _Device, _Device)> _room(WidgetTester tester, {bool legacy = false}) async {
  final all = <_Device>[];
  final a = _Device(all, 'Ada'), b = _Device(all, 'Ben', legacy: legacy), c = _Device(all, 'Cy');
  for (final d in [a, b, c]) {
    await d.call.join();
    await tester.pump();
  }
  addTearDown(() async {
    for (final d in [a, b, c]) {
      if (d.call.joined) await d.call.leave();
      d.audio.dispose();
    }
  });
  return (a, b, c);
}

const tick = Duration(milliseconds: 40);

Future<void> _live(WidgetTester tester, _Device d) async {
  await tester.pump();
  d.speak(401, 30);
  await tester.pump(tick);
  expect(d.w.talking, isTrue);
}

void main() {
  if (Platform.isWindows) return; // The production gate uses pthreads.
  setUpAll(() {
    _temp = Directory.systemTemp.createTempSync('uplink-whispers');
    final path = '${_temp.path}/gate.so';
    final result = Process.runSync('cc', ['-std=c11', '-shared', '-fPIC', '-pthread', 'test/support/whisper_capture.c', '-o', path]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    _lib = DynamicLibrary.open(path);
  });
  tearDownAll(() => _temp.deleteSync(recursive: true));

  testWidgets('the platform adapter uses the private player alone and waits for its shutdown', (tester) async {
    const mic = MethodChannel('ghost/voicefx');
    const speaker = MethodChannel('ghost/whisper');
    const music = MethodChannel('ghost/music');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final audio = NativeWhisperAudio(() => 'headphones');
    final calls = <MethodCall>[];
    final capture = Int16List.fromList([123, -321]).buffer.asUint8List();
    final stopped = Completer<void>();
    messenger.setMockMethodCallHandler(mic, (call) async {
      calls.add(call);
      return call.method == 'whisperRead' ? capture : true;
    });
    messenger.setMockMethodCallHandler(music, (call) async => fail('Private PCM reached the music channel'));
    messenger.setMockMethodCallHandler(speaker, (call) async {
      calls.add(call);
      if (call.method == 'write') return [12, 0];
      if (call.method == 'open') return true;
      if (call.method == 'close') await stopped.future;
      return null;
    });
    try {
      expect(await audio.gate(MicRoute.private), isTrue);
      expect(await audio.listen(), isTrue);
      expect(await audio.play((await audio.read())!, 0.4), isTrue);
      expect(calls.first.arguments, 2);
      expect(calls[1].arguments['device'], 'headphones');
      expect(calls[3].arguments['volume'], 0.4);
      final pcm = Uint8List.fromList(calls.last.arguments as Uint8List);
      expect(Int16List.sublistView(pcm), [...List.filled(6, 123), ...List.filled(6, -321)]);
      var closed = false;
      final close = audio.close().then((_) => closed = true);
      await tester.pump();
      expect(closed, isFalse);
      stopped.complete();
      await close;
      expect(calls.map((c) => c.method), ['whisperGate', 'open', 'whisperRead', 'set', 'write', 'close']);
    } finally {
      for (final channel in [mic, speaker, music]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    }
  });

  testWidgets('three participants, private reply, closed transitions, public-only recording and captions', (tester) async {
    final (a, b, c) = await _room(tester);
    a.speak(100, 1);
    final token = a.w.press(b.me)!;
    a.speak(901);
    a.w.hold(token);
    a.speak(902);
    await _live(tester, a);
    a.speak(903);
    c.speak(222);
    a.call.sayCaption('private', done: true);
    await tester.pump(tick);
    expect(b.audio.heard.toSet(), {903});
    expect(b.w.listening, a.me);
    expect(c.audio.heard, isEmpty);
    expect(a.media.room, contains(222));
    expect(b.media.room, contains(222));
    expect(a.broadcasts, isNot(contains('cap')));
    expect(a.addressed.toSet(), {b.me});
    expect(a.broadcasts, isNot(contains('wh')));
    // The recipient's speaker echo cannot enter the room either.
    b.speak(903);
    final reply = b.hold(a);
    await _live(tester, b);
    b.speak(904);
    await tester.pump(tick);
    expect(a.audio.heard.toSet(), {904});
    expect(b.addressed.toSet(), {a.me});
    a.speak(905); // pending private queue must be purged
    a.w.release(token);
    b.w.release(reply);
    await tester.pump();
    a.speak(906);
    await tester.pump(const Duration(milliseconds: 260));
    expect(await a.audio.read(), isEmpty);
    a.speak(907, 25); // even if capture was suspended during the guard
    a.speak(200, 1);
    expect(a.audio.public.toSet(), {100, 0, 200});
    expect(b.audio.public.toSet(), {0});
    expect(c.media.room.toSet(), {100, 0, 200});
    expect(a.media.muted, isFalse);
    a.call.sayCaption('public', done: true);
    expect(a.broadcasts, contains('cap'));
    final files = <String>[];
    for (final d in [a, b]) {
      final f = File('${_temp.path}/${d.name}.pcm');
      f.writeAsBytesSync(Int16List.fromList(d.audio.public).buffer.asUint8List());
      files.add(f.path);
    }
    final mix = File('${_temp.path}/mix.pcm');
    await tester.runAsync(() => core.mixVoices(voices: [for (final path in files) (path: path, gains: const [], alone: null)], header: 0, out: mix.path));
    expect(Int16List.sublistView(mix.readAsBytesSync()).toSet(), {100, 0, 200});
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('recorder follows the room mic, even if started during a whisper', (tester) async {
    if (!CallRecorder.supported) return;
    final (a, b, c) = await _room(tester);
    const recorder = MethodChannel('ghost/recorder');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final modes = <bool>[];
    final taps = <String>[];
    messenger.setMockMethodCallHandler(recorder, (call) async {
      final args = call.arguments;
      if (call.method == 'start') modes.add(args['muted'] as bool);
      if (call.method == 'muted') modes.add(args['on'] as bool);
      if (call.method == 'add') taps.add(args['track'] as String);
      return call.method == 'stop' ? <String, int>{} : true;
    });
    CallRecorder.folderForTest = _temp;
    Voice.instance.session = a.call;
    try {
      final token = a.hold(b);
      await _live(tester, a);
      expect(await CallRecorder.instance.start(), isNull);
      await tester.pump();
      expect(modes, isNotEmpty);
      expect(modes, everyElement(isTrue));
      a.w.release(token);
      await tester.pump(const Duration(milliseconds: 300));
      expect(modes.last, isFalse);
      final reply = b.hold(a);
      await _live(tester, b);
      expect(modes.last, isTrue);
      expect(taps, isEmpty);
      b.w.release(reply);
    } finally {
      // The meters' last look at the files was begun on the test's clock and is waited for: both go on until it is over.
      var over = false;
      unawaited(CallRecorder.instance.stop().whenComplete(() => over = true));
      for (var i = 0; i < 200 && !over; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
      }
      expect(over, isTrue);
      Voice.instance.session = null;
      CallRecorder.folderForTest = null;
      messenger.setMockMethodCallHandler(recorder, null);
      await tester.runAsync(() => _end(a, b, c));
    }
  });

  testWidgets('room and third-party routes stay closed while the previous player shuts down', (tester) async {
    final (a, b, c) = await _room(tester);
    a.audio.needsLiveMic = false;
    final token = a.hold(b);
    await _live(tester, a);
    expect(a.media.muted, isTrue);
    a.speak(934);
    await tester.pump(tick);
    expect(b.audio.heard.toSet(), {934});
    b.audio.closing = Completer<void>();
    a.w.release(token);
    await tester.pump(const Duration(milliseconds: 500));
    expect(b.w.blocked && b.audio.opened, isTrue);
    final other = b.hold(c);
    expect(b.w.failed, isTrue);
    b.speak(934);
    b.w.release(other);
    b.audio.closing!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(b.w.blocked, isTrue);
    b.speak(934);
    await tester.pump(tick);
    expect(b.w.blocked, isFalse);
    expect(c.audio.heard, isEmpty);
    expect(c.media.room, isNot(contains(934)));
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('caption callbacks while whispering are neither shown nor published', (tester) async {
    final (a, b, c) = await _room(tester);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('ghost/captions');
    final modes = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'muted') modes.add(call.arguments['on'] as bool);
      return null;
    });
    Future<void> heard(String text) async {
      final data = const StandardMethodCodec().encodeMethodCall(MethodCall('heard', {'text': text, 'done': true}));
      await messenger.handlePlatformMessage(channel.name, data, (_) {});
    }

    Voice.instance.session = a.call;
    a.call.setWantsCaptions(true);
    final captions = CallCaptions.instance..follow();
    try {
      final turn = a.hold(b);
      await _live(tester, a);
      if (CallCaptions.supported) expect(modes.last, isTrue);
      await heard('private');
      a.w.release(turn);
      await heard('tail');
      expect(captions.lines, isEmpty);
      expect(a.broadcasts, isNot(contains('cap')));
      await tester.pump(const Duration(milliseconds: 300));
      await heard('room');
      expect(captions.lines.single.words, 'room');
      expect(a.broadcasts.where((t) => t == 'cap'), hasLength(1));
    } finally {
      Voice.instance.session = null;
      captions.follow();
      messenger.setMockMethodCallHandler(channel, null);
      await tester.runAsync(() => _end(a, b, c));
    }
  });

  testWidgets('mute mid-hold cannot reactivate a turn and separate fingers never share a target', (tester) async {
    final (a, b, c) = await _room(tester);
    final token = a.hold(b);
    await _live(tester, a);
    a.call.setMuted(true);
    a.call.setMuted(false);
    a.speak(888);
    await tester.pump(tick);
    expect(a.w.failed && a.media.muted, isTrue);
    expect(b.audio.heard, isEmpty);
    a.w.release(token);
    final second = a.hold(c);
    await _live(tester, a);
    expect(a.w.press(b.me), isNull);
    a.w.release(second);
    await tester.pump(const Duration(seconds: 1));
    expect(a.w.interrupted && a.media.muted, isTrue);
    a.w.resumeRoom();
    await tester.pump(const Duration(milliseconds: 300));
    expect(a.media.muted, isFalse);
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('no downgrade on unsupported client or relay, and mute remains a user choice', (tester) async {
    final (a, b, c) = await _room(tester, legacy: true);
    final unsupported = b.hold(c);
    b.speak(999);
    expect(b.w.failed && b.media.muted, isTrue);
    b.w.release(unsupported);
    final token = a.hold(b);
    expect(a.w.failed, isTrue);
    expect(a.media.muted, isTrue);
    a.speak(901);
    expect(a.addressed, isEmpty);
    a.w.release(token);
    a.takesOne = false;
    final again = a.hold(c);
    expect(a.w.failed, isTrue);
    a.w.release(again);
    a.takesOne = true;
    a.call.setMuted(true);
    final muted = a.hold(c);
    expect(a.w.failed, isTrue);
    a.w.release(muted);
    await tester.pump(const Duration(milliseconds: 600));
    expect(a.call.muted && a.media.muted, isTrue);
    expect(c.media.room, isEmpty);
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('late recipient setup and late capture reads cannot cross holds', (tester) async {
    final (a, b, c) = await _room(tester);
    b.audio.opening = Completer<bool>();
    final pending = a.hold(b);
    await tester.pump();
    a.w.release(pending);
    b.audio.opening!.complete(true);
    await tester.pump();
    expect(a.w.talking || b.audio.opened, isFalse);
    final second = a.hold(c);
    await _live(tester, a);
    final read = a.audio.reading = Completer<Uint8List>();
    await tester.pump(tick);
    a.w.release(second);
    a.audio.reading = null;
    final third = a.hold(b);
    await tester.pump();
    read.complete(Uint8List(320)..fillRange(0, 320, 1));
    await tester.pump();
    expect(b.audio.heard, isEmpty);
    expect(c.audio.heard, isEmpty);
    a.w.release(third);
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('recipient failure, capture failure and missing acknowledgement keep the room closed', (tester) async {
    final (a, b, c) = await _room(tester);
    b.audio.canPlay = false;
    var token = a.hold(b);
    await tester.pump();
    expect(a.w.failed && a.media.muted, isTrue);
    a.w.release(token);
    a.audio.canSend = false;
    token = a.hold(c);
    await tester.pump();
    expect(a.w.failed && a.media.muted, isTrue);
    a.w.release(token);
    a.audio.canSend = true;
    a.drop = true;
    token = a.hold(c);
    await tester.pump(const Duration(seconds: 3));
    expect(a.w.failed && a.media.muted, isTrue);
    a.w.release(token);
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('a silent capture hook or lost playback acknowledgements never route speech to the room', (tester) async {
    final (a, b, c) = await _room(tester);
    final stalled = a.hold(b);
    await tester.pump(const Duration(seconds: 3));
    expect(a.w.failed && a.media.muted, isTrue);
    a.w.release(stalled);
    await tester.pump();
    final turn = a.hold(b);
    await _live(tester, a);
    b.drop = true;
    for (var i = 0; i < 55; i++) {
      a.speak(994);
      await tester.pump(tick);
    }
    expect(b.audio.heard.toSet(), {994});
    expect(a.w.failed && a.media.muted, isTrue);
    expect(c.media.room, isNot(contains(994)));
    a.w.release(turn);
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('departure, relay disconnect and background stop capture without reopening a held mic', (tester) async {
    final (a, b, c) = await _room(tester);
    var token = a.hold(b);
    await _live(tester, a);
    await tester.runAsync(b.call.leave);
    await tester.pump();
    expect(a.w.failed && a.media.muted, isTrue);
    a.w.release(token);
    token = a.hold(c);
    await _live(tester, a);
    a.w.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 1));
    expect(a.w.interrupted && a.media.muted, isTrue);
    expect(c.audio.opened, isFalse);
    a.w.didChangeAppLifecycleState(AppLifecycleState.resumed);
    a.w.resumeRoom();
    await tester.pump(const Duration(milliseconds: 300));
    token = a.hold(c);
    await _live(tester, a);
    a.eventsIn.add(RoomEvent(_Device.channel.room, closed: true));
    await tester.pump();
    expect(a.w.failed && a.media.muted, isTrue);
    a.w.release(token);
    await tester.runAsync(() => _end(a, b, c));
  });

  test('a misdelivered frame stays sealed, including on another device of the same account', () async {
    final signer = KeysSigner(NetKeys.generate());
    final receiver = KeysSigner(NetKeys.generate());
    final sender = WhisperKeys('room', signer), intended = WhisperKeys('room', receiver);
    sender.update(receiver.id, await intended.card());
    final frame = sender.seal(receiver.id, WhisperKind.audio, 1, 2, Uint8List(320));
    final card = await sender.card();
    for (final other in [WhisperKeys('room', KeysSigner(NetKeys.generate())), WhisperKeys('room', receiver)]) {
      other.update(signer.id, card);
      expect(other.open(signer.id, frame), isNull);
    }
    intended.update(signer.id, card);
    expect(intended.open(signer.id, frame)?.seq, 2);
    sender.update(receiver.id, card);
    expect(sender.seal(receiver.id, WhisperKind.request, 2, 0, null), isNull);
  });

  testWidgets('Recycled whisper targets and a second finger both require an explicit return to room audio', (tester) async {
    final (a, b, c) = await _room(tester);
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    final audience = ValueNotifier<_Device?>(b);
    addTearDown(audience.dispose);
    final old = Voice.instance.session;
    Voice.instance.session = a.call;
    addTearDown(() => Voice.instance.session = old);
    await tester.pumpWidget(WidgetsApp(
      color: const Color(0xff000000),
      pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder w) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => w(c)),
      builder: (_, child) => GlacierTheme(sheet: sheet, attrs: const {'platform': 'mobile'}, child: WhisperLayer(child: child!)),
      home: Center(
        child: ValueListenableBuilder(
          valueListenable: audience,
          builder: (_, peer, _) => peer == null
              ? const SizedBox.shrink()
              : WhisperTarget(whispers: a.w, id: peer.me, name: peer.name, child: const SizedBox.square(dimension: 112)),
        ),
      ),
    ));
    final target = find.byType(WhisperTarget);
    for (final action in ['second finger', 'replace', 'dispose']) {
      final down = await tester.startGesture(tester.getCenter(target));
      await tester.pump(const Duration(milliseconds: 550));
      await _live(tester, a);
      final active = audience.value!;
      expect(a.w.target, active.me);
      if (action == 'second finger') {
        final next = await tester.startGesture(tester.getCenter(target) + const Offset(20, 0));
        await next.up();
      } else {
        audience.value = action == 'replace' ? c : null;
      }
      await tester.pump();
      await down.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(a.w.interrupted, isTrue, reason: action);
      expect(a.w.talking, isFalse);
      expect(a.media.muted, isTrue);
      expect(find.text('Whisper stopped · Room mic off'), findsOneWidget);
      await tester.tap(find.text('Return'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(a.media.muted, isFalse);
    }
    final token = b.hold(a);
    await _live(tester, b);
    b.speak(905);
    await tester.pump(tick);
    expect(find.text('Ben is whispering · Room mic off'), findsOneWidget);
    expect(a.media.muted, isTrue);
    b.w.release(token);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => _end(a, b, c));
  });

  testWidgets('live grid holds, releases and cancels, with a hands-free equivalent and audience cues', (tester) async {
    final (a, b, c) = await _room(tester);
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    final taps = <String>[];
    final call = SpaceCall(
      channel: a.call.channel,
      whispers: a.w,
      people: [
        const SpacePerson(id: 'me', name: 'Ada', me: true),
        SpacePerson(id: b.me, name: 'Ben'),
        SpacePerson(id: c.me, name: 'Cy'),
      ],
      levels: a.media.levels,
      changes: a.call,
      onPerson: (_, p) => taps.add(p.id),
    );
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xff000000),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder w) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => w(c)),
        builder: (_, child) => GlacierTheme(sheet: sheet, attrs: const {'platform': 'mobile'}, child: child!),
        home: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: CallPeople(call: call, layout: CallLayout.grid),
            ),
            WhisperCue(session: a.call),
          ],
        ),
      ),
    );
    final face = find.byWidgetPredicate((w) => w is WhisperTarget && w.id == b.me);
    await tester.tap(face);
    await tester.pump();
    expect(taps, [b.me]);
    final down = await tester.startGesture(tester.getCenter(face));
    expect(a.media.muted, isTrue);
    await tester.pump(const Duration(milliseconds: 550));
    await _live(tester, a);
    expect(find.text('Mic to Ben only'), findsOneWidget);
    await down.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Mic to room'), findsOneWidget);
    final cancelled = await tester.startGesture(tester.getCenter(face));
    await tester.pump(const Duration(milliseconds: 550));
    await _live(tester, a);
    await cancelled.cancel();
    await tester.pump();
    expect(a.w.talking, isFalse);
    expect(a.media.muted, isTrue);
    await tester.tap(find.text('Return'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, [b.me]);
    final node = tester.getSemantics(face);
    final action = node.getSemanticsData().customSemanticsActionIds!.single;
    expect(CustomSemanticsAction.getAction(action)?.label, 'Start or stop whispering to Ben');
    node.owner!.performAction(node.id, SemanticsAction.customAction, action);
    await _live(tester, a);
    await tester.tap(find.text('Stop'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(a.w.blocked, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => _end(a, b, c));
  });
}

Future<void> _end(_Device a, _Device b, _Device c) async {
  for (final d in [a, b, c]) {
    if (d.call.joined) await d.call.leave();
  }
}
