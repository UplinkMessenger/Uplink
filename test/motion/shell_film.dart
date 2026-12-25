// The window's own parts, on film: a circle's list, the panels beside a page, menus, search, Settings, the lock.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/app/island_notice.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/account/app_lock_ui.dart';

import '../studio/fixtures.dart';
import 'film.dart';

class _Kept extends AppLockStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v.isEmpty ? null : v;
}

class _NoReader extends AppLockPlatform {
  @override
  Future<bool> canBiometric() async => false;
  @override
  Future<bool> askBiometric(String reason) async => false;
  @override
  Future<void> secure(bool on) async {}
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));
  Finder space(String name) => key('circle-space-${data.circle.channels.firstWhere((c) => c.name == name).seed}');
  Circle circle() => Circles.instance.bySeed(data.circle.seed)!;

  Future<void> owls(Film f, {Size size = const Size(1180, 760)}) async {
    await f.open(size: size);
    f.app.openSpace(circle().channels.firstWhere((c) => c.name == 'Launch room'));
    await f.rest();
  }

  film('travel-spaces', 'Travel: a circle\'s spaces', (f) async {
    await owls(f);
    final from = f.tester.getRect(space('Launch room'));
    f.place(from.center + const Offset(60, 70));
    await f.shoot('travel-spaces', Rect.fromLTWH(70, from.top - 110, 316, 330), () async {
      await f.roll(150);
      await f.click(space('Engineering'), ms: 320);
      await f.roll(600);
      await f.click(space('General'), ms: 380);
      await f.roll(700);
    });
  }, () => data);

  film('group-fold', 'Unfold: a group of spaces', (f) async {
    await owls(f);
    final from = f.tester.getRect(space('Launch room'));
    final head = key('circle-grouping-Product');
    f.place(from.center + const Offset(60, 90));
    await f.shoot('group-fold', Rect.fromLTWH(70, from.top - 130, 316, 380), () async {
      await f.roll(150);
      await f.click(head, ms: 360);
      await f.roll(800);
      await f.press();
      await f.roll(800);
    });
  }, () => data);

  film('side-panel', 'Unfold: a thread beside the chat', (f) async {
    await owls(f);
    final line = find.text('Mobile crop');
    f.place(f.tester.getCenter(line.first) + const Offset(120, 120));
    await f.shoot('side-panel', const Rect.fromLTWH(386, 0, 794, 640), () async {
      await f.roll(200);
      await f.click(line, ms: 320);
      await f.roll(1100);
      await f.click(find.byKey(const ValueKey('thread-panel-close')), ms: 420);
      await f.roll(700);
    });
  }, () => data);

  film('reply-bar', 'Unfold: the message being answered', (f) async {
    await owls(f);
    f.place(const Offset(760, 640));
    final words = find.textContaining('Is the mobile crop ready too?').first;
    await f.shoot('reply-bar', const Rect.fromLTWH(386, 440, 540, 320), () async {
      await f.roll(100);
      await f.moveTo(f.tester.getCenter(words), ms: 300);
      // The bar over a message comes half a second after the pointer rests on it.
      await f.roll(640);
      await f.click(key('hover-reply'), ms: 280);
      await f.moveTo(const Offset(700, 600), ms: 300);
      await f.roll(600);
      await f.click(key('space-replying-stop'), ms: 320);
      await f.roll(700);
    });
  }, () => data);

  film('menu-unfold', 'Unfold: a menu comes out of what was pressed', (f) async {
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.place(const Offset(300, 420));
    await f.shoot('menu-unfold', const Rect.fromLTWH(70, 150, 470, 460), () async {
      await f.roll(150);
      await f.menu(key('swipe-5'), ms: 320);
      await f.roll(700);
      await f.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await f.roll(400);
      await f.menu(key('swipe-4'), ms: 300);
      await f.roll(800);
    });
  }, () => data);

  film('search', 'Search arrives, and its place travels', (f) async {
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.hideHand();
    await f.shoot('search', const Rect.fromLTWH(90, 40, 1000, 660), () async {
      await f.roll(200);
      f.app.quickSwitch();
      await f.roll(800);
      for (final k in [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowUp]) {
        await f.tester.sendKeyEvent(k);
        await f.roll(260);
      }
      await f.roll(400);
    });
  }, () => data);

  film('travel-settings', 'Travel: Settings', (f) async {
    await f.open();
    f.app.settings('appearance');
    await f.rest();
    f.place(const Offset(260, 480));
    await f.shoot('travel-settings', const Rect.fromLTWH(70, 60, 560, 480), () async {
      await f.roll(150);
      final rows = [
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('settings-nav-')).evaluate())
          if (e.renderObject case final RenderBox box when box.hasSize && box.localToGlobal(Offset.zero).dy < 460) (e.widget.key! as ValueKey<String>).value,
      ];
      for (final i in [3, 5, 1]) {
        await f.click(key(rows[i % rows.length]), ms: 300);
        await f.roll(560);
      }
    });
  }, () => data);

  film('notice', 'A notice comes and goes by the corner', (f) async {
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.hideHand();
    // Its face is read once off camera.
    IslandNotices.say(5, 'David Park', 'The new icons look good.', people: [Person.from(person(4))]);
    await f.rest();
    IslandNotices.latest.value = null;
    await f.rest();
    await f.shoot('notice', const Rect.fromLTWH(660, 0, 520, 300), () async {
      await f.roll(250);
      IslandNotices.say(5, 'David Park', 'The new icons look good.', people: [Person.from(person(4))]);
      await f.roll(1200);
      IslandNotices.latest.value = null;
      await f.roll(700);
    });
  }, () => data);

  film('lock', 'The lock: digits, a wrong one, and in', (f) async {
    final lock = AppLock(store: _Kept(), platform: _NoReader(), hasher: PinHash.here, memoryKiB: 16, passes: 1, timers: false);
    await lock.load();
    await lock.setPin('2468');
    await f.open(size: const Size(412, 860), platform: 'mobile', over: (child) => AppLockGate(lock: lock, child: child));
    lock.lockNow();
    await f.rest();
    Future<void> type(String pin) async {
      for (final d in pin.split('')) {
        await f.click(key('pin-key-$d'), ms: 100);
        await f.roll(80);
      }
      await f.click(key('pin-submit'), ms: 160);
    }

    f.place(const Offset(206, 640));
    await f.shoot('lock', const Rect.fromLTWH(0, 0, 412, 860), () async {
      await f.roll(200);
      await type('2466');
      await f.roll(1000);
      await type('2468');
      await f.roll(900);
    });
  }, () => data);
}
