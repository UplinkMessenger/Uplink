import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../perf_audit6_background_test.dart' show VoicePhone;
import '../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;

// The sixth performance audit, second pass, batch "quiet": how often a computer paired with a phone asks it for its
// spaces and circles (Voice.askPhone), on a clock that moves only as it is told to.
//
// - quiet1: every eight seconds for as long as the app was open, its window hidden or not, each asking waking the phone
//   to be told that nothing had changed.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. Every one is an exact count.

void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final voice = Voice.instance;
  late VoicePhone phone;
  late SmsCalls before;
  var days = 0;

  /// The window as the system says it stands: minimised or wholly covered, and in front again.
  void goes(List<AppLifecycleState> through) => through.forEach(binding.handleAppLifecycleStateChanged);
  void hide() => goes(const [AppLifecycleState.inactive, AppLifecycleState.hidden]);
  void show() => goes(const [AppLifecycleState.inactive, AppLifecycleState.resumed]);

  setUp(() {
    before = Sms.calls;
    Sms.calls = phone = VoicePhone();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost/voicefx'), (call) async => null);
  });
  tearDown(() async {
    voice
      ..stopAsking()
      ..deskClock = DateTime.now
      ..session = null
      ..own = [];
    show();
    await Circles.instance.clear();
    Sms.calls = before;
  });

  /// The computer's app opened, as Voice.start leaves it, and [then] with it open. A day after the one before, so each
  /// begins by asking for the whole list; and years ago, so that what is timed by the device's own clock is later.
  void open(void Function(FakeAsync async) then) => fakeAsync((async) {
        final from = DateTime(2020).add(Duration(days: ++days));
        voice.deskClock = () => from.add(async.elapsed);
        voice.askPhone();
        async.flushMicrotasks();
        then(async);
      });

  /// How many seconds go by before [ok].
  int until(FakeAsync async, bool Function() ok) {
    async.flushMicrotasks();
    for (var s = 0; s <= 600; s++) {
      if (ok()) return s;
      async.elapse(const Duration(seconds: 1));
    }
    fail('not in ten minutes');
  }

  /// A space made on the phone, and whether the computer has it.
  void make(String name) => phone.channels.add({'s': '${phone.channels.length + 1}'.padLeft(64, '0'), 'n': name, 'm': 1});
  bool here(String name) => voice.channels.any((c) => c.name == name);

  /// In [c]'s call as Voice.join leaves it, with no relay and no WebRTC.
  VoiceSession callIn(VoiceChannel c) => VoiceSession(channel: c, route: FakeRoute(FakeHub(), 'me'), media: FakeMedia(), name: 'Me');
  final lounge = VoiceChannel(seed: 'c1' * 32, name: 'Lounge', mine: true);

  group('quiet1: the phone asked for its spaces by a computer', () {
    // The first here, so that in this process nothing has been answered yet.
    test('opened with its window hidden and the phone out of reach: asked at every turn until it answers', () {
      make('Studio');
      phone.away = true;
      hide();
      open((async) {
        // To just after a turn, when the next is as far off as it can be: so in each of these.
        async.elapse(const Duration(seconds: 128));
        expect((phone.missed, phone.lists), (17, 0));
        phone.away = false;
        final waited = until(async, () => here('Studio'));
        _perf('quiet1', 'until the phone\'s spaces are there, the first asking having failed and the window hidden, at most', waited, 's');
        expect(waited, lessThanOrEqualTo(8));
        // And let be from then on.
        final asked = phone.lists;
        async.elapse(const Duration(minutes: 10));
        expect(phone.lists - asked, 5);
      });
    });

    test('an hour of it', () {
      open((async) {
        int hour() {
          final asked = phone.lists;
          async.elapse(const Duration(hours: 1));
          return phone.lists - asked;
        }

        final seen = hour();
        goes(const [AppLifecycleState.inactive]);
        final behind = hour();
        hide();
        final hidden = hour();
        voice.session = callIn(lounge);
        final calling = hour();
        _perf('quiet1', 'the phone asked for its spaces in an hour, the computer\'s window in sight', seen, 'asks');
        _perf('quiet1', 'the phone asked for its spaces in an hour, the window hidden', hidden, 'asks');
        _perf('quiet1', 'the phone asked for its spaces in an hour, the window hidden and a call on', calling, 'asks');
        expect((seen, behind, calling), (450, 450, 450), reason: 'in sight, behind another window but still on the screen, and in a call');
        expect(hidden, 30, reason: 'every two minutes');
      });
    });

    test('a window shown again', () {
      open((async) {
        // Hidden and shown between two turns: nothing is asked for that.
        async.elapse(const Duration(seconds: 1));
        hide();
        async.elapse(const Duration(seconds: 1));
        show();
        async.flushMicrotasks();
        expect(phone.lists, 1);
        hide();
        async.elapse(const Duration(seconds: 302));
        make('Made there');
        final asked = phone.lists;
        show();
        final waited = until(async, () => here('Made there'));
        _perf('quiet1', 'until a space made on the phone while the window was hidden for five minutes is in it once shown, at most', waited, 's');
        expect(waited, 0);
        expect(phone.lists - asked, 1);
      });
    });

    test('a phone back in reach, the window hidden', () {
      open((async) {
        hide();
        async.elapse(const Duration(minutes: 5));
        phone.away = true;
        async.elapse(const Duration(seconds: 124));
        expect(phone.missed, greaterThanOrEqualTo(8));
        make('Made meanwhile');
        phone.away = false;
        final waited = until(async, () => here('Made meanwhile'));
        _perf('quiet1', 'until a phone back in reach is heard, the window hidden, at most', waited, 's');
        expect(waited, lessThanOrEqualTo(8));
        // And let be again.
        final asked = phone.lists;
        async.elapse(const Duration(minutes: 10));
        expect(phone.lists - asked, 5);
      });
    });

    test('a call in a space that is removed on the phone, the window hidden', () {
      phone.channels.add({'s': lounge.seed, 'n': lounge.name, 'm': 1});
      open((async) {
        voice.own = [lounge];
        hide();
        async.elapse(const Duration(minutes: 5));
        voice.session = callIn(lounge);
        async.elapse(const Duration(seconds: 4));
        phone
          ..channels.clear()
          ..gone.add(lounge.seed);
        final waited = until(async, () => voice.session == null);
        _perf('quiet1', 'until a call in a space removed on the phone is left, the window hidden, at most', waited, 's');
        expect(waited, lessThanOrEqualTo(8));
        expect(voice.own, isEmpty);
      });
    });

    test('what changes on either side, the window hidden', () {
      open((async) {
        hide();
        async.elapse(const Duration(minutes: 4));
        make('Made there');
        final waited = until(async, () => here('Made there'));
        _perf('quiet1', 'until a space made on the phone is on a computer whose window is hidden, at most', waited, 's');
        expect(waited, lessThanOrEqualTo(120));
        // Made here, and the phone has not taken it.
        voice.own = [VoiceChannel(seed: 'e2' * 32, name: 'Made here', mine: true)];
        async.elapse(const Duration(minutes: 20));
        _perf('quiet1', 'a space made on the computer told to a phone without it in twenty minutes, the window hidden', phone.toldOf('add').length, 'times');
        expect(phone.toldOf('add'), hasLength(10));
      });
    });

    test('a circle joined on the phone, the window hidden: what is said in it before it is here is not taken as read', () async {
      final made = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final clubs = [for (final name in const ['Book club', 'Climbers']) (await made.make(name: name))!];
      await made.clear();
      phone.told.clear();
      // Connected to a relay, where a space is listened to as soon as it is heard of, and starts read.
      voice
        ..testApp = AppState()
        ..testRoute = FakeRoute(FakeHub(), 'me');
      addTearDown(() => voice
        ..testRoute = null
        ..testApp = null
        ..clearHangouts()
        ..clearRead());
      open((async) {
        int now() => voice.deskClock().millisecondsSinceEpoch;
        // Joined on the phone and heard of here: up to when each of its spaces starts read.
        List<int> joined(Circle c, void Function() meanwhile) {
          phone.circles.add(c.toJson());
          meanwhile();
          until(async, () => Circles.instance.bySeed(c.seed) != null);
          return [for (final s in c.channels) voice.readMarks[s.seed]!];
        }

        expect(joined(clubs.first, () {}), everyElement(greaterThan(now())), reason: 'in sight: up to now');
        hide();
        async.elapse(const Duration(seconds: 30));
        // Eight seconds on, by when it always was here.
        var said = 0;
        final marks = joined(clubs.last, () {
          async.elapse(const Duration(seconds: 8));
          said = now();
        });
        expect(marks, isNotEmpty);
        expect(marks, everyElement(lessThan(said)), reason: 'what is said from then on is not read');
      });
    });

    test('whatever the window, the call and the phone do', () {
      for (var seed = 0; seed < 20; seed++) {
        final random = Random(seed);
        voice
          ..stopAsking()
          ..session = null;
        show();
        phone = Sms.calls = VoicePhone();
        // The phone's one space is named by how often it was renamed, [at] how often it had been by each second.
        var renamed = 0, seen = true;
        void rename() => phone.channels = [
              {'s': 'd1' * 32, 'n': '${renamed++}', 'm': 1},
            ];
        int had() => int.parse(voice.channels.single.name) + 1;
        rename();
        final at = [renamed];
        open((async) {
          var reached = true;
          for (var s = 1; s <= 3600; s++) {
            final turn = (s - 1) ~/ 8 * 8, why = 'seed $seed, second $s';
            if (random.nextInt(30) == 0) rename();
            if (random.nextInt(100) == 0) phone.away = !phone.away;
            if (random.nextInt(150) == 0) voice.session = voice.session == null ? callIn(lounge) : null;
            if (random.nextInt(50) == 0) {
              seen = !seen;
              seen ? show() : hide();
              async.flushMicrotasks();
              // Shown again: no older than it was at the turn before.
              if (seen && reached && !phone.away) expect(had(), greaterThanOrEqualTo(at[turn]), reason: why);
            }
            async.elapse(const Duration(seconds: 1));
            at.add(renamed);
            if (s % 8 > 0) continue;
            reached = !phone.away;
            // Never asked oftener than at every turn; and at each, the newest there is where the window is seen or a call
            // is on, and what the phone had two minutes ago where not.
            expect(phone.lists + phone.missed, lessThanOrEqualTo(1 + s ~/ 8), reason: why);
            if (reached) expect(had(), seen || voice.session != null ? renamed : greaterThanOrEqualTo(at[max(0, s - 120)]), reason: why);
          }
        });
      }
    });
  });
}
