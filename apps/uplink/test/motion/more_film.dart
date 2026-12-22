// The second round, on film: choosers, forms and rows across the app that move the way the first thirty do.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/account/account_crypto.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/kit/settings_type.dart';
import 'package:ghost_messaging/kit/usage_meter.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/pictures.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/sounds.dart';
import 'package:ghost_messaging/ui/account_screens.dart';
import 'package:ghost_messaging/ui/call_layouts.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/common.dart' show IconTap;
import 'package:ghost_messaging/ui/files_space/my_files.dart';
import 'package:ghost_messaging/ui/hangout_screen.dart';
import 'package:ghost_messaging/ui/invite_people.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/space_chat_files.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/space_invite.dart' show spaceInviteWords;
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_crypto/packet.dart';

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
    final drive = Drive.channelOf(Me.mineKeyOf(AccountCrypto.newWords()));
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

  Future<void> owls(Film f, {String name = 'General', Size size = const Size(1180, 760)}) async {
    await f.open(size: size);
    f.app.openSpace(Circles.instance.bySeed(data.circle.seed)!.channels.firstWhere((c) => c.name == name));
    await f.rest();
  }

  HangoutRoom general() => Voice.instance.heldHangout(data.circle.channels.firstWhere((c) => c.name == 'General'))!;

  film('call-seats', 'Settle: people take their places in a call', (f) async {
    f.state.set(CallLayout.pref, CallLayout.grid.name);
    final levels = ValueNotifier<Map<String, double>>({});
    addTearDown(levels.dispose);
    var here = [0];
    final at = GlobalKey<StageState>();
    await f.open(
      size: const Size(900, 640),
      screen: Stage(key: at, child: (_) => TelegramCall(call: SpaceCall(
        channel: data.room.channel, room: data.room, levels: levels, changes: levels,
        people: [
          const SpacePerson(id: 'me', name: 'Jordan Lee', me: true),
          for (final i in here) SpacePerson(id: 'p$i', name: names[i]),
        ],
        since: DateTime.now().subtract(const Duration(minutes: 14)),
        onMute: () {}, onDeafen: () {}, onVideo: () {}, onLeave: () {},
      ))),
    );
    f.hideHand();
    await f.shoot('call-seats', const Rect.fromLTWH(0, 0, 900, 640), () async {
      await f.roll(300);
      for (final next in [[0, 1], [0, 1, 2], [0, 1, 2, 4, 5], [0, 2, 4, 5], [0, 2]]) {
        at.currentState!.say(() => here = next);
        await f.roll(760);
      }
    });
  }, () => data);

  film('call-speaker', 'Settle: whoever talks comes forward', (f) async {
    f.state.set(CallLayout.pref, CallLayout.speaker.name);
    final levels = ValueNotifier<Map<String, double>>({});
    addTearDown(levels.dispose);
    var now = DateTime(2026);
    await f.open(
      size: const Size(900, 640),
      screen: Stage(child: (_) => CallPeople(
        layout: CallLayout.speaker,
        now: () => now,
        call: SpaceCall(
          channel: data.room.channel, room: data.room, levels: levels, changes: levels,
          people: [
            const SpacePerson(id: 'me', name: 'Jordan Lee', me: true),
            for (final i in [0, 1, 2, 4]) SpacePerson(id: 'p$i', name: names[i]),
          ],
          since: DateTime.now().subtract(const Duration(minutes: 14)),
          onMute: () {}, onDeafen: () {}, onVideo: () {}, onLeave: () {},
        ),
      )),
    );
    f.hideHand();
    Future<void> talk(String who, int tenths) async {
      for (var i = 0; i < tenths; i++) {
        now = now.add(const Duration(milliseconds: 400));
        levels.value = {who: .35 + .1 * (i % 3)};
        await f.roll(100);
      }
    }

    // Everyone large once, off camera, so that each picture is there at both sizes.
    for (final who in ['p1', 'p4', 'p0']) {
      await talk(who, 6);
      await f.rest();
    }
    levels.value = {};
    await f.rest();
    await f.shoot('call-speaker', const Rect.fromLTWH(0, 0, 900, 640), () async {
      await f.roll(200);
      for (final who in ['p1', 'p4', 'p0']) {
        await talk(who, 11);
      }
    });
    f.state.set(CallLayout.pref, CallLayout.auto.name);
  }, () => data);

  film('members', 'Settle: someone comes online', (f) async {
    // Its files' chat holds something too: with nothing kept of it, the members would be waiting for it.
    for (final ch in data.circle.channels) {
      if (Voice.instance.heldHangout(ch) != null) continue;
      final store = MemoryHangoutStore()
        ..keepRoster(ch.chatRoom, Roster.first(ch.owner, kind: ch.kind))
        ..keepMessages(ch.chatRoom, [HangoutMessage(id: 'f', from: 'p0', name: names[0], text: 'Files are up.', at: 1)]);
      Voice.instance.putHangout(HangoutRoom(channel: ch, route: LocalRoute(data.keys.id), name: names[3], signer: KeysSigner(data.keys), store: store));
    }
    final at = GlobalKey<StageState>();
    await f.open(size: const Size(340, 620), screen: Stage(key: at, child: (_) => CircleMembersAside(seed: data.circle.seed, onClose: () {})));
    f.hideHand();
    Future<void> turn(void Function(Map<String, HangoutPerson> here) change, int ms) async {
      at.currentState!.say(() => change(data.room.present));
      await f.roll(ms);
    }

    HangoutPerson online(int i) => HangoutPerson('p$i', name: names[i], pictureHash: ProfilePictures.hashOf(ProfilePictures.instance.of('p$i')!));
    await f.shoot('members', const Rect.fromLTWH(0, 0, 340, 620), () async {
      await f.roll(300);
      await turn((here) => here['p6'] = online(6), 1000);
      await turn((here) => here['p7'] = online(7), 1000);
      await turn((here) => here.remove('p6'), 900);
    });
    data.room.present.remove('p7');
  }, () => data);

  film('voice-people', 'Unfold: people join a voice space', (f) async {
    final at = GlobalKey<StageState>();
    var here = <int>[];
    CircleSpaceView view(BuildContext context) {
      final ch = data.room.channel;
      return CircleSpaceView(
        space: data.circle.manifest.spaces.firstWhere((s) => s.seed == ch.seed), channel: ch,
        inVoice: [for (final i in here) names[i]], people: [for (final i in here) CircleVoicePerson(id: 'p$i', name: names[i])],
      );
    }

    await f.open(
      size: const Size(330, 360),
      screen: Stage(key: at, child: (context) => Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CircleSpaceTile(space: view(context), onPress: () {}),
          Unfold(from: Alignment.topCenter, child: here.isEmpty ? null : CircleVoicePeople(space: view(context), onPress: () {})),
          Text('Design', style: pageText(context.tokens, 14, color: context.tokens.color('app-ink-3'))),
        ]),
      )),
    );
    f.hideHand();
    await f.shoot('voice-people', const Rect.fromLTWH(0, 0, 330, 300), () async {
      await f.roll(250);
      for (final next in [[1], [1, 4], [0, 1, 4], [0, 4], <int>[]]) {
        at.currentState!.say(() => here = next);
        await f.roll(640);
      }
    });
  }, () => data);

  film('mention', 'Unfold and travel: who an @ finds', (f) async {
    await owls(f);
    final field = find.byType(EditableText).last;
    await f.tester.tap(field);
    await f.rest();
    f.hideHand();
    await f.shoot('mention', const Rect.fromLTWH(386, 380, 560, 380), () async {
      await f.roll(200);
      await f.tester.enterText(field, 'Thanks @');
      await f.roll(700);
      for (final k in [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowUp]) {
        await f.tester.sendKeyEvent(k);
        await f.roll(360);
      }
      await f.tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await f.roll(600);
    });
  }, () => data);

  film('pinned', 'Unfold: a message is pinned', (f) async {
    await owls(f);
    f.hideHand();
    await f.shoot('pinned', const Rect.fromLTWH(386, 0, 794, 420), () async {
      await f.roll(250);
      await f.tester.runAsync(() => general().setPin('m1'));
      await f.roll(1000);
      await f.tester.runAsync(() => general().setPin(''));
      await f.roll(700);
    });
  }, () => data);

  film('edited', 'Light: a message changes', (f) async {
    await owls(f);
    f.hideHand();
    await f.shoot('edited', const Rect.fromLTWH(386, 300, 560, 330), () async {
      await f.roll(250);
      final own = general().messages.firstWhere((m) => m.from == data.keys.id);
      general().edit(own, 'Yes, both sizes are in the launch folder, and the banner too.');
      await f.roll(1500);
    });
  }, () => data);

  film('poll', 'Trace and roll: a vote is counted', (f) async {
    // A room of its own, with a poll others have voted in already.
    final ch = data.room.channel, me = data.keys.id, asked = DateTime.now().millisecondsSinceEpoch - 240000;
    final poll = HangoutMessage(id: 'ship', from: 'p0', name: names[0], text: 'When do we ship?', at: asked, poll: PollSpec.of(const ['Friday morning', 'Friday evening', 'Monday']));
    final store = MemoryHangoutStore()
      ..keepRoster(ch.chatRoom, Roster.first(ch.owner, kind: ch.kind))
      ..keepMessages(ch.chatRoom, [HangoutMessage(id: 'said', from: 'p1', name: names[1], text: 'Everything is ready on my side.', at: asked - 60000), poll])
      ..keepVotes(ch.chatRoom, jsonEncode({poll.id: {for (final (i, c) in const [(0, 0), (1, 1), (2, 1)]) 'p$i': PollVote([c], asked + 1000 * i).toJson()}}));
    final room = HangoutRoom(channel: ch, route: LocalRoute(me), name: names[3], signer: KeysSigner(data.keys), store: store);
    await f.open(size: const Size(620, 520), screen: Stage(child: (_) => HangoutChat(room: room)));
    final card = f.tester.getRect(key('poll-ship'));
    f.place(card.bottomRight + const Offset(30, -20));
    await f.shoot('poll', card.inflate(20), () async {
      await f.roll(200);
      await f.click(key('poll-ship-option-0'), ms: 380);
      await f.roll(1000);
      await f.click(key('poll-ship-option-1'), ms: 320);
      await f.roll(1000);
    });
  }, () => data);

  film('picked-files', 'Unfold: files to go with a message', (f) async {
    final faces = [for (final i in [0, 1, 2]) '../../tool/design-studio/faces/$i.jpg'];
    final at = GlobalKey<StageState>();
    var files = <PickedFile>[];
    await f.open(
      size: const Size(620, 260),
      screen: Stage(key: at, child: (context) => Align(alignment: Alignment.bottomCenter, child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Unfold(child: files.isEmpty ? null : SpacePickedStrip(files: [...files], onRemove: (p) => at.currentState!.say(() => files = [for (final x in files) if (x.path != p.path) x]))),
          SpaceComposer(room: data.room),
        ]),
      ))),
    );
    // The pictures are read before the camera rolls: a film's own clock never waits for a disk.
    await f.tester.runAsync(() async {
      for (final p in faces) {
        await precacheImage(ResizeImage(FileImage(File(p)), width: 128), at.currentContext!);
      }
    });
    f.place(const Offset(420, 60));
    await f.shoot('picked-files', const Rect.fromLTWH(0, 40, 620, 220), () async {
      await f.roll(200);
      for (var n = 1; n <= 3; n++) {
        at.currentState!.say(() => files = [for (final p in faces.take(n)) (path: p, owned: false)]);
        await f.roll(n == 1 ? 560 : 420);
      }
      await f.click(find.byWidgetPredicate((w) => w is IconTap && w.label.startsWith('Take off')).at(1), ms: 420);
      await f.roll(700);
      at.currentState!.say(() => files = []);
      await f.roll(600);
    });
  }, () => data);

  film('settings-reveal', 'Unfold: what a switch brings', (f) async {
    await f.open(size: const Size(1180, 1040));
    Sounds.instance.start(f.state);
    f.app.settings('sounds');
    await f.rest();
    final sw = find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == 'In-app sounds');
    f.place(f.tester.getCenter(sw) + const Offset(-60, 120));
    final top = f.tester.getCenter(sw).dy;
    await f.shoot('settings-reveal', Rect.fromLTWH(386, top - 80, 794, 420), () async {
      await f.roll(200);
      for (var i = 0; i < 3; i++) {
        await f.click(sw, ms: i == 0 ? 340 : 60);
        await f.roll(700);
      }
    });
  }, () => data);

  film('copy', 'Trace: a Copy says it was done', (f) async {
    f.tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    await f.open(screen: CircleSettingsPage(seed: data.circle.seed, section: CircleSettingsSection.invite));
    final row = find.text('Copy invite link');
    f.place(f.tester.getCenter(row) + const Offset(120, 90));
    final y = f.tester.getCenter(row).dy;
    await f.shoot('copy', Rect.fromLTWH(300, y - 110, 700, 220), () async {
      await f.roll(200);
      await f.click(row, ms: 340);
      await f.roll(2300);
    });
  }, () => data);

  film('account-steps', 'Travel: the pages of a new account', (f) async {
    const words = ['abandon', 'ability', 'able', 'about', 'above', 'absent', 'absorb', 'abstract', 'absurd', 'abuse', 'access', 'accident'];
    await f.open(size: const Size(412, 720), platform: 'mobile', screen: Stage(child: (_) => const CreateAccountScreen(draft: AccountDraft(words, '0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC'))));
    // Only an example, for the fields on this page.
    for (final field in find.byType(EditableText).evaluate().toList()) {
      await f.tester.enterText(find.byWidget(field.widget), 'an example only');
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await f.rest();
    f.place(const Offset(300, 520));
    await f.shoot('account-steps', const Rect.fromLTWH(0, 0, 412, 720), () async {
      await f.roll(200);
      await f.click(find.text('Next'), ms: 320);
      await f.roll(900);
      await f.click(find.textContaining('written').hitTestable().last, ms: 320);
      await f.roll(1000);
      await f.click(find.text('See the words again'), ms: 320);
      await f.roll(900);
    });
  }, () => data);

  film('meter', 'Trace and roll: what is used', (f) async {
    final at = GlobalKey<StageState>();
    var used = 3200000000;
    await f.open(
      size: const Size(560, 300),
      screen: Stage(key: at, child: (context) => Center(child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        UsageMeter(used: used, free: 10000000000, extra: 5000000000, size: 170, center: UsageMeterWords(big: meterBytes(used), small: 'of 15 GB')),
        const SizedBox(width: 48),
        UsageMeter(used: used ~/ 2, free: 10000000000, size: 120, center: UsageMeterWords(big: meterBytes(used ~/ 2), small: 'of 10 GB')),
      ]))),
    );
    f.hideHand();
    await f.shoot('meter', const Rect.fromLTWH(0, 0, 560, 300), () async {
      await f.roll(300);
      for (final next in [5600000000, 9100000000, 12400000000]) {
        at.currentState!.say(() => used = next);
        await f.roll(900);
      }
    });
  }, () => data);

  film('jump-count', 'Roll: what came while you read back', (f) async {
    await f.open(size: const Size(1010, 760));
    final phone = data.phone, now = DateTime.now().millisecondsSinceEpoch;
    phone.history[1] = [
      for (var i = 0; i < 40; i++)
        <String, Object?>{'id': 9000 - i, 'kind': 'sms', 'address': number(0), 'body': const ['Yes, that works.', 'Can you check the crop on the second one?', 'On it.', 'The banner needs another pass, the edge is soft.'][i % 4], 'date': now - i * 60000, 'outgoing': i % 3 == 0, 'state': i % 3 == 0 ? 'sent' : 'received'},
    ];
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    for (var i = 0; i < 6; i++) {
      f.tester.binding.handlePointerEvent(PointerScrollEvent(position: const Offset(700, 380), scrollDelta: const Offset(0, -240)));
      await f.tester.pump(const Duration(milliseconds: 50));
    }
    await f.rest();
    f.hideHand();
    await f.shoot('jump-count', const Rect.fromLTWH(620, 460, 390, 230), () async {
      await f.roll(250);
      for (var i = 0; i < 3; i++) {
        phone.history[1] = [
          <String, Object?>{'id': 9100 + i, 'kind': 'sms', 'address': number(0), 'body': 'One more thing.', 'date': now + 1000 + i, 'outgoing': false, 'state': 'received'},
          ...phone.history[1]!,
        ];
        Sms.instance.changes.add(1);
        await f.roll(850);
      }
    });
  }, () => data);

  film('invite-picks', 'Trace: people picked to invite', (f) async {
    final buddies = Buddies(_Friends(const [
      Buddy(username: 'maya', id: 'maya-id', key: 'k', name: 'Maya Chen'),
      Buddy(username: 'sam', id: 'sam-id', key: 'k', name: 'Sam Ortiz'),
      Buddy(username: 'riley', id: 'riley-id', key: 'k', name: 'Riley Fox'),
    ]));
    await f.tester.runAsync(buddies.start);
    final target = InviteTarget.space(data.room.channel, send: (_, _) async => const [], words: spaceInviteWords(data.room.channel));
    await f.open(size: const Size(412, 760), platform: 'mobile', screen: Stage(child: (_) => InvitePeopleSheet(target: target, buddies: buddies, contacts: () async => const [], compose: (_) {}, me: '', canText: false, buddyOf: (_) => null)));
    final first = f.tester.getCenter(find.text('Maya Chen').first);
    f.place(first + const Offset(60, 150));
    await f.shoot('invite-picks', Rect.fromLTWH(0, first.dy - 120, 412, 760 - first.dy + 120), () async {
      await f.roll(150);
      for (final n in ['Maya Chen', 'Riley Fox', 'Sam Ortiz', 'Maya Chen']) {
        await f.click(find.text(n), ms: 280);
        await f.roll(520);
      }
    });
  }, () => data);
}

class _Friends implements BuddiesPort {
  _Friends(this.list);
  final List<Buddy> list;
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: 'k');
  @override
  String? get username => 'jordan';
  @override
  String get displayName => 'Jordan';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => jsonEncode([for (final b in list) b.toJson()]);
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}
