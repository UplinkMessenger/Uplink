import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/chat/phone_list.dart';

/// The list of conversations is read the newest first, a lot at a time: what each
/// lot does to the ones already held.
Conversation _c(int id, int date, {String snippet = ''}) => Conversation.from({'id': id, 'date': date, 'people': const [], 'snippet': snippet});

void main() {
  late PhoneList pages;
  setUp(() => pages = PhoneList(null));
  tearDown(() => pages.dispose());

  test('a later lot goes after the newest, in order of date', () async {
    await pages.read([_c(1, 900), _c(2, 800)], start: true, last: false);
    final all = await pages.read([_c(3, 700), _c(4, 600)], start: false, last: true);
    expect(all.map((c) => c.id), [1, 2, 3, 4]);
  });

  test('a conversation read again replaces the one held, and moves to where its date puts it', () async {
    await pages.read([_c(1, 900), _c(2, 800), _c(3, 700)], start: true, last: true);
    // A text arrives in the oldest: it comes back in the newest lot, with its new words.
    final all = await pages.read([_c(3, 950, snippet: 'new'), _c(1, 900)], start: true, last: false);
    expect(all.map((c) => c.id), [3, 1, 2]);
    expect(all.first.snippet, 'new');
    expect(all, hasLength(3));
  });

  test('a pinned one handed over with the first lot and again in its own place is held once', () async {
    await pages.read([_c(1, 900), _c(9, 100)], start: true, last: false);
    final all = await pages.read([_c(2, 800), _c(9, 100)], start: false, last: true);
    expect(all.map((c) => c.id), [1, 2, 9]);
  });

  test('what a whole read did not find has gone, and nothing goes before the read is whole', () async {
    await pages.read([_c(1, 900), _c(2, 800), _c(3, 700)], start: true, last: true);
    // Part way: the second is not in this lot, and stays.
    expect((await pages.read([_c(1, 900)], start: true, last: false)).map((c) => c.id), [1, 2, 3]);
    // The read is whole and never met the second: it was deleted.
    expect((await pages.read([_c(3, 700)], start: false, last: true)).map((c) => c.id), [1, 3]);
  });

  test('two of one date keep one order', () async {
    final a = await pages.read([_c(1, 500), _c(2, 500)], start: true, last: true);
    final b = await pages.read([_c(2, 500), _c(1, 500)], start: true, last: true);
    expect(a.map((c) => c.id), b.map((c) => c.id));
  });
}
