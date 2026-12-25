// Opening a text file from a chat (lib/ui/chat/chat_text_file.dart) when something goes wrong: a copy gone from disk, a
// failed download, a chat closed meanwhile. test/ui/chat/chat_text_file_test.dart covers what a preview shows.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_sink.dart' show HeldFiles;
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/chat_text_file.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage, GhostSpinner, IconTap;

import '../../support/list_harness.dart';

String _held(String text) {
  final sink = HeldFiles.sink()..add(utf8.encode(text));
  final url = sink.finish('text/plain');
  addTearDown(() => HeldFiles.release(url));
  return url;
}

Finder _action(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label);

Future<void> _show(WidgetTester t, Widget child) async {
  await pumpScreen(t, await loadSheet(t), Center(child: child), AppState(), size: const Size(480, 850));
}

Future<void> _dismissToast(WidgetTester t) async {
  await t.pump(const Duration(seconds: 7));
  await settle(t);
}

void main() {
  test('preview types recognise delimited data and MIME aliases without taking over contact actions', () {
    expect(ChatTextKind.of('ledger.TSV'), ChatTextKind.code);
    expect(ChatTextKind.of('ledger.csv', 'text/plain'), ChatTextKind.code);
    expect(ChatTextKind.of('export', ' Application/JSON ; charset=utf-8'), ChatTextKind.code);
    expect(ChatTextKind.of('index', 'text/x-markdown'), ChatTextKind.markdown);
    expect(ChatTextKind.of('events.ics'), isNull);
    expect(ChatTextKind.of('contacts', 'text/directory'), isNull);
  });

  test('a paragraph break wins over a later newline and the next disk read resumes at the exact byte', () async {
    final dir = await Directory.systemTemp.createTemp('chat-text-actions-');
    addTearDown(() => dir.delete(recursive: true));
    const first = 'Sixteen letters!\n\n';
    const rest = 'line\nAnd the rest 🌊';
    final file = await File('${dir.path}/note.txt').writeAsString(first + rest);
    final part = await readChatText(file.path, start: 0, limit: 24);
    expect(part.text, first);
    expect(part.next, utf8.encode(first).length);
    expect(await readChatText(file.path, start: part.next!, limit: 32), (text: rest, next: null));
    await expectLater(readChatText(_held('🌊'), start: 0, limit: 2, held: true), throwsFormatException);
  });

  testWidgets('same attachment picks up a new local copy after a failed preview and forgets an evicted copy', (t) async {
    final path = ValueNotifier<String?>(null);
    addTearDown(path.dispose);
    var reads = 0;
    await _show(
      t,
      ValueListenableBuilder<String?>(
        valueListenable: path,
        builder: (_, local, _) => ChatTextFile(
          key: const ValueKey('inbox-file'),
          name: 'changes.txt',
          kind: ChatTextKind.text,
          size: 20,
          held: true,
          local: local,
          resolve: () async {
            reads++;
            return null;
          },
        ),
      ),
    );
    expect(reads, 1);
    path.value = _held('First local copy');
    await settle(t);
    expect(find.text('First local copy'), findsOneWidget);
    path.value = _held('Second local copy');
    await settle(t);
    expect(find.text('First local copy'), findsNothing);
    expect(find.text('Second local copy'), findsOneWidget);
    expect(reads, 1);
    path.value = null;
    await settle(t);
    expect(find.text('Second local copy'), findsNothing);
    expect(reads, 2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('metadata enables a bounded preview once and an in-progress open uses the newly cached file', (t) async {
    final details = ValueNotifier<(int, String?)>((0, null));
    addTearDown(details.dispose);
    final pending = Completer<String?>();
    var reads = 0;
    await _show(
      t,
      ValueListenableBuilder<(int, String?)>(
        valueListenable: details,
        builder: (_, data, _) => ChatTextFile(
          name: 'meeting.txt',
          kind: ChatTextKind.text,
          held: true,
          size: data.$1,
          local: data.$2,
          resolve: () {
            reads++;
            return pending.future;
          },
        ),
      ),
    );
    expect(reads, 0);
    details.value = (256 * 1024 + 1, null);
    await settle(t);
    expect(reads, 0);
    details.value = (256 * 1024, null);
    await settle(t);
    expect(reads, 1);
    await t.tap(find.text('meeting.txt'));
    await t.pump();
    expect(find.byType(GhostSpinner), findsOneWidget);
    await t.tap(find.text('meeting.txt'));
    await t.pump();
    details.value = (256 * 1024, _held('Cached copy'));
    await settle(t);
    expect(find.text('Cached copy'), findsOneWidget);
    pending.complete(_held('Late result'));
    await settle(t);
    expect(reads, 1);
    expect(find.byType(GhostPage), findsOneWidget);
    expect(find.text('Late result'), findsNothing);
    expect(find.text('Cached copy'), findsOneWidget);
    Navigator.of(t.element(find.byType(GhostPage))).pop();
    await settle(t);
    expect(find.byType(GhostPage), findsNothing);
    expect(find.byType(GhostSpinner), findsNothing);
    expect(find.text('Cached copy'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('loading placeholders never resolve files and a late local result cannot reopen a closed conversation', (t) async {
    final pending = Completer<String?>();
    var reads = 0;
    ChatTextFile tile(String name) => ChatTextFile(
      name: name,
      kind: ChatTextKind.text,
      onDevice: true,
      held: true,
      resolve: () {
        reads++;
        return pending.future;
      },
    );
    await _show(
      t,
      Column(
        children: [
          Boned(child: tile('loading.txt')),
          tile('local.txt'),
        ],
      ),
    );
    expect(reads, 1);
    await t.tap(find.text('local.txt'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    pending.complete(_held('No longer visible'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.byType(GhostPage), findsNothing);
    expect(reads, 1);
  });

  testWidgets('a resolver error clears the busy state so the next tap can open a plain text page', (t) async {
    var reads = 0;
    final available = _held('Available again');
    await _show(
      t,
      ChatTextFile(
        name: 'plan.txt',
        kind: ChatTextKind.text,
        held: true,
        resolve: () async {
          if (++reads == 1) throw const FileSystemException('offline');
          return reads == 2 ? null : available;
        },
      ),
    );
    await t.tap(find.text('plan.txt'));
    await settle(t);
    expect(find.text('Could not read this file'), findsOneWidget);
    expect(find.byType(GhostSpinner), findsNothing);
    await _dismissToast(t);
    await t.tap(find.text('plan.txt'));
    await settle(t);
    expect(find.text('File unavailable'), findsOneWidget);
    await _dismissToast(t);
    await t.tap(find.text('plan.txt'));
    await settle(t);
    expect(reads, 3);
    expect(t.widget<Text>(find.text('Available again')).maxLines, isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a file lost after the preview shows an inline reader error without leaving a spinner', (t) async {
    final path = _held('Cached preview');
    await _show(t, ChatTextFile(name: 'lost.txt', kind: ChatTextKind.text, held: true, local: path, resolve: () async => null));
    expect(find.text('Cached preview'), findsOneWidget);
    HeldFiles.release(path);
    await t.tap(find.text('Cached preview'));
    await settle(t);
    expect(find.byType(GhostPage), findsOneWidget);
    expect(find.text('Could not read this file'), findsOneWidget);
    expect(find.byType(GhostSpinner), findsNothing);
    expect(find.text('Cached preview'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a long source file scrolls horizontally and reads the next page only as the end comes into view', (t) async {
    final first = '${'x' * 127}\n' * 512;
    expect(first.length, 64 * 1024);
    const last = '<p>Shown as source</p>';
    await _show(t, ChatTextFile(name: 'report.html', kind: ChatTextKind.code, held: true, local: _held(first + last), resolve: () async => null));
    await t.tap(find.text('report.html'));
    await settle(t);
    final source = find.text(first);
    expect(source, findsOneWidget);
    expect(find.text(last), findsNothing);
    final horizontal = Scrollable.of(t.element(source));
    expect(horizontal.position.maxScrollExtent, greaterThan(0));
    expect(horizontal.position.axis, Axis.horizontal);
    final vertical = Scrollable.of(t.element(source), axis: Axis.vertical);
    vertical.position.jumpTo(vertical.position.maxScrollExtent);
    await settle(t);
    expect(find.text(last), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('download and share use the clean filename, recover from platform errors and leave the reader open', (t) async {
    final previous = NativeClient.overrideForTest;
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = previous);
    const channel = MethodChannel('ghost_messaging/sms');
    final calls = <MethodCall>[];
    var reject = true;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'saveFile' && call.method != 'shareFile') return null;
      calls.add(call);
      if (reject) throw PlatformException(code: 'unavailable');
      return call.method == 'saveFile' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const name = 'team_notes.txt';
    final path = _held('Ready for review');
    await _show(t, ChatTextFile(name: 'team/notes.txt', kind: ChatTextKind.text, held: true, local: path, resolve: () async => null));
    expect(find.text(name), findsOneWidget);
    await t.tap(_action('Download'));
    await settle(t);
    expect(find.text("Couldn't save the file"), findsOneWidget);
    await _dismissToast(t);
    await t.tap(find.text(name));
    await settle(t);
    await t.tap(_action('Share'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text("Couldn't share the file"), findsOneWidget);
    await _dismissToast(t);
    reject = false;
    await t.tap(_action('Share'));
    await settle(t);
    await t.tap(_action('Download'));
    await settle(t);
    expect(calls.map((call) => call.method), ['saveFile', 'shareFile', 'shareFile', 'saveFile']);
    for (final call in calls) {
      expect(call.arguments, {'path': path, 'name': name, 'mime': 'text/plain'});
    }
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Ready for review'), findsOneWidget);
    await _dismissToast(t);
    await t.pumpWidget(const SizedBox());
  });
}
