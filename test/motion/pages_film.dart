// The app's pages, on film: files, a theme chosen, a call, the wallet, plugins, the VPN, a voice message, contacts.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show NetSigner;
import 'package:ghost_messaging/plugins/bundled.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_cards.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/network/vpn_page.dart' show VpnHero;
import 'package:ghost_messaging/ui/network/vpn_pill.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/vpn/vpn.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/eth_tx.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart';

import '../files/files_shots.dart' show png;
import '../studio/fixtures.dart';
import '../support/wallet_harness.dart';
import 'film.dart';

const _space = VoiceChannel(seed: '9999999999999999999999999999999999999999999999999999999999999999', name: 'Launch files', kind: SpaceKind.files);

class _NoSigner implements NetSigner {
  @override
  String get id => 'film';
  @override
  Uint8List get publicKey => Uint8List(33);
  @override
  Future<Uint8List> sign(List<int> message) async => Uint8List(64);
}

/// A VPN whose standing is said by the film.
class _Vpn extends Vpn {
  _Vpn() : super(offered: true);
  VpnPhase _at = VpnPhase.off;
  @override
  VpnPhase get phase => _at;
  @override
  bool get on => _at == VpnPhase.on;
  @override
  Future<void> load() async {}
  @override
  Future<void> loadNodes() async {}
  @override
  Future<void> refreshUsage() async {}
  void say(VpnPhase p) {
    _at = p;
    notifyListeners();
  }
}

class _Standing extends StatefulWidget {
  const _Standing({super.key, required this.child});
  final Widget Function(BuildContext context) child;
  @override
  State<_Standing> createState() => _StandingState();
}

class _StandingState extends State<_Standing> {
  void say(VoidCallback change) => setState(change);
  @override
  Widget build(BuildContext context) => ColoredBox(color: context.tokens.color('glacier-bg'), child: widget.child(context));
}

void main() {
  late StudioData data;
  late FilesStore store;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));

  SpaceFile file(int n, String name, int size, String by, int minutes, {String? folder, Uint8List? thumb}) => SpaceFile(
    id: n.toRadixString(16).padLeft(32, '0'), name: name, size: size, mime: FileKind.mimeOf(name), sha: '', key: Uint8List(32), prefix: Uint8List(8),
    by: 'id$by', byName: by, at: DateTime.now().subtract(Duration(minutes: minutes)).millisecondsSinceEpoch, folder: folder, thumb: thumb);

  List<SpaceFile> files() => [
    file(1, 'Cover, wide.jpg', 3200000, 'Maya', 12, folder: 'Cover', thumb: png(192, 128, (x, y) => (24 + x ~/ 3, 40 + y ~/ 2, 90 + (x + y) ~/ 4))),
    file(2, 'Cover, phone.jpg', 2800000, 'Maya', 20, folder: 'Cover', thumb: png(192, 128, (x, y) => (90 + y ~/ 2, 50 + x ~/ 4, 70 + x ~/ 3))),
    file(3, 'Cover notes.md', 3000, 'Zoe', 40, folder: 'Cover'),
    file(4, 'Release plan.pdf', 2100000, 'Sam', 180),
    file(5, 'Budget 2027.xlsx', 84000, 'Priya', 300, folder: 'Planning'),
    file(6, 'Timeline.pptx', 6400000, 'Leo', 500, folder: 'Planning'),
    file(7, 'Icons.zip', 48000000, 'David', 900),
    file(8, 'Voice note.m4a', 1400000, 'Leo', 1500),
  ];

  FilesStore shelves(List<SpaceFile> list) {
    store = FilesStore.forTest(base: null, signer: _NoSigner(), data: Directory.systemTemp.createTempSync('uplink-film-files'));
    return store..put(_space, list, folders: {'Cover', 'Planning'}, info: const FilesInfo(used: 64000000, quota: 2 << 30, maxFile: 2 << 30));
  }

  film('files-depth', 'Travel: into a folder and back', (f) async {
    f.state.set('files_view', 'grid');
    shelves(files());
    await f.open(size: const Size(900, 640), screen: FilesSpaceScreen(channel: _space, store: store));
    f.place(const Offset(420, 420));
    await f.shoot('files-depth', const Rect.fromLTWH(0, 0, 900, 560), () async {
      await f.roll(200);
      await f.click(key('folder-Cover').evaluate().isEmpty ? key('folder-tile-Cover') : key('folder-Cover'), ms: 380);
      await f.roll(900);
      await f.click(key('folder-all'), ms: 420);
      await f.roll(900);
    });
  }, () => data);

  film('files-sort', 'Settle: the same files in another order', (f) async {
    f.state.set('files_view', 'list');
    f.state.set('files_sort', 'newest');
    shelves([for (final x in files()) x.copyWith(clearFolder: true)]);
    await f.open(size: const Size(1180, 640), screen: FilesSpaceScreen(channel: _space, store: store));
    f.place(const Offset(560, 420));
    await f.shoot('files-sort', const Rect.fromLTWH(290, 80, 890, 440), () async {
      await f.roll(200);
      for (final sort in ['Name', 'Size', 'Newest']) {
        await f.click(key('files-sort'), ms: 320);
        await f.roll(320);
        final row = find.text(sort);
        if (row.evaluate().isEmpty) throw StateError('No $sort in the menu');
        await f.click(row.last, ms: 260);
        await f.roll(620);
      }
    });
  }, () => data);

  film('files-preview', 'Travel: from one file to the next', (f) async {
    f.state.set('files_view', 'list');
    f.state.set('files_sort', 'newest');
    shelves(files());
    await f.open(size: const Size(1180, 640), screen: FilesSpaceScreen(channel: _space, store: store));
    await f.tester.tap(key('folder-Cover').evaluate().isEmpty ? key('folder-tile-Cover') : key('folder-Cover'));
    await f.rest();
    f.place(const Offset(560, 420));
    await f.shoot('files-preview', const Rect.fromLTWH(290, 170, 890, 440), () async {
      await f.roll(200);
      for (final n in [2, 3, 1]) {
        await f.click(key('file-${n.toRadixString(16).padLeft(32, '0')}'), ms: 320);
        await f.roll(620);
      }
    });
  }, () => data);

  film('upload', 'Trace: a file goes up', (f) async {
    f.state.set('files_view', 'activity');
    shelves(files());
    await f.open(size: const Size(820, 560), screen: FilesSpaceScreen(channel: _space, store: store));
    f.hideHand();
    final x = Transfer.shown(space: _space, name: 'Launch film.mov', size: 84000000);
    void tell() => store.put(_space, files(), folders: {'Cover', 'Planning'}, info: const FilesInfo(used: 64000000, quota: 2 << 30, maxFile: 2 << 30));
    await f.shoot('upload', const Rect.fromLTWH(0, 0, 820, 480), () async {
      await f.roll(250);
      store.putTransfer(x);
      for (var i = 0; i < 9; i++) {
        x.done = math.min(x.size, x.size * (i + 1) ~/ 9);
        tell();
        await f.roll(140);
      }
      x.state = TransferState.done;
      tell();
      await f.roll(1000);
    });
  }, () => data);

  film('drop', 'Trace: where a file would land', (f) async {
    f.state.set('files_view', 'grid');
    shelves(files());
    await f.open(size: const Size(820, 560), screen: FilesSpaceScreen(channel: _space, store: store));
    f.hideHand();
    await f.shoot('drop', const Rect.fromLTWH(0, 0, 820, 560), () async {
      await f.roll(250);
      FilePlatform.over.value = true;
      store.put(_space, files(), folders: {'Cover', 'Planning'});
      await f.roll(1200);
      FilePlatform.over.value = false;
      store.put(_space, files(), folders: {'Cover', 'Planning'});
      await f.roll(300);
    });
  }, () => data);

  film('theme-wash', 'Light: another theme', (f) async {
    await f.open(over: (child) => ThemeWash(child: child));
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    // The room above the messages, where a press opens nothing.
    f.place(const Offset(760, 180));
    await f.shoot('theme-wash', const Rect.fromLTWH(0, 0, 1180, 760), () async {
      await f.roll(250);
      await f.moveTo(const Offset(700, 210), ms: 260);
      await f.press();
      f.state.setTheme('light');
      await f.roll(1100);
      await f.press();
      f.state.setTheme('dark');
      await f.roll(1000);
    });
  }, () => data);

  film('ringing', 'Trace: a call coming in', (f) async {
    await f.open();
    f.app.openThread(2, [Person.from(person(1))]);
    await f.rest();
    f.place(const Offset(700, 300));
    final ring = VoiceRing(data.room.channel, 'Maya Chen', DateTime.now(), call: 'film', video: true);
    await f.shoot('ringing', const Rect.fromLTWH(300, 0, 620, 300), () async {
      await f.roll(250);
      Voice.instance.ringFor(ring, const Duration(minutes: 1), onUnanswered: () {});
      await f.roll(2100);
      Voice.instance.clearRing(ring);
      await f.roll(600);
    });
  }, () => data);

  film('call', 'A call: who talks, and who is muted', (f) async {
    final levels = ValueNotifier<Map<String, double>>({});
    addTearDown(levels.dispose);
    final muted = <int>{1};
    final at = GlobalKey<_StandingState>();
    await f.open(
      size: const Size(900, 640),
      screen: _Standing(key: at, child: (_) => TelegramCall(call: SpaceCall(
        channel: data.room.channel, room: data.room, levels: levels, changes: levels,
        people: [
          const SpacePerson(id: 'me', name: 'Jordan Lee', me: true),
          for (final i in [0, 1, 2, 4]) SpacePerson(id: 'p$i', name: names[i], muted: muted.contains(i)),
        ],
        since: DateTime.now().subtract(const Duration(minutes: 14)),
        onMute: () {}, onDeafen: () {}, onVideo: () {}, onLeave: () {},
      ))),
    );
    f.hideHand();
    Future<void> say(String who, int ms) async {
      for (var t = 0; t < ms; t += 100) {
        levels.value = {who: .3 + .4 * (math.sin(t / 130) * math.sin(t / 47)).abs()};
        await f.roll(100);
      }
      levels.value = {};
    }

    await f.shoot('call', const Rect.fromLTWH(0, 0, 600, 640), () async {
      await f.roll(200);
      await say('p0', 900);
      at.currentState!.say(() => muted.add(0));
      await f.roll(300);
      await say('p2', 800);
      at.currentState!.say(() => muted.remove(1));
      await f.roll(300);
      await say('p1', 700);
      await f.roll(300);
    });
  }, () => data);

  film('wallet', 'Roll and trace: money that has gone', (f) async {
    final relay = FakeWcRelay();
    var held = '12345678000000000000000';
    ChainRpc chain() => ChainRpc(OwnChain.chain, post: (url, body) async {
      final j = jsonDecode(body) as Map;
      final result = switch (j['method']) {
        'eth_getBalance' => hexQuantity(BigInt.parse(held)),
        'eth_call' => hexQuantity(BigInt.parse('42000000000000000000')),
        'eth_getBlockByNumber' => {'baseFeePerGas': hexQuantity(BigInt.from(50000000000))},
        'eth_maxPriorityFeePerGas' => hexQuantity(BigInt.from(2000000000)),
        'eth_estimateGas' => hexQuantity(BigInt.from(21000)),
        'eth_getCode' => '0x',
        'eth_getTransactionByHash' => null,
        'eth_sendRawTransaction' => () {
          held = '12337178000000000000000';
          return txHashOf(hexBytes(((j['params'] as List).first) as String));
        }(),
        _ => '0x0',
      };
      return (status: 200, body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result}));
    });
    final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, rpc: (c) => chain(), write: (_, _) async => true,
        words: () async => 'test test test test test test test test test test test junk'.split(' '));
    await f.tester.runAsync(w.load);
    await f.open(size: const Size(1100, 860), screen: WalletHome(wallet: w, place: WalletPlace.withdraw, open: (_) async => true));
    Future<void> until(Finder what) async {
      for (var i = 0; i < 60 && what.evaluate().isEmpty; i++) {
        await f.tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await f.tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> write(String k, String words) async {
      await f.tester.enterText(find.descendant(of: key(k), matching: find.byType(EditableText)), words);
      await f.tester.pump();
    }

    await write('wallet-home-out-to', '0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC');
    await write('wallet-home-out-amount', '8.5');
    await f.rest();
    await f.tester.ensureVisible(key('wallet-home-out-send'));
    await f.rest();
    await f.tester.tap(key('wallet-home-out-send'));
    await until(find.text('Approve and send'));
    await f.rest();
    f.place(const Offset(760, 640));
    await f.shoot('wallet', const Rect.fromLTWH(310, 200, 790, 360), () async {
      await f.roll(200);
      await f.click(find.text('Approve and send'), ms: 320);
      for (var i = 0; i < 90; i++) {
        // What is asked of the network answers in real time.
        await f.tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
        await f.roll(20);
      }
    });
    await f.tester.pumpWidget(const SizedBox());
    await f.tester.pump(const Duration(minutes: 1));
    await f.tester.runAsync(w.shut);
  }, () => data);

  film('plugin-add', 'Trace: a plugin is added', (f) async {
    var adding = false, added = false;
    final at = GlobalKey<_StandingState>();
    final all = shippedPlugins.where((p) => const {'translate', 'record', 'embeds', 'actions', 'replies'}.contains(p.id)).take(3).toList();
    await f.open(
      size: const Size(900, 150),
      screen: _Standing(key: at, child: (_) => Padding(
        padding: const EdgeInsets.all(28),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 16, children: [
          for (final (i, p) in all.indexed)
            Expanded(child: PluginCard(plugin: p, added: i == 0 ? added : i == 2, adding: i == 0 && adding, onAdd: () {}, onOpen: () {})),
        ]),
      )),
    );
    f.place(const Offset(460, 134));
    await f.shoot('plugin-add', const Rect.fromLTWH(12, 12, 600, 126), () async {
      await f.roll(200);
      await f.click(key('plugins-add-${all.first.id}'), ms: 340);
      at.currentState!.say(() => adding = true);
      await f.roll(1500);
      at.currentState!.say(() {
        adding = false;
        added = true;
      });
      await f.roll(1100);
    });
  }, () => data);

  film('vpn', 'Trace: the VPN finds its way', (f) async {
    final v = _Vpn(), relays = OfficialRelays(ask: (_) async => null);
    await f.open(
      size: const Size(560, 420),
      screen: _Standing(child: (_) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [VpnPill(vpn: v, relays: relays, side: 28, under: () => null)]),
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, child: VpnHero(vpn: v, relays: relays)),
        ]),
      )),
    );
    f.hideHand();
    await f.shoot('vpn', const Rect.fromLTWH(0, 0, 560, 340), () async {
      await f.roll(300);
      v.say(VpnPhase.connecting);
      await f.roll(2100);
      v.say(VpnPhase.on);
      await f.roll(1300);
    });
  }, () => data);

  film('voice-note', 'A voice message being said', (f) async {
    data.phone.caps.add('sendVoice');
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.place(const Offset(820, 640));
    await f.shoot('voice-note', const Rect.fromLTWH(386, 690, 794, 70), () async {
      await f.roll(200);
      await f.click(key('composer-mic'), ms: 340);
      f.hideHand();
      await f.roll(2800);
    });
    data.phone.caps.remove('sendVoice');
  }, () => data);

  film('contacts-view', 'Travel: contacts another way', (f) async {
    await f.open();
    f.app.contacts();
    await f.rest();
    f.hideHand();
    await f.shoot('contacts-view', const Rect.fromLTWH(386, 0, 794, 620), () async {
      await f.roll(250);
      for (final v in contactViews) {
        f.state.set('contacts_view', v);
        await f.roll(750);
      }
    });
  }, () => data);
}

/// The names of the ways Contacts can be seen (lib/ui/people/contacts.dart).
const contactViews = ['directory', 'cards', 'directory'];
