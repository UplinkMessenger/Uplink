// The page that clones a Discord server into a circle (lib/ui/inbox/discord_cloner_screen.dart): choosing the server,
// channels and days, then cancelling or failing part way without leaving two circles or a stray folder.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/discord_clone/cloner.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/ui/inbox/discord_cloner_screen.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../support/archive_fake.dart';
import '../support/clone_fakes.dart';
import '../support/list_harness.dart';

class _Scratch extends Fake implements Directory {
  final created = Completer<Directory>();
  int requests = 0;

  @override
  Future<Directory> createTemp([String? prefix]) {
    requests++;
    return created.future;
  }
}

final class _Storage extends IOOverrides {
  final scratch = _Scratch();
  @override
  Directory getSystemTempDirectory() => scratch;
}

class _BusyDirectory extends Fake implements Directory {
  final deletions = <bool>[];
  @override
  Future<Directory> delete({bool recursive = false}) async {
    deletions.add(recursive);
    throw const FileSystemException('Directory not empty');
  }
}

class _Server extends FakeCloneHelper {
  _Server({super.failChat}) : super(chats: const {});
  late final firstRead = Completer<Map<String, Object?>>();
  bool holdLayout = false;
  final pages = <(String, int?, int?)>[];

  @override
  Future<Map<String, Object?>> layout(String server) async {
    asked.add('layout $server');
    if (holdLayout && server == '100') return firstRead.future;
    return {...fakeServer(), 'id': server, 'icon': ''};
  }

  @override
  Future<({List<Map<String, Object?>> messages, bool more, String next})> page(String chat, {int? after, int? before, String? cursor}) {
    pages.add((chat, after, before));
    return super.page(chat, after: after, before: before, cursor: cursor);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a selected calendar day ends at the following local midnight, including clock changes', () {
    // These are short and long local days in America/New_York. The midnight
    // boundaries are correct in other time zones as well, including UTC.
    for (final (day, next) in [(DateTime(2024, 3, 10), DateTime(2024, 3, 11)), (DateTime(2024, 11, 3), DateTime(2024, 11, 4))]) {
      final selected = CloneRange.between(day, day);
      expect(selected.from, day.millisecondsSinceEpoch);
      expect(selected.to, next.millisecondsSinceEpoch);
      expect(selected.holds(next.millisecondsSinceEpoch - 1), isTrue);
      expect(selected.holds(next.millisecondsSinceEpoch), isFalse);
      final before = DateTime(day.year, day.month, day.day - 1);
      final reversed = CloneRange.between(day, before);
      expect(reversed.from, before.millisecondsSinceEpoch);
      expect(reversed.to, next.millisecondsSinceEpoch);
    }
  });

  late _Server helper;
  late FakeCloneCircles circles;
  late Directory dir;
  setUp(() {
    helper = _Server();
    circles = FakeCloneCircles();
    dir = Directory.systemTemp.createTempSync('uplink-cloner-options-');
  });
  tearDown(() async {
    await helper.waitsOut.close();
    dir.deleteSync(recursive: true);
  });

  Finder keyed(String id) => find.byKey(ValueKey('discord-cloner-$id'));
  Future<void> show(WidgetTester t, {bool allocate = false}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      DiscordClonerScreen(helper: helper, circles: circles, files: SealingArchiveFiles(), temp: allocate ? null : dir),
      AppState(),
      size: const Size(600, 3300),
      platform: 'desktop',
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await settle(t);
    await t.tap(target);
    await settle(t);
  }

  Future<void> day(WidgetTester t, String field, String value) async {
    await tap(t, find.text(field));
    await t.enterText(find.byType(EditableText), value);
    await tap(t, find.byKey(const ValueKey('words-save')));
  }

  testWidgets('the cloner settings row opens the sign-in explanation when Discord is disabled', (t) async {
    Inbox.instance = Inbox.of([]);
    addTearDown(() => Inbox.instance = null);
    await pumpScreen(t, await loadSheet(t), ListView(children: const [DiscordClonerRow()]), AppState());
    await tap(t, keyed('row'));
    expect(find.byType(DiscordClonerScreen), findsOneWidget);
    expect(keyed('sign-in'), findsOneWidget);
  });

  testWidgets('an unavailable server explains the failure and can be replaced by another server', (t) async {
    helper.holdLayout = true;
    await show(t);
    await tap(t, keyed('server-100'));
    expect(keyed('channel-general'), findsNothing);
    helper.firstRead.completeError(StateError('Cannot read this server'));
    await settle(t);
    expect(find.text('Cannot read this server'), findsOneWidget);
    await tap(t, keyed('server-200'));
    expect(find.text('Cannot read this server'), findsNothing);
    expect(keyed('channel-general'), findsOneWidget);
  });

  testWidgets('invalid calendar days stay unset, valid leap days filter only the channels selected', (t) async {
    await show(t);
    await tap(t, keyed('server-100'));
    await tap(t, keyed('span-between'));
    await day(t, 'First day', '2025-02-29');
    expect(find.text('Write the day as 2024-03-31.'), findsOneWidget);
    expect(find.text('2025-03-01'), findsNothing);
    expect(t.widget<SettingRow>(keyed('start')).disabled, isTrue);
    await t.pump(const Duration(seconds: 7));
    await day(t, 'First day', '2024-02-29');
    await day(t, 'Last day', '2024-03-01');
    expect(find.text('2024-02-29'), findsOneWidget);
    expect(t.widget<SettingRow>(keyed('start')).disabled, isFalse);
    await tap(t, find.descendant(of: keyed('channel-news'), matching: find.byType(GlacierSwitch)));
    await tap(t, find.text('Each up to 10 MB'));
    await tap(t, keyed('start'));
    expect(helper.pages.map((p) => p.$1), isNot(contains('news')));
    expect(helper.pages.map((p) => p.$1), contains('general'));
    for (final (_, from, to) in helper.pages) {
      expect(from, DateTime(2024, 2, 29).millisecondsSinceEpoch);
      expect(to, DateTime(2024, 3, 2).millisecondsSinceEpoch);
    }
  });

  testWidgets('duplicate start taps cannot create two circles and cancellation stops remaining channels', (t) async {
    helper.hold = Completer<void>();
    await show(t);
    await tap(t, keyed('server-100'));
    await t.tap(keyed('start'));
    await t.tap(keyed('start'));
    await settle(t);
    expect(helper.asked.where((op) => op == 'layout 100'), hasLength(2));
    expect(helper.pageHeld.isCompleted, isTrue);
    final first = helper.pages.single.$1;
    helper.waitsOut.add({'channel': first, 'seconds': 2.5});
    await settle(t);
    expect(find.textContaining('Discord asked to wait 2.5 s'), findsOneWidget);
    await tap(t, keyed('cancel'));
    helper.hold!.complete();
    await settle(t);
    expect(keyed('cancel'), findsNothing);
    expect(find.byWidgetPredicate((w) => w is PaneSection && w.title == 'Stopped'), findsOneWidget);
    expect(helper.pages.map((p) => p.$1), [first]);
  });

  for (final leave in [true, false]) {
    testWidgets('pending clone storage is not allocated twice and recovers after ${leave ? "navigation" : "failure"}', (t) async {
      await show(t, allocate: true);
      await tap(t, keyed('server-100'));
      final previous = IOOverrides.current;
      final storage = _Storage();
      IOOverrides.global = storage;
      try {
        await t.tap(keyed('start'));
        await t.tap(keyed('start'));
        await t.pump();
        expect(storage.scratch.requests, 1);
        expect(keyed('start'), findsNothing);
        if (leave) {
          await t.pumpWidget(const SizedBox());
          final scratch = dir.createTempSync('scratch-');
          storage.scratch.created.complete(scratch);
          await t.pump();
          for (var i = 0; i < 10 && scratch.existsSync(); i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
            await t.pump();
          }
          expect(scratch.existsSync(), isFalse);
        } else {
          storage.scratch.created.completeError(const FileSystemException('Out of space'));
          await settle(t);
          expect(find.textContaining("Couldn't clone it"), findsOneWidget);
          expect(t.widget<SettingRow>(keyed('start')).disabled, isFalse);
        }
        expect(circles.circle, isNull);
        expect(t.takeException(), isNull);
      } finally {
        IOOverrides.global = previous;
      }
    });
  }

  testWidgets('leaving during setup never recursively removes a nonempty scratch directory', (t) async {
    await show(t, allocate: true);
    await tap(t, keyed('server-100'));
    final previous = IOOverrides.current;
    final storage = _Storage();
    IOOverrides.global = storage;
    try {
      await t.tap(keyed('start'));
      await t.pumpWidget(const SizedBox());
      final directory = _BusyDirectory();
      storage.scratch.created.complete(directory);
      await t.pump();
      expect(directory.deletions, [false]);
      expect(circles.circle, isNull);
      expect(t.takeException(), isNull);
    } finally {
      IOOverrides.global = previous;
    }
  });

  testWidgets('a channel failure is reported without abandoning the other selected spaces', (t) async {
    await helper.waitsOut.close();
    helper = _Server(failChat: 'general');
    await show(t);
    await tap(t, keyed('server-100'));
    await tap(t, keyed('start'));
    expect(find.textContaining('Missing Access'), findsWidgets);
    expect(helper.pages.map((p) => p.$1), contains('news'));
    expect(keyed('report'), findsOneWidget);
  });

  testWidgets('circle creation failure stops before reading any channel history', (t) async {
    circles.refuseMake = true;
    await show(t);
    await tap(t, keyed('server-100'));
    await tap(t, keyed('start'));
    expect(find.textContaining("The circle couldn't be made."), findsWidgets);
    expect(helper.pages, isEmpty);
    expect(keyed('cancel'), findsNothing);
  });
}
