// Loading placeholders, drawn from the real page as grey shapes (lib/ui/common/boned.dart, lib/ui/chat/skeleton.dart).
// They keep the page's layout, are read out once by a screen reader, and fetch nothing themselves.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/chat_settings.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationRow;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/inbox/discord_archive_view.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart';
import 'package:glacier/glacier.dart' show GlacierPressable, GlacierTheme, TokenSheet;

import '../../support/list_harness.dart';

class _Reader implements ArchiveReader {
  final pages = List.generate(2, (_) => Completer<List<ArchivedMessage>>());

  @override
  Future<ArchiveIndex?> index() async => ArchiveIndex(server: 'Test', at: 0);

  @override
  int chunksOf(String seed) => pages.length;

  @override
  Future<List<ArchivedMessage>> page(String seed, int page) => pages[page].future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
    await loader.load();
  });

  testWidgets('a loading placeholder preserves its render box when size, colour and animation group change', (t) async {
    final sheet = await loadSheet(t);
    final tinted = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-skeleton: #00ffff; }').rules]);
    final shape = GlobalKey();
    final phase = ValueNotifier(0);
    addTearDown(phase.dispose);
    await pumpScreen(
      t,
      sheet,
      ValueListenableBuilder(
        valueListenable: phase,
        builder: (_, step, _) => GlacierTheme(
          sheet: step == 0 ? sheet : tinted,
          attrs: {'theme': step == 0 ? 'light' : 'dark'},
          child: Row(
            children: [
              for (var index = 0; index < 2; index++)
                Expanded(
                  child: Skeleton(
                    label: 'Group $index',
                    child: Center(
                      child: index == step
                          ? Bone(key: shape, width: step == 0 ? 36 : 92, height: step == 0 ? 12 : 24, circle: step == 0)
                          : const SizedBox(),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      AppState(),
    );
    final bone = find.byKey(shape);
    final box = t.renderObject<RenderBox>(bone);
    expect(box.size, const Size(36, 12));
    expect(box.getDryLayout(const BoxConstraints(maxWidth: 25)), const Size(25, 12));
    expect(box.getMinIntrinsicWidth(100), 36);
    expect(box.getMaxIntrinsicWidth(100), 36);
    expect(box.getMinIntrinsicHeight(100), 12);
    expect(box.getMaxIntrinsicHeight(100), 12);
    final firstClock = Skeleton.clockOf(t.element(bone));
    expect(firstClock, isNotNull);
    phase.value = 1;
    await t.pump();
    expect(t.renderObject<RenderBox>(bone), same(box));
    expect(Skeleton.clockOf(t.element(bone)), isNot(same(firstClock)));
    expect(box.size, const Size(92, 24));
    expect(box.getMaxIntrinsicWidth(100), 92);
    expect(box.getMaxIntrinsicHeight(100), 24);
    await t.pump(Skeleton.every ~/ 2);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('a component with reserved space and no leaves still paints a skeleton', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    await pumpScreen(tester, sheet, const Center(child: Boned(child: SizedBox(width: 120, height: 48))), AppState());
    final drawn = tester.allRenderObjects.whereType<RenderBoned>().toSet().single;
    expect(drawn.size, const Size(120, 48));
    expect(drawn, paints..rrect());
  });

  testWidgets('stacked tabs only draw the active tab in bones', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    await pumpScreen(
      tester,
      sheet,
      const Center(
        child: Boned(
          child: IndexedStack(index: 1, children: [
            Text('Inactive tab'),
            Column(mainAxisSize: MainAxisSize.min, children: [Text('Title'), Text('Subtitle'), Opacity(opacity: 0, child: Text('Hidden'))]),
          ]),
        ),
      ),
      AppState(),
    );
    expect(tester.allRenderObjects.whereType<RenderBoned>().toSet().single, paintsExactlyCountTimes(#drawRRect, 2));
  });

  testWidgets('shaped surfaces paint in RTL and shaped images stay masked', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    await pumpScreen(
      tester,
      sheet,
      const Center(
        child: Boned(
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: RoundedRectangleBorder(borderRadius: BorderRadiusDirectional.only(topStart: Radius.circular(16))),
              color: Color(0xffefefef),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox.square(
                dimension: 36,
                child: DecoratedBox(decoration: ShapeDecoration(shape: CircleBorder(), image: DecorationImage(image: AssetImage('never-load.png')))),
              ),
              Text('Name'),
            ]),
          ),
        ),
      ),
      AppState(),
      direction: TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
    expect(tester.allRenderObjects.whereType<RenderBoned>().toSet().single, paints..rrect()..rrect());
  });

  testWidgets('the page owns one loading announcement and keeps navigation usable', (tester) async {
    final semantics = tester.ensureSemantics();

    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    var presses = 0;
    const row = ValueKey('action');
    const top = ValueKey('top');
    Widget button(Key key) => GestureDetector(
      key: key,
      onTap: () => presses++,
      behavior: HitTestBehavior.opaque,
      child: const SizedBox(height: 44, child: Center(child: Text('Details'))),
    );
    final loading = ValueNotifier(true);
    await pumpScreen(
      tester,
      sheet,
      ValueListenableBuilder<bool>(
        valueListenable: loading,
        builder: (_, waiting, _) => GhostPage(
          title: 'Testing',
          loadingLabel: waiting ? 'Reading details' : null,
          actions: [SizedBox(width: 76, child: button(top))],
          body: Column(
            children: [
              bonedWhile(waiting, button(row), label: 'Reading action'),
              if (waiting) const SizedBox.square(dimension: 48, child: SkeletonPicture()),
            ],
          ),
        ),
      ),
      AppState(),
    );
    expect(find.bySemanticsLabel('Reading details'), findsOneWidget);
    expect(find.bySemanticsLabel('Reading action'), findsNothing);
    expect(find.bySemanticsLabel('Loading the picture'), findsNothing);
    final before = tester.getRect(find.byKey(row));
    await tester.tapAt(before.center);
    expect(presses, 0);
    await tester.tap(find.byKey(top));
    expect(presses, 1);
    loading.value = false;
    await settle(tester);
    expect(find.byType(Skeleton), findsNothing);
    expect(tester.getRect(find.byKey(row)), before);
    await tester.tap(find.byKey(row));
    expect(presses, 2);
    semantics.dispose();
    loading.dispose();
  });

  testWidgets('loading conversations keep real row dimensions without installing controls', (tester) async {
    ListPhone(const []).install();
    var tapped = false;
    await pumpScreen(tester, await loadSheet(tester), Column(children: [
      const SkeletonCards(most: 1, shrink: true),
      ConversationRow(conversation: SkeletonCards.standIn(0), onPress: () => tapped = true, onLongPress: null),
    ]), AppState());
    final loading = find.descendant(of: find.byType(SkeletonCards), matching: find.byType(ConversationRow));
    final ready = find.byType(ConversationRow).last;
    expect(tester.getSize(loading), tester.getSize(ready));
    expect(find.descendant(of: loading, matching: find.byType(GlacierPressable)), findsNothing);
    expect(find.descendant(of: ready, matching: find.byType(GlacierPressable)), findsOneWidget);
    await tester.tap(ready);
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('a non-scrolling skeleton list builds just the viewport and no rows on ticks', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    final built = <int>[];
    await pumpScreen(
      tester,
      sheet,
      Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: 149,
          child: BonedList(
            count: 1000,
            fill: true,
            row: (_, i) {
              built.add(i);
              return SizedBox(height: 50, child: Text(boneWords(10, i)));
            },
          ),
        ),
      ),
      AppState(),
    );
    expect(built.toSet(), {0, 1, 2});
    final count = built.length;
    await tester.pump(Skeleton.every);
    await settle(tester);
    expect(built, hasLength(count));
  });

  testWidgets('a page placeholder does not fetch link metadata', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    final old = Embeds.fetch;
    var calls = 0;
    addTearDown(() {
      Embeds.fetch = old;
      Embeds.forget();
    });
    Embeds.forget();
    Embeds.fetch = (_) async {
      calls++;
      return (status: 404, body: '');
    };
    await pumpScreen(
      tester,
      sheet,
      const GhostPage(
        title: 'Links',
        loadingLabel: 'Reading links',
        body: Align(
          alignment: Alignment.topLeft,
          child: EmbedCard(url: 'https://youtu.be/dQw4w9WgXcQ'),
        ),
      ),
      AppState(),
    );
    expect(find.byType(EmbedView), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('the group name field and members keep their positions while preferences load', (tester) async {
    final sheet = await loadSheet(tester);
    final phone = ListPhone(const [])
      ..held.addAll(['conversation', 'rcsGroup'])
      ..install();
    await pumpScreen(
      tester,
      sheet,
      const ChatSettingsScreen(
        thread: 3,
        people: [Person(address: '2025550181', name: 'Avery'), Person(address: '2025550182', name: 'Jo')],
      ),
      AppState(),
    );
    final field = find.byType(EditableText).first;
    final member = find.text('Avery').first;
    final before = (tester.getRect(field), tester.getRect(member));
    expect(find.bySemanticsLabel('Loading the group'), findsOneWidget);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/group-bones.png'));
    phone.release();
    await settle(tester);
    expect(find.bySemanticsLabel('Loading the group'), findsNothing);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/group-real.png'));
    expect((tester.getRect(field), tester.getRect(member)), before);
  });

  testWidgets('conversation settings show the known person while awaiting preferences', (tester) async {
    final sheet = await loadSheet(tester);
    final phone = ListPhone(const [])
      ..held.addAll(['conversation', 'e2e'])
      ..install();
    await pumpScreen(
      tester,
      sheet,
      const ChatSettingsScreen(
        thread: 3,
        people: [Person(address: '2025550181', name: 'Avery')],
      ),
      AppState(),
    );
    expect(find.textContaining('Avery'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Mute notifications'), 300, scrollable: find.byType(Scrollable).first);
    await settle(tester);
    expect(find.byType(Boned), findsWidgets);
    if (autoUpdateGoldenFiles) {
      await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/preferences-waiting.png'));
    }
    phone.release();
    await settle(tester);
    expect(find.byType(Boned), findsNothing);
    if (autoUpdateGoldenFiles) {
      await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/preferences-real.png'));
    }
  });

  testWidgets('archive pagination leaves existing messages visible and offers retry on error', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    final reader = _Reader();
    await pumpScreen(tester, sheet, DiscordArchiveView(reader: reader, seed: 'space', name: 'general'), AppState());
    final more = find.byKey(const ValueKey('discord-archive-more'));
    final recent = find.byKey(const ValueKey('discord-archive-recent'));
    expect(find.byType(SkeletonChat), findsOneWidget);
    expect(more, findsNothing);
    reader.pages.first.complete(const [ArchivedMessage(id: 'recent', at: 60000, from: 'user', text: 'Latest')]);
    await settle(tester);
    expect(recent, findsOneWidget);
    expect(find.byType(SkeletonChat), findsNothing);
    await tester.tap(more);
    await settle(tester);
    expect(find.byType(SkeletonChat), findsOneWidget);
    expect(recent, findsOneWidget);
    reader.pages.last.completeError(StateError('Unavailable'));
    await settle(tester);
    expect(find.byType(SkeletonChat), findsNothing);
    expect(more, findsOneWidget);
    expect(recent, findsOneWidget);
  });
}
