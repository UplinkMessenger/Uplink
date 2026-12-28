// Ordinary runs exercise each surface once. The release job measures repeated
// mounts after warm-up, on a single worker without coverage instrumentation.
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/emoji/emoji_data.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart' show DevicesScreen;
import 'package:ghost_messaging/ui/people/add_friend_drawer.dart';
import 'package:ghost_messaging/ui/look/background_picker.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/emoji_picker.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/market/marketplace_screen.dart' show MarketplaceScreen;
import 'package:ghost_messaging/ui/people/new_group.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import 'support/benchmark_channels.dart';
import 'support/list_harness.dart';
import 'support/space_call_harness.dart';
import 'themes_test.dart' show benchmarkThemeScreens;

final _out = Platform.environment['UPLINK_BENCH_OUT'];
final _samples = <String, List<int>>{};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(() {
    if (_out == null) return;
    final report = File(_out!)..parent.createSync(recursive: true);
    report.writeAsStringSync(
      jsonEncode({
        'schema': 1,
        'runner': '${Abi.current()}/${Platform.version.split(' ').first}/${Platform.environment['UPLINK_BENCH_RUNNER'] ?? Platform.localHostname}',
        'version': RegExp(r'^version: (\S+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1),
        'samplesUs': _samples,
      }),
    );
  });

  for (final desktop in [false, true]) {
    final layout = desktop ? 'desktop' : 'phone-rtl';
    testWidgets('$layout core screens and available settings render with their controls', (tester) async {
      answerBenchmarkChannels();
      final h = await SpaceHarness.load(tester);
      final emoji = (await tester.runAsync(EmojiData.load))!;
      ListPhone(const []).install();
      final app = AppState()..setTheme(desktop ? 'dark' : 'light');
      final model = SettingsModel(app);
      addTearDown(model.dispose);
      final dir = Directory.systemTemp.createTempSync('uplink-perf-');
      final files = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
      final channel = VoiceChannel.make('Reports', kind: SpaceKind.files);
      files.put(channel, [
        for (var i = 1; i <= 1000; i++)
          SpaceFile(
            id: i.toRadixString(16).padLeft(32, '0'),
            name: 'notes-$i.txt',
            size: i,
            at: i,
            mime: 'text/plain',
            sha: '',
            key: Uint8List(32),
            prefix: Uint8List(8),
            by: 'maya',
            byName: 'Maya',
          ),
      ]);
      addTearDown(() async {
        await files.clear();
        await dir.delete(recursive: true);
      });
      final room = h.room(threaded: true);
      final call = h.call(people: 6, video: const {}, withChat: false);
      final current = ValueNotifier<Widget>(const SizedBox());
      await pumpScreen(
        tester,
        h.sheet,
        ValueListenableBuilder<Widget>(valueListenable: current, builder: (_, page, _) => page),
        app,
        size: desktop ? const Size(1280, 800) : const Size(375, 812),
        direction: desktop ? TextDirection.ltr : TextDirection.rtl,
        platform: desktop ? 'desktop' : 'mobile',
      );

      // Only mounting, laying out and painting the screen plus two follow-up
      // frames are timed. The fixture, teardown and assertions are outside.
      final fixtures = <(String, Widget, Finder)>[];
      void add(String name, Widget page, Finder control) => fixtures.add((name, page, control));

      Future<void> mount(String name, Widget page, Finder control, int round) async {
        final watch = Stopwatch()..start();
        current.value = page;
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        watch.stop();
        if (round >= 0) _samples.putIfAbsent('$layout/$name', () => []).add(watch.elapsedMicroseconds);
        await settle(tester);
        // The last row is built lazily on shorter screens. Keep the
        // scroll out of the mount timing and verify the actual action.
        if (page is NewCircleScreen && control.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            control,
            300,
            scrollable: find.descendant(of: find.byType(NewCircleScreen), matching: find.byType(Scrollable)).first,
          );
          await settle(tester);
        }
        expect(control, findsWidgets, reason: '$layout / $name');
        if (desktop && name == 'emoji') {
          final popover = find.byKey(const ValueKey('action-popover'));
          expect(tester.getSize(popover).width, closeTo(tester.element(popover).tokens.lenOf('25rem'), .01));
          expect(tester.getSize(popover).height, lessThanOrEqualTo(480));
        }
        expect(tester.takeException(), isNull, reason: '$layout / $name');
        current.value = const SizedBox();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      Finder key(String name) => find.byKey(ValueKey(name));
      add('contacts', const ContactsScreen(), key('add-friend'));
      add('add-friend', const AddFriendDrawer(), key('choose-username'));
      add('compose', const ComposeScreen(), find.text('Next'));
      add('group', const NewGroupScreen(), find.text('Create'));
      add('circle', const NewCircleScreen(), key('circle-make'));
      add('files-1000', FilesSpaceScreen(channel: channel, store: files), find.byType(FileRow));
      // The route positions the popover with loose constraints. Forcing the
      // sheet to fill a desktop window would lay out hundreds of extra cells.
      add(
        'emoji',
        Stack(
          children: [
            const SizedBox.expand(),
            EmojiSheet(data: emoji, onPick: (_) {}),
          ],
        ),
        key('emoji-search'),
      );
      add('chat', HangoutChat(room: room), find.textContaining('Bring snacks', findRichText: true));
      add('call-7', TelegramCall(call: call), find.bySemanticsLabel('Leave'));
      final sections = settingsSections.where((s) => s.listed && settingsHere(s, model)).toList();
      expect(sections.map((s) => s.id), containsAll(['security', 'conversations', 'look', 'alerts']));
      for (final s in sections) {
        final control = s.screen == null
            ? find.byWidgetPredicate((w) => w is SectionPage && w.section.id == s.id)
            : switch (s.id) {
                'background' => find.byType(BackgroundPicker),
                'plugins' => find.byType(MarketplaceScreen),
                'archived' => find.byWidgetPredicate((w) => w is ConversationsScreen && w.archived),
                'account-sessions' => find.byType(DevicesScreen),
                _ => throw StateError('Add an assertion for the custom settings screen ${s.id}'),
              };
        add('settings/${s.id}', SettingsSectionScreen(s.id), control);
      }
      // Measure initial Home layout separately from the message-update
      // budget in perf_rooms_test.dart. The last card is below the panel's
      // edge, near enough to be made with those in view.
      final home = ListPhone([
        for (var i = 1; i <= 8; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i', unread: true, minutes: i),
      ]);
      add('home-8-unread', const TldrDashboard(), find.byKey(const ValueKey('tldr-card-text:8'), skipOffstage: false));

      // Space measurements across complete circuits of the app. Repeating
      // a single mount in a tight loop can put the same GC interval into
      // its tail every time. Keep every observation after three warmups.
      expect(fixtures.map((f) => f.$1).toSet(), hasLength(fixtures.length));
      final empty = ListPhone(const []);
      for (var round = _out == null ? 0 : -3; round < (_out == null ? 1 : 15); round++) {
        final start = round * fixtures.length ~/ 15;
        for (var i = 0; i < fixtures.length; i++) {
          final (name, page, control) = fixtures[(start + i) % fixtures.length];
          if (name == 'home-8-unread') home.install();
          await mount(name, page, control, round);
          if (name == 'home-8-unread') empty.install();
        }
      }
      for (final (name, _, _) in fixtures) {
        expect(_samples['$layout/$name'], hasLength(_out == null ? 1 : 15));
      }
      await tester.pumpWidget(const SizedBox());
      current.dispose();
      await room.close();
      await tester.pump(const Duration(seconds: 5));
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
  if (_out != null) benchmarkThemeScreens(_samples);
}
