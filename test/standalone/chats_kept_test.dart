import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';
import 'package:ghost_messaging/web/browser.dart' show MemoryBrowserStore;
import 'package:ghost_messaging/web/store.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../support/chat_words.dart';
import '../support/version_before.dart';

/// How a device of its own keeps its conversations (lib/standalone/standalone.dart): the core has them, and beside the
/// record they stand now and then as the version before had them, which someone may go back to, and return from.

/// Where a device keeps things, as the version before looks at it.
abstract class _Place {
  StandaloneStore get store;
  Future<String?> record();
  Future<String?> history();
  Future<void> leave(String record, {String? history});
}

class _Folder implements _Place {
  _Folder(this.dir);
  final Directory dir;

  File file(String name) => File('${dir.path}/$name');
  List<String> names() => [for (final f in dir.listSync()) f.uri.pathSegments.last];

  @override
  StandaloneStore get store => StandaloneFiles(dir, keychain: false);
  @override
  Future<String?> record() async => file('standalone.json').readAsString();
  @override
  Future<String?> history() async => file('standalone.json.history').readAsString();
  @override
  Future<void> leave(String record, {String? history}) async {
    file('standalone.json').writeAsStringSync(record);
    final beside = file('standalone.json.history');
    if (beside.existsSync()) beside.deleteSync();
    if (history != null) beside.writeAsStringSync(history);
  }
}

/// A browser that has room for the record, and none for a block.
class _Filled extends MemoryBrowserStore {
  bool full = false;

  @override
  Future<void> writeBytes(String name, Uint8List value) async {
    if (full && name != WebStandaloneStore.stateName) throw StateError('the browser\'s store: full');
    await super.writeBytes(name, value);
  }
}

class _Browser implements _Place {
  final kept = _Filled();

  @override
  StandaloneStore get store => WebStandaloneStore(kept);
  @override
  Future<String?> record() => kept.readSealed(WebStandaloneStore.stateName);
  @override
  Future<String?> history() => kept.readSealed(WebStandaloneStore.historyName);
  @override
  Future<void> leave(String record, {String? history}) async {
    await kept.writeSealed(WebStandaloneStore.identityName, '1' * 64);
    await kept.writeSealed(WebStandaloneStore.stateName, record);
    history == null ? await kept.delete(WebStandaloneStore.historyName) : await kept.writeSealed(WebStandaloneStore.historyName, history);
  }
}

void main() {
  late _Folder folder;
  late _Browser browser;
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('chats-kept-');
    addTearDown(() => dir.deleteSync(recursive: true));
    (folder, browser) = (_Folder(dir), _Browser());
  });

  Future<StandaloneCalls> start(_Place place) async {
    final calls = StandaloneCalls.on(place.store);
    addTearDown(calls.chats.close);
    await calls.load();
    await calls.flushed();
    return calls;
  }

  /// A record that says its conversations are beside it.
  const apart = '{"prefs":{"theme":"dark"},"buddies":"[]","history":1}';

  Future<VersionBefore> goBack(_Place place) async => VersionBefore.open((await place.record())!, await place.history());

  for (final (where, find) in <(String, _Place Function())>[('a folder', () => folder), ('a browser', () => browser)]) {
    test('$where: the first start takes in what the version before kept, and leaves it where that looks', () async {
      final place = find();
      final before = VersionBefore(prefs: {'theme': 'dark', 'chat_marks': '{"pinned:@bee":50}'})
        ..say('@bee', 'hello', 1000, mid: 'a')
        ..say('@bee', 'hi', 2000, out: true)
        ..say('@cee', 'shall we say eight?', 3000)
        ..thread('@bee')['p'] = true
        ..thread('@cee')['d'] = 'half a thought';
      // A start before this one was stopped as it wrote the second file. The record is what counts.
      await place.leave(before.record, history: '{"core":1,"thr');
      final calls = await start(place), chats = calls.chats;
      expect(await wordsWith(chats, '@bee'), ['hello', 'hi']);
      expect(await wordsWith(chats, '@cee'), ['shall we say eight?']);
      expect((chats.withAddress('@bee')!.pinned, chats.withAddress('@cee')!.draft), (true, 'half a thought'));
      expect(chats.marks, {'pinned:@bee': 50});

      expect(jsonDecode((await place.record())!), {'prefs': before.prefs, 'buddies': '[]', 'history': 1, 'core': 1});
      final old = await goBack(place);
      expect([old.next, old.words('@bee'), old.words('@cee')], [1000004, ['hello', 'hi'], ['shall we say eight?']]);
      expect((old.thread('@bee')['p'], old.thread('@cee')['d']), (true, 'half a thought'));
    });

    test('$where: the version before goes on with them, and what it leaves is taken in, nothing twice and nothing lost', () async {
      final place = find(), calls = await start(place), chats = calls.chats;
      await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
      await chats.textIn('@bee', 'hello', 1000, mid: 'a');
      await chats.textOut('@bee', 'hi', at: 2000, mid: 'b', state: ChatState.sent);
      await chats.keepOldForm(after: Duration.zero);
      // The version before will not find this one.
      await chats.textIn('@bee', 'one more', 3000, mid: 'c');
      await calls.flushed();
      await chats.close();

      final old = await goBack(place);
      expect(old.words('@bee'), ['hello', 'hi']);
      old
        ..say('@bee', 'written there', 4000, out: true, mid: 'd')
        ..say('@cee', 'someone new', 5000, mid: 'e')
        ..thread('@bee')['mu'] = true;
      await place.leave(old.record);

      for (var starts = 0; starts < 2; starts++) {
        final again = await start(place);
        expect(await wordsWith(again.chats, '@bee'), ['hello', 'hi', 'one more', 'written there']);
        expect(await wordsWith(again.chats, '@cee'), ['someone new']);
        expect(again.chats.withAddress('@bee')!.muted, isTrue);
        expect((await goBack(place)).words('@bee'), ['hello', 'hi', 'one more', 'written there']);
        await again.chats.close();
      }
    });

    test('$where: conversations another version kept beside the record are taken in', () async {
      final place = find(), before = VersionBefore()..say('@bee', 'hello', 1000);
      await place.leave(apart, history: before.record);
      expect(await wordsWith((await start(place)).chats, '@bee'), ['hello']);
    });
  }

  test('those that make no sense are put aside in a folder, and a browser\'s store is lost', () async {
    await folder.leave(apart, history: 'broken');
    final calls = await start(folder);
    expect(calls.chats.all, isEmpty);
    expect(await calls.invokeMethod<Map>('prefs'), {'theme': 'dark'});
    expect(folder.file(folder.names().singleWhere((name) => name.startsWith('standalone.json.history.unreadable-'))).readAsStringSync(), 'broken');

    await browser.leave(apart, history: 'broken');
    await expectLater(start(browser), throwsA(isA<StoreLost>()));
  });

  test('the conversations stay in the record where the version before could not find them anywhere else', () async {
    final before = VersionBefore(prefs: {'theme': 'dark'})..say('@bee', 'hello', 1000, mid: 'a');
    Future<void> isAsItWas(_Place place) async {
      expect(await place.record(), before.record);
      expect(VersionBefore.open((await place.record())!, null).words('@bee'), ['hello']);
    }

    await folder.leave(before.record);
    // In the way of the file, and of a second name for the record.
    final inTheWay = Directory('${folder.dir.path}/standalone.json.history.new')..createSync();
    await expectLater(start(folder), throwsA(isA<core.CoreRefusal>()));
    await isAsItWas(folder);
    inTheWay.deleteSync();

    await browser.leave(before.record);
    browser.kept.full = true;
    final calls = StandaloneCalls.on(browser.store);
    addTearDown(calls.chats.close);
    await calls.load();
    await expectLater(calls.flushed(), throwsStateError);
    await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'light'});
    await expectLater(calls.flushed(), throwsStateError);
    await isAsItWas(browser);
    browser.kept.full = false;
    await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
    await calls.flushed();

    for (final place in [folder, browser]) {
      final again = await start(place);
      expect(await wordsWith(again.chats, '@bee'), ['hello']);
      expect(jsonDecode((await place.record())!), {'prefs': {'theme': 'dark'}, 'buddies': '[]', 'history': 1, 'core': 1});
      expect((await goBack(place)).words('@bee'), ['hello']);
    }
  });

  test('in a browser a message is sealed, and one that could not be written is written with whatever is next', () async {
    final calls = await start(browser);
    browser.kept.failWrites = true;
    await calls.chats.textIn('@bee', 'hello', 1000);
    await expectLater(calls.flushed(), throwsStateError);
    browser.kept.failWrites = false;
    await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
    await calls.flushed();
    expect(browser.kept.plain, isEmpty);
    expect(browser.kept.sealed.values, everyElement(isNot(contains('hello'))));
    expect(await wordsWith((await start(browser)).chats, '@bee'), ['hello']);
  });

  test('eighty messages heard at once are all kept', () async {
    final calls = await start(folder), words = [for (var i = 0; i < 80; i++) 'incoming $i'];
    await Future.wait([for (final (i, body) in words.indexed) calls.chats.textIn('@bee', body, 1000 + i)]);
    await calls.chats.close();
    expect(await wordsWith((await start(folder)).chats, '@bee'), words);
  });

  test('a damaged database is put aside, and the conversations come from where the version before finds them', () async {
    final calls = await start(folder);
    await calls.chats.textIn('@bee', 'hello', 1000);
    await calls.chats.keepOldForm(after: Duration.zero);
    await calls.chats.close();
    folder.file('secret-chats.key').writeAsStringSync('not one' * 999);

    expect(await wordsWith((await start(folder)).chats, '@bee'), ['hello']);
    final aside = folder.names().singleWhere((name) => name.startsWith('secret-chats.key.unreadable-'));
    expect(folder.file(aside).readAsStringSync(), 'not one' * 999);
  });

  test('damage anywhere in the database, found as the app goes on, costs no conversation', () async {
    final calls = await start(folder), chats = calls.chats;
    await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
    await calls.flushed();
    for (var i = 0; i < 300; i++) {
      await chats.textIn('@bee', 'message $i of many', 1000 + i, mid: '$i');
    }
    await chats.keepOldForm(after: Duration.zero);
    await chats.close();
    final file = folder.file('secret-chats.key'), bytes = file.readAsBytesSync();
    for (var page = 1; page < bytes.length ~/ 4096; page++) {
      file.writeAsBytesSync([...bytes]..fillRange(page * 4096, page * 4096 + 4096, 0xa5));
      final again = (await start(folder)).chats;
      // What fails over it has the conversations opened anew.
      await again.messages(again.withAddress('@bee')!.id, 0).catchError((_) => <Map<String, Object?>>[]);
      expect(await wordsWith(again, '@bee'), hasLength(300), reason: 'page $page');
      expect((await goBack(folder)).words('@bee'), hasLength(300));
      await again.close();
    }
  });

  test('an older version that is signed out of with everything deleted leaves nothing for whoever is next', () async {
    final calls = await start(folder);
    await calls.chats.textIn('@bee', 'hello', 1000);
    await calls.flushed();
    await calls.chats.close();
    // As it tells what is its own (0.16.6).
    final its = RegExp(r'^(standalone\.json(\.history(\.new)?|\.new|\.unreadable-[0-9]+)?|identity\.key(\.new)?|secret-names\.json|secret-[a-z0-9_]+\.key(\.new)?)(\.[0-9]+\.[0-9]+\.[0-9a-f]{16}\.tmp)?$');
    folder.names().where(its.hasMatch).forEach((name) => folder.file(name).deleteSync());
    expect((await start(folder)).chats.all, isEmpty);
  });

  test('a message on its way as another tab takes over is kept', () async {
    core.debugCoreInline = false;
    addTearDown(() => core.debugCoreInline = true);
    final calls = await start(browser);
    final coming = calls.chats.textIn('@bee', 'just now', 1000);
    await calls.flushed();
    calls.close();
    await coming;
    await calls.chats.close();
    expect(await wordsWith((await start(browser)).chats, '@bee'), ['just now']);
  });

  test('everything deleted leaves no file, and the app goes on with no conversations', () async {
    final calls = await start(folder);
    await calls.chats.textIn('@bee', 'hello', 1000);
    await calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
    await calls.flushed();
    // Put aside once, or cut short.
    for (final name in ['secret-chats.key.unreadable-1', 'secret-chats.key.unreadable-1-wal', 'standalone.json.history.new', 'standalone.json.history.unreadable-1']) {
      folder.file(name).createSync();
    }
    expect(folder.names(), containsAll(['secret-chats.key', 'secret-chats.key-wal', 'standalone.json', 'standalone.json.history']));

    await calls.wipe();
    expect(folder.names(), isEmpty);
    expect(calls.chats.all, isEmpty);
    await calls.chats.textIn('@bee', 'after', 2000);
    await calls.flushed();
    expect(await wordsWith(calls.chats, '@bee'), ['after']);
    expect(folder.names(), isEmpty);
  });
}
