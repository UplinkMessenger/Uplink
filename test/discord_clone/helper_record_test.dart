import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/discord_clone/app_side.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';

class _Helper implements AccountHelper {
  final events = <Object?>[];
  Object? answer;
  @override
  Future<Object?> askForClone(String op, [Map<String, Object?> args = const {}]) async {
    events.add([op, args]);
    return answer;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Discord page requests and replies match the Dart helper', () async {
    final helper = _Helper();
    final app = AppCloneHelper(helper);
    for (final reply in [null, true, {'messages': 'bad'}, {'messages': [null, {'id':'5'}, 1], 'more':true, 'next':34}]) {
      helper.answer = reply;
      for (final cursor in [null, '', '42']) {
        final result = await app.page('room', after: cursor == null ? null : 1, before: cursor == null ? null : 3, cursor: cursor);
        helper.events.add([reply, result.messages, result.more, result.next]);
      }
    }
    final file = File('native/core/vectors/clone_helper_v1.json');
    expect(helper.events, jsonDecode(file.readAsStringSync()));
  });
}
