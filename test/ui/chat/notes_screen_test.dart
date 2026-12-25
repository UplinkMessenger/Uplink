// Notes to self as one written note (lib/ui/chat/notes_screen.dart): saving, edits from another device, and the old
// conversation kept to read. Run with --update-goldens, it also draws the pictures in build/shots.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/chat/notes_to_self.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/notes_screen.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:glacier/glacier.dart';
import 'package:uplink_notes/uplink_notes.dart';

import '../../support/list_harness.dart';

class _Port implements NotesPort {
  String kept = '';
  final List<({Map<String, Object?> body, bool keep})> sent = [];
  int clock = 1000;

  @override
  String read() => kept;

  @override
  void write(String json) => kept = json;

  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async {
    sent.add((body: jsonDecode(jsonEncode(body)) as Map<String, Object?>, keep: keep));
    return true;
  }

  @override
  int now() => clock;
}

const _notes = [Person(address: notesAddress)];

/// Notes to self's messages as the phone hands them over, newest first.
Map<String, Object?> _message(int id, String body, int minutes) => {
  'id': id,
  'kind': 'sms',
  'address': notesAddress,
  'body': body,
  'date': DateTime(2026, 12, 1).add(Duration(minutes: minutes)).millisecondsSinceEpoch,
  'outgoing': true,
  'state': 'delivered',
};

EditorView _view(WidgetTester tester) => tester.state<NotePageState>(find.byType(NotePage)).view!;

void main() {
  testWidgets('old history cannot replace a newly selected note in the same pane', (t) async {
    final phone = ListPhone(const [])
      ..held.add('messages')
      ..install();
    phone.messages[7] = [_message(1, 'Old writing', 1)];
    phone.messages[8] = [_message(2, 'Current writing', 2)];
    final first = NotesDoc(_Port()), second = NotesDoc(_Port());
    final sheet = await loadSheet(t);
    final model = ValueNotifier(NotesScreen(thread: 7, people: _notes, doc: first));
    addTearDown(model.dispose);
    await pumpScreen(
      t,
      sheet,
      ValueListenableBuilder(valueListenable: model, builder: (_, value, _) => value),
      AppState(),
    );
    model.value = NotesScreen(thread: 8, people: _notes, doc: second);
    await t.pump();
    phone.release();
    await settle(t);
    expect(first.text, isEmpty);
    expect(second.text, 'Current writing');
    expect(_view(t).state.doc.toString(), 'Current writing');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('notes remain editable without history and backgrounding saves the draft immediately', (t) async {
    final opened = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'messages') throw PlatformException(code: 'unavailable');
        if (call.method == 'openLink') {
          opened.add((call.arguments as Map)['url'] as String);
          throw PlatformException(code: 'no_browser');
        }
        return null;
      },
    );
    final port = _Port();
    final page = NotesScreen(thread: 7, people: _notes, doc: NotesDoc(port));
    expect(page.usagePage, 'notes');
    await pumpScreen(t, await loadSheet(t), page, AppState());
    final editor = t.widget<NotePage>(find.byType(NotePage));
    expect(editor.readOnly, isFalse);
    editor.onChange('Unfinished');
    await t.pump();
    expect(port.sent, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(port.sent, hasLength(1));
    expect(NotesDoc(port).text, 'Unfinished');
    editor.onOpenLink!('https://example.test/notes');
    await settle(t);
    expect(opened, ['https://example.test/notes']);
    expect(find.text("Couldn't open the link"), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    expect(t.takeException(), isNull);
  });

  testWidgets('only an empty note waits in bones, without ever saving the stand-in', (tester) async {
    if (autoUpdateGoldenFiles) await tester.runAsync(_fonts);
    final phone = ListPhone(const [])..held.add('messages')..install();
    phone.messages[7] = [_message(1, 'earlier', 1)];
    final port = _Port();
    final doc = NotesDoc(port);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, NotesScreen(thread: 7, people: _notes, doc: doc), AppState());
    expect(find.byType(Boned), findsOneWidget);
    expect(find.byType(NotePage), findsNothing);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/notes-waiting.png'));
    await tester.pump(NotesDoc.saveAfter + const Duration(seconds: 1));
    expect(doc.text, isEmpty);
    expect(port.sent, isEmpty);
    phone.release();
    await settle(tester);
    expect(find.byType(Boned), findsNothing);
    expect(_view(tester).state.doc.toString(), 'earlier');
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/notes-real.png'));
    expect(port.sent, hasLength(1));

    await tester.pumpWidget(const SizedBox());
    phone.held.add('messages');
    await pumpScreen(tester, sheet, NotesScreen(thread: 7, people: _notes, doc: doc), AppState());
    expect(find.byType(Boned), findsNothing);
    expect(_view(tester).state.doc.toString(), 'earlier');
    phone.release();
    await settle(tester);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Notes to self opens as one note, what was written there folded into it, and is written in', (tester) async {
    final phone = ListPhone(const [])..install();
    phone.messages[7] = [_message(2, 'buy a lamp', 2), _message(1, '# Ideas', 1)];
    final port = _Port();
    final doc = NotesDoc(port);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, NotesScreen(thread: 7, people: _notes, doc: doc), AppState());

    expect(doc.text, '# Ideas\n\nbuy a lamp');
    expect(_view(tester).state.doc.toString(), '# Ideas\n\nbuy a lamp');
    // The fold went to the other devices, kept for those away.
    expect(port.sent.single.keep, isTrue);
    port.sent.clear();

    // Typed: saved once typing stops, as the lines changed.
    final view = _view(tester);
    view.dispatch(TransactionSpec(changes: ChangeSpec(from: view.state.doc.length, insert: '\n- [ ] and a shade'), userEvent: 'input.type'));
    await tester.pump();
    expect(doc.text, '# Ideas\n\nbuy a lamp\n- [ ] and a shade');
    expect(port.sent, isEmpty);
    await tester.pump(NotesDoc.saveAfter + const Duration(milliseconds: 100));
    expect(port.sent.single.body['k'], 'v');
    expect(port.sent.single.body['d'], [
      [3, 0, ['- [ ] and a shade']],
    ]);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('another device\'s edit comes into the open note where it was made, the caret staying where it is', (tester) async {
    ListPhone(const []).install();
    final mine = _Port(), theirs = _Port();
    final doc = NotesDoc(mine), other = NotesDoc(theirs);
    doc.edited('one\ntwo\nthree');
    doc.flush();
    other.heard(mine.sent.single.body);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, NotesScreen(thread: 7, people: _notes, doc: doc), AppState());
    final view = _view(tester);
    // The caret at the end of "two".
    view.dispatch(TransactionSpec(selection: EditorSelection.single(7)));
    await tester.pump();

    theirs.clock = 5000;
    other.edited('zero\none\ntwo\nthree');
    other.flush();
    doc.heard(theirs.sent.last.body);
    await tester.pump();
    expect(view.state.doc.toString(), 'zero\none\ntwo\nthree');
    expect(view.state.selection.main.head, 12);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the conversation the note began as is there to read, and not to write in', (tester) async {
    final phone = ListPhone(const [])..install();
    phone.messages[7] = [_message(1, 'an old thought', 1)];
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, NotesScreen(thread: 7, people: _notes, doc: NotesDoc(_Port())), AppState());
    await tester.tap(find.byKey(const ValueKey('notes-earlier')));
    await settle(tester);
    expect(find.byType(ThreadScreen), findsOneWidget);
    expect(find.text('Earlier notes'), findsWidgets);
    expect(find.text('Written before Notes became one note. Write in Notes now.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  test('Notes to self opens as Notes where the note is kept; anyone else, and Notes on a computer that follows its phone, as their conversation', () {
    addTearDown(() => NotesDoc.readyForTest = null);
    NotesDoc.readyForTest = true;
    expect(conversationPage(thread: 1, people: _notes), isA<NotesScreen>());
    expect(conversationPage(thread: 1, people: const [Person(address: '@sam')]), isA<ThreadScreen>());
    // Not started here (a computer the phone has not handed the account to): the phone's conversation, as before.
    NotesDoc.readyForTest = null;
    expect(NotesDoc.ready, isFalse);
    expect(conversationPage(thread: 1, people: _notes), isA<ThreadScreen>());
  });

  // Notes drawn into build/shots/ with `--update-goldens`: on a phone and on a wide window, light and dark.
  for (final (wide, size) in [(false, const Size(412, 892)), (true, const Size(1100, 760))]) {
    for (final dark in [false, true]) {
      testWidgets('Notes drawn, ${wide ? 'wide' : 'phone'} ${dark ? 'dark' : 'light'}', (tester) async {
        if (!autoUpdateGoldenFiles) return;
        await tester.runAsync(_fonts);
        final phone = ListPhone(const [])..install();
        phone.messages[7] = [_message(1, 'an old thought', 1)];
        final doc = NotesDoc(_Port())..edited(_sample);
        final sheet = await loadSheet(tester);
        final state = AppState()..setTheme(dark ? 'dark' : 'light');
        tester.view.physicalSize = size * 2.0;
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(AppScope(
          state: state,
          child: WidgetsApp(
            color: const Color(0xFF4F5BD5),
            debugShowCheckedModeBanner: false,
            pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
            builder: (context, child) => GlacierTheme(
              sheet: sheet,
              attrs: ghostAttrs(state, wide ? 'desktop' : 'mobile'),
              typography: ghostTypography('noto'),
              child: InkOverrides(child: GlacierToastProvider(child: child!)),
            ),
            home: NotesScreen(thread: 7, people: _notes, doc: doc),
          ),
        ));
        await settle(tester);
        await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/notes-${wide ? 'wide' : 'phone'}-${dark ? 'dark' : 'light'}.png'));
        doc.flush();
        await tester.pump(const Duration(seconds: 3));
      });
    }
  }
}

const _sample = '''# Trip to Lisbon

Flights **booked** for the 14th. Ask *Sam* about the [hotel](https://example.com).

## To pack
- [x] passport
- [ ] charger
- [ ] the good camera

> Pastéis de nata at Manteigaria, not the one by the station.

| Day | Plan |
| --- | --- |
| Fri | Alfama |
| Sat | Sintra |

```dart
final total = nights * 120;
```
''';

Future<void> _fonts() async {
  for (final (name, file) in [('Inter Variable', 'assets/fonts/InterVariable-latin.ttf'), ('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf'), ('Arimo', 'assets/fonts/ArimoVariable.ttf'), ('Ghost Emoji Noto', 'assets/emoji/NotoColor.ttf')]) {
    await (FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)))).load();
  }
}
