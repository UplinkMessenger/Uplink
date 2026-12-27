import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/sms.dart' show Sms, SmsCalls;
import 'package:uplink_core/uplink_core.dart' as core;

import '../support/listed_friends.dart';
import '../support/still_clock.dart';

class _Phone implements SmsCalls {
  final asks = <Map>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'buddies') return null;
    asks.add(arguments['what'] as Map);
    return {'stamp': 'unchanged', 'list': []} as T;
  }
}

void main() {
  final before = jsonDecode(File('native/core/vectors/people_desktop_v1.json').readAsStringSync()) as Map;

  test('a paired computer requests the list on the core clock until the view closes', () async {
    final clock = StillClock(), phone = _Phone();
    final seat = clock.core();
    final old = Sms.calls, standalone = Sms.standalone, previous = Buddies.instance;
    Sms.calls = phone;
    Sms.standalone = false;
    Buddies.instance = null;
    final book = Buddies.instance..sitIn(seat);
    addTearDown(() async {
      if (book.started) book.dispose();
      Buddies.instance = previous;
      Sms.calls = old;
      Sms.standalone = standalone;
      await seat.running.end();
    });
    await book.start();
    await seat.running.settled;
    await clock.pass(const Duration(milliseconds: 19999));
    expect(phone.asks, [{'op': 'list'}]);
    await clock.pass(const Duration(milliseconds: 1));
    await seat.running.settled;
    expect(phone.asks.last, {'op': 'list', 'have': 'unchanged'});
    expect(phone.asks, hasLength(2));
    book.dispose();
    await seat.running.settled;
    await clock.pass(const Duration(minutes: 1));
    expect(phone.asks, hasLength(2));
  });

  test('a paired list keeps its previous fields and byte order', () {
    for (final row in before['read'] as List) {
      final person = Buddy.fromJson(row[0]);
      expect(jsonEncode(person), jsonEncode(row[1]));
      if (person == null) continue;
      final undated = Map.of(row[1] as Map)..remove('a');
      expect(jsonEncode(person.toJsonUndated()), jsonEncode(undated));
    }
    for (final row in before['gone'] as List) {
      expect(Buddies.readGone(row[0]), row[1]);
    }
    for (final row in before['digits'] as List) {
      expect(Friends.digits(row[0] as String), row[1]);
    }
  });

  test('handover compares the old desktop stamp and accepts removals only from the same identity', () {
    final book = Buddies(ListedFriends())..all = [for (final row in (before['all'] as List).take(3).toList().reversed) Buddy.fromJson(row)!];
    addTearDown(book.dispose);
    final ordered = [...book.all]..sort((a, b) => a.id.compareTo(b.id));
    final mark = core.pairStamp(jsonEncode(ordered.map((b) => b.toJsonUndated()).toList()))!;
    const owner = (address: null, accountName: '', mine: null, lists: '', username: 'sam', name: 'Sam', bio: '', id: 'phone');
    final answer = jsonDecode(core.buddyHandoverAnswer(owner: owner, cards: book.handoverCards, have: mark, list: book.json, gone: '{}')!) as Map;
    expect(answer['stamp'], mark);
    expect(answer['same'], 1);
    expect(answer.containsKey('buddies'), isFalse);
    const ask = '{"only":"buddies","id":"phone","buddies":"[]","gone":{"old":4}}';
    expect(core.buddyHandoverRead(ask, 'phone').gone, '{"old":4}');
    expect(core.buddyHandoverRead(ask, 'other').gone, '{}');
  });

  test('the newest copy, a conversation and a blocked name keep their distinct resolutions', () {
    final book = Buddies(ListedFriends())..all = [for (final row in before['all'] as List) Buddy.fromJson(row)!];
    addTearDown(book.dispose);
    expect(book.shownFriends.map((b) => b.id), before['shown']);
    for (final row in before['lookups'] as List) {
      final key = row[0] as String;
      expect([key, book.standingFor(key)?.id, book.blockedFor(key)?.id, book.byAddress(key)?.id, book.isBlockedAddress(key)], row);
    }
  });
}
