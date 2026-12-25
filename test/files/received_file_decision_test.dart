// Opening a received file that could run a program (lib/files/received_file.dart). It is marked as coming from the
// internet and the person is warned; it is saved only if they then ask.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/received_file.dart';
import 'package:ghost_messaging/ui/chat/received_file_ui.dart';

import '../support/chat_saves.dart';
import '../support/list_harness.dart';

void main() {
  testWidgets('A program attachment is marked before showing a warning and saved only on explicit request', (t) async {
    final saves = ChatSaves()..install();
    final marks = <String>[];
    markedForTest = marks.add;
    addTearDown(() => markedForTest = null);
    final source = File('${saves.root.path}/cached.data')..writeAsStringSync('sample text, no executable data');
    await pumpScreen(t, await loadSheet(t), const Center(child: Text('Attachment')), AppState());
    unawaited(openReceivedFile(t.element(find.text('Attachment')), source.path, 'setup.exe'));
    await settle(t);
    final warning = find.textContaining('A .exe file can run a program');
    await waitForSave(t, warning);
    await settle(t);
    expect(marks, [source.path]);
    expect(saves.files, isEmpty);
    await t.tap(find.text(FilePlatform.canShare ? 'Save' : 'Download'));
    await settle(t);
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.path, endsWith('setup.exe'));
    expect(saves.files.single.readAsStringSync(), source.readAsStringSync());
    expect(warning, findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
