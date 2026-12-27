import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';

import '../support/chat_words.dart';
import '../support/version_before.dart';

class _Phone implements SmsCalls {
  _Phone(this.ui);
  final Map<String, String> ui;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    switch (method) {
      case 'buddiesKept':
        return '[]' as T;
      case 'prefs':
        return ui as T;
      case 'setPref':
        final change = arguments as Map;
        ui[change['key'] as String] = change['value'] as String;
    }
    return null;
  }
}

// The same files must make the trip by all three routes.
Set<String> _excludedFiles() {
  const main = 'android/app/src/main';
  final manifest = File('$main/AndroidManifest.xml').readAsStringSync();
  expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
  expect(
    manifest,
    contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
  );
  const database = {
    'username_chats.db',
    'username_chats.db-wal',
    'username_chats.db-shm',
  };
  final exclusions = <String>{};
  for (final (file, section) in [
    ('backup_rules', 'full-backup-content'),
    ('data_extraction_rules', 'cloud-backup'),
    ('data_extraction_rules', 'device-transfer'),
  ]) {
    final xml = File('$main/res/xml/$file.xml').readAsStringSync();
    final rules = xml.split('<$section>').last.split('</$section>').first;
    expect(xml, contains('<$section>'));
    expect(
      rules,
      isNot(contains('<include')),
      reason: 'an allow list would change what is backed up',
    );
    expect(rules, isNot(contains('path="ui.xml"')));
    final excluded = {
      for (final entry in RegExp(
        r'<exclude\s+domain="file"\s+path="([^"]+)"',
      ).allMatches(rules))
        entry[1]!,
    };
    expect(excluded, containsAll(database), reason: section);
    expect(excluded, isNot(contains('username_chats.json')), reason: section);
    exclusions.addAll(excluded);
  }
  return exclusions;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Android transfers the last put-away without SQLite and imports a small backup once on the first wake',
    () async {
      final before = Sms.calls,
          app = UsernameChats.app,
          noScreen = Sms.noScreen;
      final root = Directory.systemTemp.createTempSync(
        'uplink-android-transfer-',
      );
      addTearDown(() {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        Sms.calls = before;
        Sms.noScreen = noScreen;
        UsernameChats.app = app;
        root.deleteSync(recursive: true);
      });
      Future<void> close(OverlayCalls calls) async {
        await calls.chats.close();
        await calls.chats.seat.end();
      }

      final phone = _Phone({});
      final old = File('${root.path}/old/username_chats.json');
      final calls = OverlayCalls(phone, old);
      addTearDown(() => close(calls));
      expect(await calls.load(), isTrue);
      final at = DateTime.now().millisecondsSinceEpoch - 5000;
      final first = await calls.chats.textIn('@bee', 'one', at, mid: 'm1');
      expect(first.thread, greaterThanOrEqualTo(OverlayCalls.base));
      await calls.chats.readUpTo('@bee', first.at);
      await calls.chats.keepOldForm(after: const Duration(hours: 1));
      expect(old.existsSync(), isTrue);

      // A second put-away in the same hour. Closing the database first could
      // hide the loss we are checking for.
      await calls.chats.textIn('@bee', 'two', at + 1000, mid: 'm2');
      await calls.chats.flag('pinned', first.thread, true);
      await calls.chats.setDraft(first.thread, 'half');
      await calls.chats.keepOldForm(after: const Duration(hours: 1));
      await calls.chats.seat.running.settled;
      expect(phone.ui['chat_marks'], contains('pinned:@bee'));

      expect(File('${old.parent.path}/username_chats.db').existsSync(), isTrue);
      final excluded = _excludedFiles();
      final next = File('${root.path}/new/username_chats.json');
      next.parent.createSync();
      for (final source in old.parent.listSync().whereType<File>()) {
        final name = source.uri.pathSegments.last;
        if (!excluded.contains(name)) {
          source.copySync('${next.parent.path}/$name');
        }
      }
      expect(next.existsSync(), isTrue);
      final db = File('${next.parent.path}/username_chats.db');
      expect(db.existsSync(), isFalse);
      final receiver = _Phone(Map.of(phone.ui));
      Sms.calls = receiver;
      Sms.noScreen = true;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      final setup = overlaySetup(file: next);
      try {
        await setup.timeout(const Duration(seconds: 5));
        expect(binding.lifecycleState, AppLifecycleState.detached);
        expect(db.existsSync(), isTrue);
      } finally {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await setup;
      }

      Future<void> checkAndClose() async {
        final opened = Sms.calls as OverlayCalls;
        try {
          expect(opened.chats.isOpen, isTrue);
          expect(await wordsWith(opened.chats, '@bee'), ['one', 'two']);
          final thread = opened.chats.withAddress('@bee')!;
          expect(
            (
              thread.id,
              thread.readAt,
              thread.unread,
              thread.pinned,
              thread.draft,
            ),
            (first.thread, first.at, true, true, 'half'),
          );
          expect(await opened.leftOver(), isFalse);
        } finally {
          await close(opened);
        }
      }

      await checkAndClose();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      Sms.calls = receiver;
      // The database is present now. This start must complete without a screen.
      await overlaySetup(file: next).timeout(const Duration(seconds: 5));
      await checkAndClose();
    },
  );
}
