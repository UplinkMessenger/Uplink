// Pages that go from one state to the next, on film: a level, a pairing, the shield, the recovery words, TL;DR, an
// update and the mixer.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/account/computers.dart';
import 'package:ghost_messaging/ui/look/cosmetics_picker.dart';
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/ui/account/security_page.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/ui/shell/update_banner.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';

import '../studio/fixtures.dart';
import 'film.dart';
import 'more_film.dart' show Stage, StageState;

List<double> _speech(int steps, int seed) {
  final r = math.Random(seed);
  final out = <double>[];
  var talking = false, left = 0;
  for (var i = 0; i < steps; i++) {
    if (left-- <= 0) {
      talking = !talking;
      left = talking ? 8 + r.nextInt(30) : 4 + r.nextInt(25);
    }
    out.add(talking ? .25 + r.nextDouble() * .5 : r.nextDouble() * .01);
  }
  return out;
}

class _Guard extends ChangeNotifier implements Net {
  @override
  bool postQuantum = false, postQuantumElsewhere = false, masked = false;
  void say(VoidCallback change) {
    change();
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));

  film('level-up', 'Trace and roll: a nameplate goes up a level', (f) async {
    final plate = CosmeticCatalog.find(CosmeticKind.nameplate, 'galaxy')!;
    void own(int level) => Me.instance.hear({'dir': 'souls', 'n': 0, 'owned': [for (var i = 1; i <= level; i++) plate.levelItem(i)]});
    own(1);
    final at = GlobalKey<StageState>();
    await f.open(size: const Size(560, 340), screen: Stage(key: at, child: (_) => Align(
      alignment: Alignment.topCenter,
      child: Padding(padding: const EdgeInsets.fromLTRB(28, 28, 28, 0), child: Column(mainAxisSize: MainAxisSize.min, children: [LevelPanel(piece: plate)])),
    )));
    f.hideHand();
    await f.shoot('level-up', const Rect.fromLTWH(14, 14, 532, 210), () async {
      await f.roll(300);
      for (var level = 2; level <= plate.topLevel; level++) {
        at.currentState!.say(() => own(level));
        await f.roll(900);
      }
    });
    Me.instance.forgetOwned();
  }, () => data);

  film('pairing', 'Travel and trace: a computer is paired', (f) async {
    var state = <String, Object?>{'phase': 'none'};
    final phone = Sms.calls;
    Sms.calls = _Desk(() => state, phone);
    await f.open(size: const Size(412, 640), ratio: 1.5, platform: 'mobile', screen: const PairComputerScreen(offered: 'GHOSTPAIR1:x'));
    Future<void> say(Map<String, Object?> next, int ms) async {
      state = next;
      Sms.instance.computersChanged.add(null);
      await f.real(10);
      await f.roll(ms);
    }

    f.hideHand();
    await f.shoot('pairing', const Rect.fromLTWH(0, 0, 412, 460), () async {
      await f.roll(300);
      const at = {'name': 'Studio Mac', 'mode': 'both', 'relay': 'https://relay.example:7843/hub'};
      await say({...at, 'phase': 'waiting', 'offered': 'both'}, 1100);
      await say({...at, 'phase': 'code', 'code': '482913'}, 1100);
      await say({...at, 'phase': 'done'}, 1200);
    });
    Sms.calls = phone;
  }, () => data);

  film('shield', 'Trace: the shield is as full as what is on', (f) async {
    final net = _Guard(), had = (AppLock.instance, Tunnel.torStarter);
    AppLock.instance = AppLock(store: FolderLockStore(Directory.systemTemp.createTempSync('uplink-film-lock'), keychain: false), memoryKiB: 16, passes: 1, timers: false);
    Tunnel.torStarter = () async => (port: 9, core: null);
    await f.open(size: const Size(440, 420), platform: 'mobile', screen: Stage(child: (_) => Align(alignment: Alignment.topCenter, child: Padding(padding: const EdgeInsets.all(20), child: SecurityShield(net: net)))));
    f.hideHand();
    await f.shoot('shield', const Rect.fromLTWH(56, 6, 328, 290), () async {
      await f.roll(300);
      net.say(() => net.postQuantum = true);
      await f.roll(800);
      await f.tester.runAsync(() => Tunnel.instance.choose(TunnelWay.tor));
      await f.roll(900);
      await f.tester.runAsync(() => AppLock.instance.setPin('4821'));
      await f.roll(1200);
    });
    await f.tester.runAsync(Tunnel.instance.resetForTest);
    AppLock.instance = had.$1;
    Tunnel.torStarter = had.$2;
  }, () => data);

  film('recovery-words', 'Settle: your words, in their order', (f) async {
    const words = ['orbit', 'maple', 'silver', 'canyon', 'velvet', 'harbor', 'lantern', 'meadow', 'copper', 'willow', 'ember', 'drift'];
    final at = GlobalKey<StageState>();
    var shown = const <String>['', '', '', '', '', '', '', '', '', '', '', ''];
    await f.open(size: const Size(560, 320), screen: Stage(key: at, child: (_) => Padding(padding: const EdgeInsets.all(24), child: Align(alignment: Alignment.topCenter, child: RecoveryWordsGrid(words: shown)))));
    f.hideHand();
    await f.shoot('recovery-words', const Rect.fromLTWH(10, 10, 540, 240), () async {
      await f.roll(200);
      at.currentState!.say(() => shown = words);
      await f.roll(1100);
      at.currentState!.say(() => shown = [for (final _ in words) '']);
      await f.roll(300);
      for (var n = 1; n <= 4; n++) {
        at.currentState!.say(() => shown = [for (final (i, w) in words.indexed) i < n ? w : '']);
        await f.roll(420);
      }
    });
  }, () => data);

  film('update-card', 'Travel: an update, from out to ready', (f) async {
    final notice = UpdateNotice.instance;
    void say(UpdateState u) => notice.debugSet(u);
    await f.open(size: const Size(460, 140), screen: Stage(child: (_) => const Align(alignment: Alignment.topCenter, child: Padding(padding: EdgeInsets.all(16), child: UpdateCard()))));
    f.hideHand();
    await f.shoot('update-card', const Rect.fromLTWH(8, 8, 444, 100), () async {
      await f.roll(150);
      say(const UpdateState(phase: 'available', available: '0.16.0', auto: false));
      await f.roll(900);
      for (final p in [.05, .22, .41, .58, .79, 1.0]) {
        say(UpdateState(phase: 'downloading', available: '0.16.0', auto: false, progress: p));
        await f.roll(320);
      }
      say(const UpdateState(phase: 'ready', available: '0.16.0', auto: false));
      await f.roll(1100);
    });
    say(const UpdateState());
  }, () => data);

  film('caught-up', 'Trace: the last message is read', (f) async {
    await f.open(size: const Size(1180, 820), screen: const TldrDashboard());
    await f.rest();
    // All but the last are read off camera.
    for (var i = 0; i < 12 && find.textContaining('of 1').evaluate().isEmpty; i++) {
      final left = f.tester.widgetList(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('tldr-brief-back-'))).length;
      if (left == 0) break;
      await f.tester.tap(key('tldr-mark'));
      await f.rest();
    }
    f.place(const Offset(500, 420));
    await f.shoot('caught-up', const Rect.fromLTWH(20, 60, 1140, 400), () async {
      await f.roll(200);
      await f.click(key('tldr-mark'), ms: 340);
      await f.real();
      await f.roll(900);
    });
  }, () => data);

  film('mixer-solo', 'Light: one voice stays and the rest step back', (f) async {
    final r = Recording(id: 'film', path: '/none.mp4', space: 'general', at: DateTime(2026, 11, 21, 14, 5), seconds: 47, people: const ['Maya Chen', 'Sam Rivera', 'Zoe Ellis']);
    final p = RecordingPlayback.standing(r, levels: {for (var i = 1; i <= 3; i++) 'v$i': _speech(470, i)}, atSecond: 12.4, now: {'v1': (peak: .5, rms: .25), 'v2': (peak: .3, rms: .12), 'v3': (peak: .4, rms: .2)});
    await f.open(size: const Size(900, 620), screen: RecordingPlaybackDrawer(recording: r, playback: p));
    await f.tester.tap(key('recording-view'));
    await f.rest();
    f.place(const Offset(620, 560));
    await f.shoot('mixer-solo', const Rect.fromLTWH(0, 40, 560, 570), () async {
      await f.roll(150);
      await f.click(key('recording-solo-v2'), ms: 340);
      await f.roll(700);
      await f.click(key('recording-solo-v2'), ms: 200);
      await f.roll(500);
      await f.click(key('recording-mute-v3'), ms: 340);
      await f.roll(700);
    });
    p.dispose();
  }, () => data);
}

/// The phone's side of a pairing, saying [state]; all else is the sample phone's.
class _Desk implements SmsCalls, CapableCalls {
  _Desk(this.state, this.rest);
  final Map<String, Object?> Function() state;
  final SmsCalls rest;
  @override
  Set<String> get caps => (rest as CapableCalls).caps;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async =>
      method.startsWith('desk') ? (method == 'deskPeek' ? {'name': 'Studio Mac'} : state()) as T? : rest.invokeMethod<T>(method, arguments);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
