// The second round, on film: choosers, forms and rows across the app that move the way the first thirty do.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/bundled.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/files_space/my_files.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart';

import '../studio/fixtures.dart';
import '../support/wallet_harness.dart';
import 'film.dart';

/// Something the film changes, on the app's own ground.
class Stage extends StatefulWidget {
  const Stage({super.key, required this.child});
  final Widget Function(BuildContext context) child;
  @override
  State<Stage> createState() => StageState();
}

class StageState extends State<Stage> {
  void say(VoidCallback change) => setState(change);
  @override
  Widget build(BuildContext context) => ColoredBox(color: context.tokens.color('glacier-bg'), child: widget.child(context));
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));

  film('circle-settings', 'Travel: a circle\'s settings', (f) async {
    await f.open(screen: CircleSettingsPage(seed: data.circle.seed));
    f.place(const Offset(330, 420));
    await f.shoot('circle-settings', const Rect.fromLTWH(0, 0, 900, 560), () async {
      await f.roll(150);
      for (final s in [CircleSettingsSection.members, CircleSettingsSection.invite, CircleSettingsSection.overview]) {
        final row = key('circle-settings-tab-${s.name}');
        if (row.evaluate().isEmpty) continue;
        await f.click(row, ms: 340);
        await f.roll(620);
      }
    });
  }, () => data);

  film('wallet-places', 'Travel: the wallet\'s places', (f) async {
    final w = Wallet(config: testConfig, vault: MemoryVault(), dial: FakeWcRelay().dial, open: (_) async => true, write: (_, _) async => true);
    await f.tester.runAsync(w.load);
    await f.open(size: const Size(1100, 760), screen: WalletHome(wallet: w, open: (_) async => true));
    f.place(const Offset(330, 520));
    await f.shoot('wallet-places', const Rect.fromLTWH(0, 0, 900, 600), () async {
      await f.roll(150);
      for (final p in [WalletPlace.withdraw, WalletPlace.activity, WalletPlace.overview]) {
        await f.click(key('wallet-home-place-${p.name}'), ms: 340);
        await f.roll(620);
      }
    });
    await f.tester.pumpWidget(const SizedBox());
    await f.tester.pump(const Duration(minutes: 1));
    await f.tester.runAsync(w.shut);
  }, () => data);

  film('files-places', 'Travel and settle: the files sidebar', (f) async {
    const drive = VoiceChannel(seed: '7777777777777777777777777777777777777777777777777777777777777777', name: 'My files', kind: SpaceKind.files);
    SpaceFile file(int n, String name, int size, {String? folder}) => SpaceFile(
      id: n.toRadixString(16).padLeft(32, '0'), name: name, size: size, mime: FileKind.mimeOf(name), sha: '', key: Uint8List(32), prefix: Uint8List(8),
      by: 'me', byName: 'You', at: DateTime.now().subtract(Duration(hours: n)).millisecondsSinceEpoch, folder: folder);
    final store = FilesStore.forTest(base: null, signer: KeysSigner(data.keys), data: Directory.systemTemp.createTempSync('uplink-film-drive'));
    store.put(drive, [
      file(1, 'Cover, wide.jpg', 3200000, folder: 'Design/Cover'),
      file(2, 'Icons.zip', 48000000, folder: 'Design/Icons'),
      file(3, 'Brand notes.md', 3000, folder: 'Design'),
      file(4, 'Release plan.pdf', 2100000),
      file(5, 'Budget 2027.xlsx', 84000, folder: 'Planning'),
      file(6, 'Flights.pdf', 640000, folder: 'Travel'),
    ], info: const FilesInfo(used: 640000000, quota: 2 << 30));
    f.state.set(NavStyle.pref, NavStyle.rail.name);
    await f.open(size: const Size(1290, 880));
    f.app.show(MyFilesScreen(drive: () async => drive, store: store), showing: 'files:mine');
    await f.rest();
    debugPrint([for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('drive-')).evaluate()) '${e.widget.key}'].join(' '));
    f.place(const Offset(300, 420));
    await f.shoot('files-places', const Rect.fromLTWH(70, 0, 700, 520), () async {
      await f.roll(150);
      await f.click(key('drive-toggle-Design'), ms: 320);
      await f.roll(640);
      await f.click(key('drive-folder-Design/Icons'), ms: 320);
      await f.roll(640);
      await f.click(key('drive-root'), ms: 360);
      await f.roll(500);
      await f.click(key('drive-toggle-Design'), ms: 320);
      await f.roll(640);
    });
  }, () => data);

  film('plugin-shelves', 'Travel: the shelves of plugins', (f) async {
    final registry = PluginRegistry(shippedPlugins);
    await f.open(size: const Size(1000, 720), screen: Stage(child: (_) => pluginsScreen(registry)));
    final chips = [
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('plugins-chip-')).evaluate()) (e.widget.key! as ValueKey<String>).value,
    ];
    final line = f.tester.getRect(key('plugins-chips'));
    f.place(line.bottomRight + const Offset(-200, 90));
    await f.shoot('plugin-shelves', Rect.fromLTWH(0, (line.top - 70).clamp(0, 720), 1000, 440), () async {
      await f.roll(150);
      for (final i in [1, 3, 2, 0]) {
        await f.click(key(chips[i % chips.length]), ms: 320);
        await f.roll(560);
      }
    });
  }, () => data);

  film('circle-colour', 'Travel: a circle\'s colour', (f) async {
    var hue = 'coral';
    final at = GlobalKey<StageState>();
    await f.open(
      size: const Size(620, 200),
      screen: Stage(key: at, child: (_) => Center(child: SizedBox(width: 560, child: CircleHuePicker(value: hue, onChanged: (h) => at.currentState!.say(() => hue = h))))),
    );
    f.place(const Offset(330, 170));
    final hues = [
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('circle-hue-')).evaluate()) (e.widget.key! as ValueKey<String>).value,
    ];
    await f.shoot('circle-colour', const Rect.fromLTWH(0, 0, 620, 200), () async {
      await f.roll(150);
      for (final i in [5, 2, 7]) {
        await f.click(key(hues[i % hues.length]), ms: 300);
        await f.roll(560);
      }
    });
  }, () => data);
}
