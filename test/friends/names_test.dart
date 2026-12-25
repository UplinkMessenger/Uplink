import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/names.dart';
import 'package:ghost_messaging/voice/hangout.dart';

/// Names with no "@" in front (lib/friends/names.dart): someone
/// with no display name went by "@username".
void main() {
  test('a name loses any "@" in front of it, and nothing else', () {
    expect(bareName('@maya'), 'maya');
    expect(bareName('  @@maya '), 'maya');
    expect(bareName('Maya Chen'), 'Maya Chen');
    expect(bareName('maya@home'), 'maya@home');
    expect(bareName('@'), '');
    expect(bareName(''), '');
  });

  test('a friend with no name goes by their username, without the "@"', () {
    expect(const Buddy(username: 'maya', id: 'a', key: 'k').shown, 'maya');
    expect(const Buddy(username: 'maya', id: 'a', key: 'k', name: 'Maya Chen').shown, 'Maya Chen');
  });

  test('a space\'s message from a build that still says "@username" reads as the name', () {
    expect(HangoutMessage.fromJson({'id': 'a', 'x': 'hi', 'at': 1, 'n': '@maya'}, 'f')!.name, 'maya');
    expect(HangoutMessage.fromJson({'id': 'a', 'x': 'hi', 'at': 1, 'n': 'Maya Chen'}, 'f')!.name, 'Maya Chen');
  });
}
