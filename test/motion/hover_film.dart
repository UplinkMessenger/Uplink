// The one hover on film: a ground the pointer carries from what it is on to its neighbour (HoverGround, the kit's). Once on
// a board of every kind of control, then on the app's own screens.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, IconTap;
import 'package:ghost_messaging/plugins/settings.dart' show pluginsScreen;
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart';

import '../studio/fixtures.dart';
import '../support/wallet_harness.dart';
import 'film.dart';
import 'more_film.dart' show Stage;

/// What a control has under it at rest: nothing, a ground of its own, or the ink itself.
enum Ground { none, own, ink }

/// Every kind of control the app has, once.
class _Board extends StatelessWidget {
  const _Board();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink'), soft = t.color('app-ink-2'), quiet = t.color('app-ink-3'), paper = t.color('app-paper'), raised = t.color('app-paper-2');
    TextStyle words(double size, Color color, [FontWeight w = FontWeight.w500]) => TextStyle(fontFamily: 'Inter Variable', fontSize: size, height: 1.3, color: color, fontWeight: w, fontVariations: [ui.FontVariation('wght', w.value.toDouble())]);
    Widget tool(String k, LucideIcon icon) => IconTap(key: ValueKey(k), icon: icon, label: k, size: 19, box: 36, color: soft, onPressed: () {});
    Widget row(int i, String said, String when) => GlacierPressable(onPressed: () {}, key: ValueKey('row-$i'), builder: (_, _) => HoverShape(radius: 12, child: Padding(
      padding: const EdgeInsets.all(10),
      child: Row(children: [
        Avatar(people: [Person(name: names[i], address: number(i), photo: photo(i))], size: 38, presence: false),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(names[i], style: words(14, ink, FontWeight.w600))), Text(when, style: words(12, quiet))]),
          const SizedBox(height: 1),
          Text(said, maxLines: 1, overflow: TextOverflow.ellipsis, style: words(13, soft, FontWeight.w400)),
        ])),
      ]),
    )));
    Widget button(String k, String label, Ground g, {LucideIcon? icon}) => GlacierPressable(onPressed: () {}, key: ValueKey(k), builder: (_, _) {
      final c = g == Ground.ink ? paper : g == Ground.own ? ink : soft;
      return Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: g == Ground.none ? null : BoxDecoration(color: g == Ground.ink ? ink : t.color('app-paper-3'), borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [if (icon != null) ...[AppIcon(icon, size: 16, color: c, wash: false), const SizedBox(width: 8)], Text(label, style: words(14, c, FontWeight.w600))]),
      );
    });
    Widget choice(String k, String label, LucideIcon icon) => GlacierPressable(onPressed: () {}, key: ValueKey(k), builder: (_, _) => HoverShape(radius: 8, child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(children: [AppIcon(icon, size: 16, color: soft), const SizedBox(width: 10), Text(label, style: words(13.5, soft))]),
    )));
    Widget tile(String k, String name, String kind, Color hue, LucideIcon icon) => Expanded(child: GlacierPressable(onPressed: () {}, key: ValueKey(k), builder: (_, _) => Container(
      height: 104,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 34, height: 34, decoration: BoxDecoration(color: hue.withValues(alpha: .18), borderRadius: BorderRadius.circular(9)), child: Center(child: AppIcon(icon, size: 18, color: hue, wash: false))),
        const Spacer(),
        Text(name, style: words(13, ink, FontWeight.w600)),
        Text(kind, style: words(11.5, quiet)),
      ]),
    )));
    return ColoredBox(
      color: paper,
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 316, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const SizedBox(width: 10),
              Expanded(child: Text('Messages', style: words(19, ink, FontWeight.w700))),
              Row(children: [tool('search', Lucide.search), const SizedBox(width: 4), tool('phone', Lucide.phone), const SizedBox(width: 4), tool('folder', Lucide.folder), const SizedBox(width: 4), tool('pen', Lucide.squarePen)]),
            ]),
            const SizedBox(height: 14),
            Column(children: [
              row(0, 'The desktop version is ready.', '1:28 PM'), const SizedBox(height: 2),
              row(1, 'I booked the room for Friday.', '1:19 PM'), const SizedBox(height: 2),
              row(2, 'Can we try a tighter crop?', '1:14 PM'), const SizedBox(height: 2),
              row(4, 'Both sizes are in the launch folder.', '1:01 PM'), const SizedBox(height: 2),
              row(5, 'I added my notes.', '12:54 PM'),
            ]),
          ])),
          const SizedBox(width: 36),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              button('join', 'Join call', Ground.ink, icon: Lucide.phone), const SizedBox(width: 10),
              button('invite', 'Invite', Ground.own), const SizedBox(width: 10),
              button('later', 'Not now', Ground.none),
            ]),
            const SizedBox(height: 26),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 188,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(13), border: Border.all(color: t.color('app-rule'))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  choice('c0', 'Reply', LucideMore.reply), choice('c1', 'Copy text', Lucide.copy), choice('c2', 'Pin to top', Lucide.pin), choice('c3', 'Archive', Lucide.archive),
                ]),
              ),
            ]),
            const SizedBox(height: 26),
            Row(children: [
              tile('t0', 'Release plan.pdf', '1.2 MB', const Color(0xFFFF8A5C), Lucide.fileText), const SizedBox(width: 12),
              tile('t1', 'Cover, wide.jpg', '3.2 MB', const Color(0xFFB58CFF), Lucide.image),
            ]),
          ])),
        ]),
      ),
    );
  }
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));

  film('hover-carry', 'Travel: one ground, carried along', (f) async {
    await f.open(size: const Size(760, 440), screen: Stage(child: (_) => const _Board()));
    Offset at(String k, [Offset by = Offset.zero]) => f.tester.getCenter(key(k)) + by;
    f.place(at('search', const Offset(-70, 6)));
    await f.shoot('hover-carry', const Rect.fromLTWH(0, 0, 760, 396), () async {
      Future<void> go(String k, {Offset by = Offset.zero, int ms = 260, int stay = 200}) async {
        await f.moveTo(at(k, by), ms: ms);
        await f.roll(stay);
      }

      await f.roll(160);
      await go('search', ms: 240, stay: 180);
      await go('phone', ms: 180, stay: 140);
      await go('folder', ms: 180, stay: 140);
      await go('pen', ms: 180, stay: 220);
      await go('row-0', by: const Offset(60, 4), ms: 260);
      await go('row-1', by: const Offset(20, 2), stay: 140);
      await go('row-2', by: const Offset(-30, 0), stay: 260);
      await go('later', by: const Offset(6, 4), ms: 460);
      await go('invite', stay: 220);
      await go('join', stay: 320);
      await go('c0', by: const Offset(-20, 0), ms: 300, stay: 140);
      await go('c1', by: const Offset(-10, 0), ms: 180, stay: 120);
      await go('c2', ms: 180, stay: 120);
      await go('c3', by: const Offset(10, 0), ms: 180, stay: 200);
      await go('t0', by: const Offset(0, 10), ms: 300, stay: 260);
      await go('t1', by: const Offset(20, 0), ms: 320, stay: 380);
      await f.moveTo(at('t1', const Offset(40, -98)), ms: 320);
      await f.roll(420);
    });
  }, () => data);

  /// What can be pressed inside [view], from the top, each line from its start.
  List<Offset> pressed(Film f, Rect view, {double most = double.infinity}) {
    final all = <Rect>[
      for (final e in find.byType(GlacierPressable).evaluate())
        if (e.renderObject case final RenderBox box when box.hasSize && (e.widget as GlacierPressable).onPressed != null)
          if (box.localToGlobal(Offset.zero) & box.size case final r when view.contains(r.center) && r.height < most) r,
    ]..sort((a, b) => (a.center.dy - b.center.dy).abs() > 8 ? a.center.dy.compareTo(b.center.dy) : a.center.dx.compareTo(b.center.dx));
    return [for (final r in all) r.center];
  }

  Future<void> along(Film f, Iterable<Offset> all, {int ms = 200, int stay = 140}) async {
    for (final at in all) {
      await f.moveTo(at, ms: ms);
      await f.roll(stay);
    }
    await f.roll(200);
  }

  Future<void> chats(Film f, String name) async {
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.place(const Offset(600, 360));
    await f.shoot(name, const Rect.fromLTWH(0, 40, 760, 720), () async {
      await f.roll(100);
      await along(f, pressed(f, const Rect.fromLTWH(76, 40, 310, 90), most: 60));
      await along(f, [for (final id in [6, 5, 4, 3]) if (key('swipe-$id').evaluate().isNotEmpty) f.tester.getCenter(key('swipe-$id')) + Offset(10.0 * id, 0)]);
      await along(f, pressed(f, const Rect.fromLTWH(0, 60, 70, 700)).take(6));
      await along(f, pressed(f, const Rect.fromLTWH(390, 680, 370, 80), most: 60));
    });
  }

  film('hover-chats', 'The chats, the rail and the composer', (f) => chats(f, 'hover-chats'), () => data);

  film('hover-daylight', 'The same in the light', (f) async {
    f.state.setTheme('light');
    await chats(f, 'hover-daylight');
    f.state.setTheme('dark');
  }, () => data);

  film('hover-menu', 'Down a menu', (f) async {
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.place(const Offset(300, 420));
    await f.tester.tapAt(f.tester.getCenter(key('swipe-5')), buttons: 2);
    await f.rest();
    final rows = pressed(f, const Rect.fromLTWH(70, 60, 700, 690), most: 40).where((p) => p.dx > 200).toList();
    await f.shoot('hover-menu', const Rect.fromLTWH(70, 150, 470, 460), () async {
      await f.roll(100);
      await along(f, rows.take(7), ms: 160, stay: 100);
      await along(f, rows.take(5).toList().reversed, ms: 140, stay: 80);
      await f.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await f.roll(300);
    });
  }, () => data);

  film('hover-settings', 'Settings', (f) async {
    await f.open();
    f.app.settings('appearance');
    await f.rest();
    f.place(const Offset(330, 640));
    await f.shoot('hover-settings', const Rect.fromLTWH(70, 40, 1000, 640), () async {
      await f.roll(100);
      await along(f, pressed(f, const Rect.fromLTWH(76, 100, 300, 420), most: 60).take(6), ms: 180, stay: 110);
      await along(f, pressed(f, const Rect.fromLTWH(400, 60, 660, 560)).take(12));
    });
  }, () => data);

  film('hover-market', 'Plugins', (f) async {
    await f.open(size: const Size(1000, 720), screen: Stage(child: (_) => pluginsScreen(PluginRegistry(shippedPlugins))));
    f.place(const Offset(500, 700));
    await f.shoot('hover-market', const Rect.fromLTWH(0, 0, 1000, 720), () async {
      await f.roll(100);
      await along(f, pressed(f, const Rect.fromLTWH(0, 0, 1000, 700)).take(18));
    });
  }, () => data);

  film('hover-call', 'In a call', (f) async {
    final levels = ValueNotifier<Map<String, double>>({});
    addTearDown(levels.dispose);
    f.state.setTheme('light');
    await f.open(
      size: const Size(900, 640),
      screen: Stage(child: (_) => TelegramCall(call: SpaceCall(
        channel: data.room.channel, room: data.room, levels: levels, changes: levels,
        people: [
          const SpacePerson(id: 'me', name: 'Jordan Lee', me: true),
          for (final i in [0, 1, 2, 4]) SpacePerson(id: 'p$i', name: names[i], muted: i == 1),
        ],
        since: DateTime.now().subtract(const Duration(minutes: 14)),
        onMute: () {}, onDeafen: () {}, onVideo: () {}, onLeave: () {},
      ))),
    );
    f.place(const Offset(300, 300));
    await f.shoot('hover-call', const Rect.fromLTWH(0, 0, 900, 640), () async {
      await f.roll(100);
      await along(f, pressed(f, const Rect.fromLTWH(0, 0, 900, 640)).take(14));
    });
    f.state.setTheme('dark');
  }, () => data);

  film('hover-wallet', 'The wallet', (f) async {
    final w = Wallet(config: testConfig, vault: MemoryVault(), dial: FakeWcRelay().dial, open: (_) async => true, write: (_, _) async => true);
    await f.tester.runAsync(w.load);
    await f.open(size: const Size(1100, 760), screen: WalletHome(wallet: w, open: (_) async => true));
    f.place(const Offset(330, 520));
    await f.shoot('hover-wallet', const Rect.fromLTWH(0, 0, 1100, 760), () async {
      await f.roll(100);
      await along(f, pressed(f, const Rect.fromLTWH(0, 0, 1100, 760)).take(16));
    });
    await f.tester.pumpWidget(const SizedBox());
    await f.tester.pump(const Duration(minutes: 1));
    await f.tester.runAsync(w.shut);
  }, () => data);
}
