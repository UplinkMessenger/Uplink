import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/chat/kept_lists.dart';
import 'package:ghost_messaging/me/me.dart' show MeError;

/// GMFB-176: a computer
/// keeps its linked chats on the account as a phone keeps its lists (lib/chat/kept_lists.dart), and only those. What it
/// writes back keeps everything else the account had: the phone's lists of the networks and its hidden texts, which a
/// computer doesn't hold, are never written over with nothing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sep = '\u001f', parts = '\u001e';
  String entry(int at, String what, String value) => '$at$parts$what$parts$value';

  // What the phone kept on the account: Kevin's Telegram and Discord chats linked, a chat archived, a hidden text.
  final phoneLinks = [entry(10, 'm:telegram:t-kev', 'p1'), entry(11, 'm:discord:d-kev', 'p1')].join(sep);
  Map<String, Object?> account() => {
        'v': 1,
        'inbox': {ChatLinks.key: phoneLinks, 'inbox_telegram_archived': 't-old'},
        'threads': {'42': 1700000000},
        'msgs': ['sms7'],
      };

  test('recovery respects removals, keeps unknown fields and is idempotent', () async {
    const key = 'inbox_telegram_pinned';
    var home = <String, Object?>{'v': 1, 'inbox': {key: 'home'}, 'removed': {key: 'gone'}, 'future': 5};
    final edge = {'v': 1, 'inbox': {key: 'edge${sep}gone', 'inbox_telegram_password': 'skip'}, 'removed': {key: 'home'}};
    var writes = 0;
    final kept = KeptLists.forTest(read: () async => home, write: (next) async { home = next; writes++; })..app = AppState();
    await kept.recover(edge);
    await kept.recover(edge);
    expect(writes, 1);
    expect(home['future'], 5);
    expect(home['inbox'], {key: 'home${sep}edge'});
    expect(home['removed'], {key: 'gone'});
  });

  test('a computer reads back the account\'s links and leaves its other lists alone', () async {
    final app = AppState();
    final kept = KeptLists.forTest(read: () async => account(), write: (_) async {})
      ..shares = ((key) => key == ChatLinks.key)
      ..app = app;
    ChatLinks.reset(app);
    expect(await kept.pull(), isTrue);
    expect(ChatLinks.instance.personOf('telegram:t-kev'), 'p1');
    expect(ChatLinks.instance.personOf('discord:d-kev'), 'p1');
    expect(app.choice('inbox_telegram_archived', ''), isEmpty, reason: 'the computer\'s own lists stay its own');
  });

  test('another account\'s lists stay on the device, and are neither given to the next one nor taken from it', () async {
    final app = AppState()..keep('acct_address', 'maya');
    Map<String, Object?> home = {'v': 1, 'inbox': {'inbox_telegram_pinned': 'hers${sep}both'}};
    final kept = KeptLists.forTest(read: () async => home, write: (what) async => home = what)..app = app;
    Set<String> here() => app.choice('inbox_telegram_pinned', '').split(sep).toSet();
    Set<String> there() => ((home['inbox'] as Map)['inbox_telegram_pinned'] as String).split(sep).toSet();
    // In it once before, with `gone` on the list since; then somebody else was, who pinned two and unpinned hers.
    app.keep('kept_base_maya', '{"inbox_telegram_pinned":"hers"}');
    app.set('inbox_telegram_pinned', 'theirs${sep}both');
    kept.holdBack('maya');
    await kept.pull();
    expect(here(), {'hers', 'both', 'theirs'});
    await kept.push();
    expect(there(), {'hers', 'both'});
    // Hers from now on: one she pins, and one of theirs she takes off and puts back.
    app.set('inbox_telegram_pinned', ['hers', 'both', 'theirs', 'new'].join(sep));
    await kept.push();
    expect(there(), {'hers', 'both', 'new'});
    app.set('inbox_telegram_pinned', ['hers', 'both', 'new'].join(sep));
    await kept.push();
    app.set('inbox_telegram_pinned', ['hers', 'both', 'new', 'theirs'].join(sep));
    await kept.push();
    expect(there(), {'hers', 'both', 'new', 'theirs'});
    // And one the account has too, taken off on another device, goes here.
    home = {...home, 'inbox': {'inbox_telegram_pinned': 'hers'}, 'removed': {'inbox_telegram_pinned': 'both${sep}new${sep}theirs'}};
    await kept.pull();
    expect(here(), {'hers'});
  });

  test('a link made on a computer is kept on the account with everything the account had', () async {
    final app = AppState();
    Map<String, Object?>? written;
    final kept = KeptLists.forTest(read: () async => account(), write: (what) async => written = what)
      ..shares = ((key) => key == ChatLinks.key)
      ..app = app;
    // Something of the computer's own that it doesn't share.
    app.set('inbox_telegram_pinned', 't-mine');
    ChatLinks.reset(app);
    await kept.pull();
    final person = ChatLinks.instance.link('telegram:t-kev', 'text:kevin');
    await kept.push();

    final inbox = (written!['inbox'] as Map).cast<String, Object?>();
    final links = '${inbox[ChatLinks.key]}';
    expect(links, contains('m:text:kevin$parts$person'), reason: 'the computer\'s link');
    expect(links, contains('m:discord:d-kev'), reason: 'the phone\'s links still there');
    expect(inbox['inbox_telegram_archived'], 't-old', reason: 'the phone\'s list, kept as it was');
    expect(inbox.containsKey('inbox_telegram_pinned'), isFalse, reason: 'the computer\'s own list is not shared');
    expect(written!['threads'], {'42': 1700000000}, reason: 'the phone\'s hidden conversations, not wiped');
    expect(written!['msgs'], ['sms7']);

    // A phone reading that back joins the computer's link in.
    final phone = AppState()..set(ChatLinks.key, phoneLinks);
    final phoneKept = KeptLists.forTest(read: () async => written, write: (_) async {})..app = phone;
    ChatLinks.reset(phone);
    await phoneKept.pull();
    expect(ChatLinks.instance.personOf('text:kevin'), person);
    expect(ChatLinks.instance.membersOf(person), containsAll(['telegram:t-kev', 'discord:d-kev', 'text:kevin']));
  });

  test('a phone shares every list, as before', () async {
    final app = AppState();
    final kept = KeptLists.forTest(read: () async => account(), write: (_) async {})..app = app;
    await kept.pull();
    expect(app.choice('inbox_telegram_archived', ''), 't-old');
    expect(app.choice(ChatLinks.key, ''), phoneLinks);
  });

  test('links and reply choice converge across installs without sharing their lists key', () async {
    final phone = AppState()..set('kept_key', 'phone');
    final desktop = AppState()..set('kept_key', 'desktop');
    var doc = <String, Object?>{'v': 1, 'entries': {'existing': 1}, 'future': true};
    var writes = 0;
    Future<void> sync(AppState state) => KeptLists.exchangeLinks(state, () => true, () async => doc, (next) async {
      doc = next;
      writes++;
    });
    ChatLinks.reset(phone);
    final person = ChatLinks.instance.link('telegram:t', 'discord:d');
    ChatLinks.instance.choose(person, 'telegram:t');
    await sync(phone);
    ChatLinks.reset(desktop);
    var notifications = 0;
    ChatLinks.instance.addListener(() => notifications++);
    await sync(desktop);
    expect(notifications, 1);
    expect(ChatLinks.instance.membersOf(person), containsAll(['telegram:t', 'discord:d']));
    expect(ChatLinks.instance.chosen(person)?.address, 'telegram:t');
    ChatLinks.instance.link('telegram:t', 'text:kevin');
    await sync(desktop);
    ChatLinks.reset(phone);
    await sync(phone);
    expect(ChatLinks.instance.personOf('text:kevin'), person);
    ChatLinks.instance.unlink('discord:d');
    await sync(phone);
    ChatLinks.reset(desktop);
    await sync(desktop);
    expect(ChatLinks.instance.personOf('discord:d'), isNull);
    expect(ChatLinks.instance.membersOf(person), containsAll(['telegram:t', 'text:kevin']));
    expect(doc['entries'], {'existing': 1});
    expect(doc['future'], true);
    expect(writes, 3);
  });

  test('a conflict re-reads unrelated changes and newer tombstones before writing', () async {
    final state = AppState()..set(ChatLinks.key, phoneLinks);
    var doc = <String, Object?>{'v': 1};
    var writes = 0;
    await KeptLists.exchangeLinks(state, () => true, () async => doc, (next) async {
      if (++writes == 1) {
        doc = {'v': 1, 'chatLinks': entry(22, 'm:discord:d-kev', ''), 'profile': 'latest'};
        throw MeError('changed', code: 'conflict');
      }
      doc = next;
    });
    expect(writes, 2);
    expect(doc['profile'], 'latest');
    expect(doc['chatLinks'], isNot(contains(entry(11, 'm:discord:d-kev', 'p1'))));
    expect(doc['chatLinks'], contains(entry(22, 'm:discord:d-kev', '')));
    expect(doc['chatLinks'], contains('telegram:t-kev'));
  });

  test('no link crosses an account change while reading', () async {
    final state = AppState();
    var valid = true;
    await KeptLists.exchangeLinks(state, () => valid, () async {
      valid = false;
      return {'v': 1, 'chatLinks': phoneLinks};
    }, (_) async => fail('wrote after account change'));
    expect(state.choice(ChatLinks.key, ''), isEmpty);
  });

  tearDown(ChatLinks.reset);
}
